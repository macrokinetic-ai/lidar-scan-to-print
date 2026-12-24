// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import Observation
import ScanToPrintCore

/// The app's language: the phone's, or one chosen in the app. All text is
/// in Resources/Localizable.xcstrings (permission texts: InfoPlist.xcstrings).
/// To add a language, add it to those two files; no code changes. A test
/// (TextScenarios) fails when a listed language misses a text.
@Observable
final class AppLanguage {
    static let shared = AppLanguage()

    /// What the app contains, for example ["en", "zh-Hant"].
    let available = Bundle.main.localizations.filter { $0 != "Base" }.sorted()

    /// nil = follow the phone.
    var choice: String? {
        didSet {
            UserDefaults.standard.set(choice, forKey: "appLanguage")
            // Apple's own texts (camera permission, the scan view) follow
            // this key from the next start of the app.
            if let choice { UserDefaults.standard.set([choice], forKey: "AppleLanguages") }
            else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
            load()
        }
    }
    private(set) var bundle = Bundle.main
    private(set) var locale = Locale.current

    private init() {
        choice = UserDefaults.standard.string(forKey: "appLanguage")
        load()
    }

    private func load() {
        // The phone's own list, not the app's (which a choice changes).
        let phone = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
        let code = choice.flatMap { available.contains($0) ? $0 : nil }
            ?? Bundle.preferredLocalizations(from: available, forPreferences: phone ?? Locale.preferredLanguages).first
            ?? "en"
        bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        locale = Locale(identifier: code)
    }

    /// A language's name in that language: "English", "繁體中文".
    static func ownName(_ code: String) -> String {
        let locale = Locale(identifier: code)
        return locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? code
    }
}

/// The text in the app's language. The key is the English text; whole
/// sentences only, never put together from pieces. Counts use the catalog's
/// plural forms.
func t(_ key: String, _ arguments: CVarArg...) -> String { translated(key, arguments) }

private func translated(_ key: String, _ arguments: [CVarArg]) -> String {
    let language = AppLanguage.shared
    let text = language.bundle.localizedString(forKey: key, value: key, table: nil)
    return arguments.isEmpty ? text : String(format: text, locale: language.locale, arguments: arguments)
}

func shownSides(_ sides: [String]) -> String {
    let formatter = ListFormatter()
    formatter.locale = AppLanguage.shared.locale
    let names = sides.map { translated($0, []) }
    return formatter.string(from: names) ?? names.joined(separator: ", ")
}

/// A check's name and reason, from ScanToPrintCore's CheckText.
struct ShownCheck {
    let name: String, reason: String
    init(_ check: EnoughToPrint.Check, in answer: EnoughToPrint.Answer) {
        name = translated(CheckText.nameKey(check), [])
        let reasonText = CheckText.reason(check, sides: answer.missingSides)
        reason = translated(reasonText.key, reasonText.arguments.map { argument -> CVarArg in
            switch argument {
            case .count(let n): return n
            case .millimetres(let x): return x
            case .sides(let sides): return shownSides(sides)
            }
        })
    }
}
