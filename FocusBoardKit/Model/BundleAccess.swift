//
//  BundleAccess.swift
//  FocusBoardKit
//
//  Finds the framework's own bundle under either build system.
//
//  SwiftPM synthesises `Bundle.module`; an Xcode framework target has no such
//  thing and has to be located from a class inside it. Both are spelled
//  `Bundle.focusBoardKit` so no caller has to care which one built it.
//

import Foundation

private final class BundleToken {}

public extension Bundle {
    static var focusBoardKit: Bundle {
        #if SWIFT_PACKAGE
        return .module
        #else
        return Bundle(for: BundleToken.self)
        #endif
    }
}
