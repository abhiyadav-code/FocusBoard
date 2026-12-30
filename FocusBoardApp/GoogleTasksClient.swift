//
//  GoogleTasksClient.swift
//  FocusBoardApp
//
//  Reads every open task from every list, and ticks one off or moves its date.
//  It has no code to delete a task or to change its title or notes.
//

import Foundation
import FocusBoardKit

struct GoogleTasksClient {

    let auth: GoogleAuth
    private static let base = "https://tasks.googleapis.com/tasks/v1"

    private struct Page<Element: Decodable>: Decodable {
        let items: [Element]?
        let nextPageToken: String?
    }
    private struct ListInfo: Decodable { let id: String; let title: String? }

    enum Failure: LocalizedError {
        case http(Int)
        /// Signed in to read, not to change.
        case needsPermission
        var errorDescription: String? {
            switch self {
            case .needsPermission: return "FocusBoard needs permission to change tasks."
            case .http(403): return "Google refused access to Tasks (403)."
            case .http(429): return "Google asked FocusBoard to slow down (429)."
            case .http(let code): return "Google Tasks returned an error (\(code))."
            }
        }
    }

    func snapshot() async throws -> GoogleTasksSnapshot {
        let lists: [ListInfo] = try await all("/users/@me/lists", ["maxResults": "100"])
        var result: [GoogleTaskList] = []
        for list in lists {
            let id = list.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? list.id
            let tasks: [GoogleTask] = try await all("/lists/\(id)/tasks",
                                                    ["maxResults": "100", "showCompleted": "false"])
            result.append(GoogleTaskList(id: list.id, title: list.title ?? "Tasks", tasks: tasks))
        }
        return GoogleTasksSnapshot(fetchedAt: Date(), lists: result)
    }

    func apply(_ change: TaskChange, task: String, list: String) async throws {
        func escaped(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id }
        var request = URLRequest(url: URL(string: "\(Self.base)/lists/\(escaped(list))/tasks/\(escaped(task))")!)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = change.body
        do {
            _ = try await send(request)
        } catch Failure.http(403) {
            throw Failure.needsPermission
        }
    }

    private func all<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> [T] {
        var out: [T] = []
        var token: String?
        repeat {
            var url = URLComponents(string: Self.base)!
            url.percentEncodedPath += path
            url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
                + (token.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let page: Page<T> = try await get(url.url!)
            out += page.items ?? []
            token = page.nextPageToken
        } while token != nil
        return out
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        try JSONDecoder().decode(T.self, from: await send(URLRequest(url: url)))
    }

    private func send(_ request: URLRequest, retry: Bool = true) async throws -> Data {
        var signed = request
        signed.setValue("Bearer \(try await auth.accessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: signed)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401, retry {
            await auth.dropAccessToken()
            return try await send(request, retry: false)
        }
        guard code == 200 else { throw Failure.http(code) }
        return data
    }
}
