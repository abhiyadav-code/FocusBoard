//
//  GoogleTasksClient.swift
//  FocusBoardApp
//
//  Reads every open task from every list. Nothing here can write.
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
        var errorDescription: String? {
            switch self {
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

    private func get<T: Decodable>(_ url: URL, retry: Bool = true) async throws -> T {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await auth.accessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401, retry {
            await auth.dropAccessToken()
            return try await get(url, retry: false)
        }
        guard code == 200 else { throw Failure.http(code) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
