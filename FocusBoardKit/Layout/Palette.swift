//
//  Palette.swift
//  FocusBoardKit
//
//  Workstream colour, light and dark.
//
//  A plan's colours are chosen against a light background. Over a dark window the
//  same hex goes muddy, so dark mode lifts the hue instead of using a second
//  palette: same identity, legible on both.
//

import SwiftUI

#if canImport(AppKit)
import AppKit
#endif

public enum Palette {

    /// Used when a workstream carries no usable colour.
    public static let fallbackHex = "#7A8899"

    /// Colours to choose from for a focus area, far enough apart to tell in a wash.
    public static let choices = ["#2F6FEB", "#1FA97A", "#D4492F", "#7B5BD6", "#B8469E",
                                 "#C08A2E", "#2A9DB0", "#5F8A3A", "#E0701B", "#7A8899"]

    // MARK: - Resolution

    /// The hex a workstream should be drawn in: its own, else neutral
    /// grey.
    public static func hex(for workstream: Workstream?) -> String {
        guard let workstream, RGB(hex: workstream.color) != nil else { return fallbackHex }
        return workstream.color
    }

    public static func color(for workstream: Workstream?) -> Color {
        color(hex: hex(for: workstream))
    }

    public static func color(forWorkstreamId id: String, in board: Board) -> Color {
        color(for: board.workstreams.first { $0.id == id })
    }

    /// A colour from a `#RRGGBB` string, adapted for the current appearance.
    public static func color(hex: String) -> Color {
        guard let rgb = RGB(hex: hex) else { return color(hex: fallbackHex) }
        #if canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let resolved = isDark ? rgb.liftedForDarkBackground() : rgb
            return NSColor(srgbRed: resolved.r, green: resolved.g, blue: resolved.b, alpha: 1)
        })
        #else
        return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: 1)
        #endif
    }

    /// The light-mode colour, with no appearance adaptation. Used by the render
    /// harness, which draws each appearance explicitly.
    public static func staticColor(hex: String, dark: Bool) -> Color {
        guard let rgb = RGB(hex: hex) else {
            return staticColor(hex: fallbackHex, dark: dark)
        }
        let resolved = dark ? rgb.liftedForDarkBackground() : rgb
        return Color(.sRGB, red: resolved.r, green: resolved.g, blue: resolved.b, opacity: 1)
    }

    // MARK: - RGB

    public struct RGB: Hashable, Sendable {
        public var r: Double
        public var g: Double
        public var b: Double

        public init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        /// Parses `#RRGGBB`, `RRGGBB`, `#RGB` and `#RRGGBBAA` (alpha ignored).
        public init?(hex: String) {
            var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("#") { s.removeFirst() }
            if s.count == 3 {
                s = s.map { "\($0)\($0)" }.joined()
            }
            if s.count == 8 { s = String(s.prefix(6)) }
            guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
            self.init(
                r: Double((value >> 16) & 0xFF) / 255,
                g: Double((value >> 8) & 0xFF) / 255,
                b: Double(value & 0xFF) / 255
            )
        }

        /// Relative luminance, for deciding how much lift dark mode needs.
        public var luminance: Double {
            func linear(_ c: Double) -> Double {
                c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }

        /// The same hue, pulled brighter and slightly desaturated so it holds up
        /// as a 22% fill over a dark background.
        ///
        /// Deliberately gentle: enough to stay legible, not enough that the
        /// workstream reads as a different colour between appearances.
        public func liftedForDarkBackground() -> RGB {
            var hsb = HSB(self)
            hsb.brightness = min(1, max(hsb.brightness, 0.62) + 0.18)
            hsb.saturation = max(0, hsb.saturation * 0.82)
            return hsb.rgb
        }
    }

    struct HSB {
        var hue: Double
        var saturation: Double
        var brightness: Double

        init(_ rgb: RGB) {
            let maxV = max(rgb.r, rgb.g, rgb.b)
            let minV = min(rgb.r, rgb.g, rgb.b)
            let delta = maxV - minV
            brightness = maxV
            saturation = maxV == 0 ? 0 : delta / maxV
            if delta == 0 {
                hue = 0
            } else if maxV == rgb.r {
                hue = (60 * ((rgb.g - rgb.b) / delta)).truncatingRemainder(dividingBy: 360)
            } else if maxV == rgb.g {
                hue = 60 * (((rgb.b - rgb.r) / delta) + 2)
            } else {
                hue = 60 * (((rgb.r - rgb.g) / delta) + 4)
            }
            if hue < 0 { hue += 360 }
        }

        var rgb: RGB {
            let c = brightness * saturation
            let x = c * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
            let m = brightness - c
            let (r1, g1, b1): (Double, Double, Double)
            switch hue {
            case ..<60:   (r1, g1, b1) = (c, x, 0)
            case ..<120:  (r1, g1, b1) = (x, c, 0)
            case ..<180:  (r1, g1, b1) = (0, c, x)
            case ..<240:  (r1, g1, b1) = (0, x, c)
            case ..<300:  (r1, g1, b1) = (x, 0, c)
            default:      (r1, g1, b1) = (c, 0, x)
            }
            return RGB(r: r1 + m, g: g1 + m, b: b1 + m)
        }
    }
}
