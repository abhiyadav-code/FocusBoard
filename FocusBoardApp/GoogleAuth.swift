//
//  GoogleAuth.swift
//  FocusBoardApp
//
//  Google sign-in for a desktop app: authorization code with PKCE, returned to
//  a one-shot listener on 127.0.0.1.
//
//  The first sign-in asks to read tasks and nothing more. Permission to change
//  them is asked for separately, the first time a task is ticked off.
//
//  The client id and the refresh token live in the login keychain. Access
//  tokens stay in memory. None of them is ever logged.
//

import AppKit
import CryptoKit
import Foundation
import Network
import Security

enum GoogleAuthError: LocalizedError {
    case notConfigured, notSignedIn, denied, timedOut, badResponse, keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Google Tasks isn't set up on this Mac."
        case .notSignedIn: return "Google sign-in expired."
        case .denied: return "Google sign-in was cancelled."
        case .timedOut: return "Google sign-in timed out."
        case .badResponse: return "Google sent an unexpected reply."
        case .keychain(let code): return "The keychain refused access (\(code))."
        }
    }
}

struct GoogleClient: Codable {
    let clientId: String
    let clientSecret: String

    /// Reads the JSON Google Cloud hands out for a "Desktop app" client.
    init(consoleJSON data: Data) throws {
        struct File: Decodable {
            struct Installed: Decodable { let client_id: String; let client_secret: String }
            let installed: Installed
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        clientId = file.installed.client_id
        clientSecret = file.installed.client_secret
    }
}

enum Keychain {
    private static let service = "dev.focusboard.google"

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    static func read(_ account: String) throws -> Data? {
        var q = query(account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw GoogleAuthError.keychain(status) }
        return out as? Data
    }

    static func write(_ account: String, _ data: Data) throws {
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData] = data
        q[kSecAttrLabel] = "FocusBoard Google Tasks"
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw GoogleAuthError.keychain(status) }
    }

    static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}

actor GoogleAuth {

    enum Permission: String {
        case read = "https://www.googleapis.com/auth/tasks.readonly"
        /// Google has no narrower scope that can tick off a task.
        case change = "https://www.googleapis.com/auth/tasks"
    }

    private static let clientAccount = "client"
    private static let tokenAccount = "refresh-token"

    private var client: GoogleClient?
    private var refreshToken: String?
    private var access: (token: String, expires: Date)?

    static func store(client: GoogleClient) throws {
        try Keychain.write(clientAccount, JSONEncoder().encode(client))
    }

    enum State { case needsSetup, needsSignIn, ready }

    func state() throws -> State {
        if client == nil {
            client = try Keychain.read(Self.clientAccount)
                .flatMap { try? JSONDecoder().decode(GoogleClient.self, from: $0) }
        }
        guard client != nil else { return .needsSetup }
        if refreshToken == nil {
            refreshToken = try Keychain.read(Self.tokenAccount).flatMap { String(data: $0, encoding: .utf8) }
        }
        return refreshToken == nil ? .needsSignIn : .ready
    }

    // MARK: Tokens

    private struct TokenReply: Decodable {
        let access_token: String?
        let expires_in: Double?
        let refresh_token: String?
        let error: String?
    }

    func accessToken() async throws -> String {
        if let access, access.expires > Date().addingTimeInterval(60) { return access.token }
        switch try state() {
        case .needsSetup: throw GoogleAuthError.notConfigured
        case .needsSignIn: throw GoogleAuthError.notSignedIn
        case .ready: break
        }
        guard let client, let refreshToken else { throw GoogleAuthError.notSignedIn }
        let reply = try await exchange([
            "client_id": client.clientId, "client_secret": client.clientSecret,
            "refresh_token": refreshToken, "grant_type": "refresh_token",
        ])
        if reply.error == "invalid_grant" {
            Keychain.delete(Self.tokenAccount)
            self.refreshToken = nil
            throw GoogleAuthError.notSignedIn
        }
        return try keep(reply)
    }

    func dropAccessToken() { access = nil }

    private func keep(_ reply: TokenReply) throws -> String {
        guard let token = reply.access_token else { throw GoogleAuthError.badResponse }
        access = (token, Date().addingTimeInterval(reply.expires_in ?? 3000))
        return token
    }

    private func exchange(_ form: [String: String]) async throws -> TokenReply {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        request.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let reply = try? JSONDecoder().decode(TokenReply.self, from: data) else {
            throw GoogleAuthError.badResponse
        }
        return reply
    }

    // MARK: Sign-in

    func signIn(for permission: Permission) async throws {
        guard try state() != .needsSetup, let client else { throw GoogleAuthError.notConfigured }
        let verifier = Self.random(), state = Self.random()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL

        let receiver = LoopbackReceiver(expectedState: state)
        let port = try await receiver.start()
        defer { receiver.stop() }
        let redirect = "http://127.0.0.1:\(port)"

        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = [
            .init(name: "client_id", value: client.clientId),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: permission.rawValue),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ]
        let target = url.url!
        await MainActor.run { _ = NSWorkspace.shared.open(target) }

        let code = try await receiver.code(timeout: 300)
        let reply = try await exchange([
            "client_id": client.clientId, "client_secret": client.clientSecret,
            "code": code, "code_verifier": verifier,
            "redirect_uri": redirect, "grant_type": "authorization_code",
        ])
        guard let refresh = reply.refresh_token else { throw GoogleAuthError.badResponse }
        try Keychain.write(Self.tokenAccount, Data(refresh.utf8))
        refreshToken = refresh
        _ = try keep(reply)
    }

    private static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            fatalError("no system randomness")
        }
        return Data(bytes).base64URL
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Accepts Google's redirect once, on loopback only, and ignores anything that
/// does not carry this sign-in's `state`.
final class LoopbackReceiver: @unchecked Sendable {

    private let queue = DispatchQueue(label: "dev.focusboard.oauth")
    private let expectedState: String
    private var listener: NWListener?
    private var result: Result<String, Error>?
    private var waiter: CheckedContinuation<String, Error>?

    init(expectedState: String) { self.expectedState = expectedState }

    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        return try await withCheckedThrowingContinuation { continuation in
            var pending: CheckedContinuation<UInt16, Error>? = continuation
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    pending?.resume(returning: listener.port?.rawValue ?? 0); pending = nil
                case .failed(let error):
                    pending?.resume(throwing: error); pending = nil
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { queue.async { self.listener?.cancel(); self.listener = nil } }

    func code(timeout: TimeInterval) async throws -> String {
        queue.asyncAfter(deadline: .now() + timeout) { self.finish(.failure(GoogleAuthError.timedOut)) }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let result = self.result { continuation.resume(with: result) } else { self.waiter = continuation }
            }
        }
    }

    private func finish(_ value: Result<String, Error>) {
        guard result == nil else { return }
        result = value
        waiter?.resume(with: value)
        waiter = nil
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return connection.cancel() }
            let line = data.flatMap { String(data: $0, encoding: .utf8) }?
                .components(separatedBy: "\r\n").first ?? ""
            let parts = line.split(separator: " ")
            let items = parts.count >= 2 && parts[0] == "GET"
                ? URLComponents(string: "http://127.0.0.1\(parts[1])")?.queryItems ?? [] : []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

            guard value("state") == self.expectedState else {
                return self.reply(connection, status: "404 Not Found", text: "Not found")
            }
            if let code = value("code") {
                self.reply(connection, status: "200 OK", text: "FocusBoard is connected. You can close this tab.")
                self.finish(.success(code))
            } else {
                self.reply(connection, status: "200 OK", text: "Sign-in was cancelled. You can close this tab.")
                self.finish(.failure(GoogleAuthError.denied))
            }
        }
    }

    private func reply(_ connection: NWConnection, status: String, text: String) {
        let body = "<!doctype html><meta charset=utf-8><title>FocusBoard</title><p style=\"font:16px -apple-system;margin:3em\">\(text)"
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
