//
//  BoardStore.swift
//  FocusBoardKit
//
//  Where the app keeps its files, and how a plan is read and written.
//

import Foundation
import os

public enum BoardStore {

    public static let logger = Logger(subsystem: "dev.focusboard", category: "BoardStore")

    /// Application Support inside the app's sandbox container.
    public static var containerURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FocusBoard", isDirectory: true)
    }

    /// Focus spans, workstream colours and blackouts. Yours, so never bundled.
    public static var planURL: URL { containerURL.appendingPathComponent("plan.json") }

    // MARK: Coding

    public static func decode(_ data: Data) throws -> Board {
        try JSONDecoder().decode(Board.self, from: data)
    }

    public static func encode(_ board: Board) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(board)
    }

    // MARK: Files

    /// Nil when there is no file, or when it cannot be read. The reason is
    /// logged, never the content.
    public static func load(from url: URL) -> Board? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let board = try decode(Data(contentsOf: url))
            let warnings = board.validate()
            if !warnings.isEmpty {
                logger.warning("\(url.lastPathComponent, privacy: .public): \(warnings.count) validation warnings")
            }
            return board
        } catch {
            logger.error("could not decode \(url.lastPathComponent, privacy: .public)")
            return nil
        }
    }

    public static func save(_ board: Board, to url: URL) throws {
        try write(encode(board), to: url)
    }

    /// Atomic, and readable by you alone.
    public static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The made-up board that tests and the README pictures use.
    public static func sample() -> Board {
        guard let url = Bundle.focusBoardKit.url(forResource: "sample-board", withExtension: "json"),
              let board = load(from: url)
        else { return .empty }
        return board
    }
}
