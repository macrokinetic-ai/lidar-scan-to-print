// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// A skin is ONE JSON file in Skins/ and no code (BRIEF.md "Look"): colours,
/// font names, corner radius, light direction and warmth, object material.
/// Same layout and words in every skin. The red (open place) and amber
/// (closed by the app) colours of the mesh check are fixed in the app and
/// are NOT part of a skin: they carry meaning.
///
/// This model lives in the shared package (not the app) so the contrast
/// test runs headless: a skin whose text or button contrast is under 4.5:1,
/// or that misses a value, is refused and the app falls back to skin A.
public struct Skin: Codable, Equatable, Sendable {
    public struct Colors: Codable, Equatable, Sendable {
        public var background: String   // "#RRGGBB"
        public var surface: String
        public var text: String
        public var accent: String       // main button fill
        public var accentText: String   // text on the main button

        public init(background: String, surface: String, text: String,
                    accent: String, accentText: String) {
            self.background = background
            self.surface = surface
            self.text = text
            self.accent = accent
            self.accentText = accentText
        }
    }
    public struct Light: Codable, Equatable, Sendable {
        public var directionDegrees: Double // where the key light comes from
        public var warmth: Double           // 0 cold ... 1 warm

        public init(directionDegrees: Double, warmth: Double) {
            self.directionDegrees = directionDegrees
            self.warmth = warmth
        }
    }

    public var name: String
    public var colors: Colors
    public var fontName: String        // "" or "system" = the system font
    public var cornerRadius: Double
    public var light: Light
    public var objectMaterial: String  // "matte" | "satin" | "gloss"

    public init(name: String, colors: Colors, fontName: String, cornerRadius: Double,
                light: Light, objectMaterial: String) {
        self.name = name
        self.colors = colors
        self.fontName = fontName
        self.cornerRadius = cornerRadius
        self.light = light
        self.objectMaterial = objectMaterial
    }

    // MARK: Contrast (WCAG 2.x relative luminance)

    public static func parseHex(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255.0,
                Double((value >> 8) & 0xFF) / 255.0,
                Double(value & 0xFF) / 255.0)
    }

    static func luminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        func channel(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.r) + 0.7152 * channel(rgb.g) + 0.0722 * channel(rgb.b)
    }

    public static func contrastRatio(_ hexA: String, _ hexB: String) -> Double? {
        guard let a = parseHex(hexA), let b = parseHex(hexB) else { return nil }
        let la = luminance(a), lb = luminance(b)
        let lighter = max(la, lb), darker = min(la, lb)
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static let minimumContrast = 4.5

    /// Empty list = usable. Each entry is one plain reason the skin is
    /// refused (the app then falls back to skin A and says why).
    public func validationFailures() -> [String] {
        var failures: [String] = []
        for (label, hex) in [("background", colors.background), ("surface", colors.surface),
                             ("text", colors.text), ("accent", colors.accent),
                             ("accentText", colors.accentText)] {
            if Skin.parseHex(hex) == nil {
                failures.append("colour '\(label)' is not #RRGGBB: \(hex.isEmpty ? "(missing)" : hex)")
            }
        }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { failures.append("name is missing") }
        if cornerRadius < 0 { failures.append("cornerRadius is negative") }
        if !(0...1).contains(light.warmth) { failures.append("light.warmth must be 0...1") }
        if !["matte", "satin", "gloss"].contains(objectMaterial) {
            failures.append("objectMaterial must be matte, satin or gloss, got '\(objectMaterial)'")
        }
        if failures.isEmpty {
            if let ratio = Skin.contrastRatio(colors.text, colors.background), ratio < Skin.minimumContrast {
                failures.append(String(format: "text on background contrast %.2f:1 is under %.1f:1",
                                       ratio, Skin.minimumContrast))
            }
            if let ratio = Skin.contrastRatio(colors.text, colors.surface), ratio < Skin.minimumContrast {
                failures.append(String(format: "text on surface contrast %.2f:1 is under %.1f:1",
                                       ratio, Skin.minimumContrast))
            }
            if let ratio = Skin.contrastRatio(colors.accentText, colors.accent), ratio < Skin.minimumContrast {
                failures.append(String(format: "button text contrast %.2f:1 is under %.1f:1",
                                       ratio, Skin.minimumContrast))
            }
        }
        return failures
    }

    public static func load(from url: URL) throws -> Skin {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Skin.self, from: data)
    }
}
