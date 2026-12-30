//
//  main.swift
//  RenderHarness
//
//  swift run render-harness <directory>
//
//  Draws the window at every size a person drags it to, with sample data.
//

import Foundation
import FocusBoardKit

let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Renders", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
try MainActor.assumeIsolated {
    try WindowRenders.run(sample: BoardStore.sample(), into: directory)
}
