// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import Observation
import ScanToPrintCore

/// App-wide state: the project list, the chosen skin, the paired Mac.
@Observable
final class AppModel {
    var projects: [ScanProject] = []
    var skin: LoadedSkin = .fallbackA
    var skinChoice: String {
        didSet { UserDefaults.standard.set(skinChoice, forKey: "skinChoice"); reloadSkin() }
    }

    init() {
        skinChoice = UserDefaults.standard.string(forKey: "skinChoice") ?? "A"
        reloadSkin()
        projects = ScanProject.loadAll()
    }

    func reloadSkin() {
        skin = LoadedSkin.named(skinChoice) ?? .fallbackA
    }

    func addProject(_ project: ScanProject) {
        projects.append(project)
        project.save()
    }

    func deleteProject(_ project: ScanProject) {
        projects.removeAll { $0.id == project.id }
        try? FileManager.default.removeItem(at: project.folderURL)
    }
}

/// A Skin (shared model, validated) resolved into SwiftUI values. A skin
/// that fails validation falls back to A and keeps the reasons to show.
struct LoadedSkin {
    var skin: Skin
    var refusedReasons: [String] = [] // non-empty = we fell back to A

    var backgroundColor: Color { color(skin.colors.background) }
    var surfaceColor: Color { color(skin.colors.surface) }
    var textColor: Color { color(skin.colors.text) }
    var accentColor: Color { color(skin.colors.accent) }
    var accentTextColor: Color { color(skin.colors.accentText) }
    var cornerRadius: CGFloat { CGFloat(skin.cornerRadius) }
    var prefersDark: Bool {
        // Dark skins (like C) report a dark background; use it to pick the
        // matching system appearance for sheets and bars.
        guard let rgb = Skin.parseHex(skin.colors.background) else { return false }
        return (rgb.r + rgb.g + rgb.b) / 3 < 0.5
    }

    func font(_ style: Font.TextStyle = .body) -> Font {
        if skin.fontName.isEmpty || skin.fontName == "system" { return .system(style) }
        return .custom(skin.fontName, size: UIFont.preferredFont(
            forTextStyle: style.uiKit).pointSize)
    }

    private func color(_ hex: String) -> Color {
        guard let rgb = Skin.parseHex(hex) else { return .primary }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    /// The mesh-check colours are FIXED and not part of any skin: they
    /// carry meaning (BRIEF.md "Look").
    static let openEdgeRed = Color(red: 0.85, green: 0.15, blue: 0.12)
    static let closedByToolAmber = Color(red: 0.95, green: 0.65, blue: 0.10)

    static var fallbackA: LoadedSkin {
        // Built-in copy of Skins/A-cream-green.json, so the fallback cannot
        // itself fail to load.
        LoadedSkin(skin: Skin(
            name: "A - Cream and Green",
            colors: .init(background: "#F7F3E8", surface: "#FFFFFF", text: "#26382B",
                          accent: "#2E6B46", accentText: "#FFFFFF"),
            fontName: "system", cornerRadius: 16,
            light: .init(directionDegrees: 315, warmth: 0.65), objectMaterial: "satin"))
    }

    /// Load a skin bundled as A/B/C. Returns nil (caller falls back) when
    /// the file is missing; falls back WITH reasons when it fails checks.
    static func named(_ letter: String) -> LoadedSkin? {
        let fileNames = ["A": "A-cream-green", "B": "B-white-orange", "C": "C-charcoal-brass"]
        guard let name = fileNames[letter],
              let url = Bundle.main.url(forResource: name, withExtension: "json") else { return nil }
        do {
            let skin = try Skin.load(from: url)
            let failures = skin.validationFailures()
            if failures.isEmpty { return LoadedSkin(skin: skin) }
            var fallback = LoadedSkin.fallbackA
            fallback.refusedReasons = failures
            return fallback
        } catch {
            var fallback = LoadedSkin.fallbackA
            fallback.refusedReasons = ["\(name).json did not parse: \(error.localizedDescription)"]
            return fallback
        }
    }
}

private extension Font.TextStyle {
    var uiKit: UIFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .headline: return .headline
        case .caption: return .caption1
        default: return .body
        }
    }
}
