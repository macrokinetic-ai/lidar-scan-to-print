// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// Every visible text of the app has a translation in every language the
/// String Catalog lists. Reads the catalog and the app's source files.
public enum TextScenarios {
    public typealias Result = (name: String, passed: Bool)

    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/ScanToPrint")
    /// Never on a phone a person uses: Simulator only, and debug only.
    private static let developerScreens = ["SimulatorCaptureView.swift", "TourView.swift", "TorchTest.swift"]

    private static func matches(_ pattern: String, in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: $0.numberOfRanges - 1), in: text).map { String(text[$0]) }
        }
    }

    /// "%1$lld of %2$lld" and "%lld ... %lld" in the order of their arguments.
    static func placeholders(_ text: String) -> [String] {
        let found = matches("%(?:%|[0-9]+\\$)?[-+.0-9]*(?:lld|@|f)|%%", in: text.replacingOccurrences(of: "%%", with: ""))
        return found.enumerated().map { index, item -> (Int, String) in
            let number = matches("%([0-9]+)\\$", in: item).first.flatMap(Int.init) ?? index + 1
            return (number, item.replacingOccurrences(of: "%\(number)$", with: "%"))
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// language -> its texts (more than one with plural forms).
    private static func texts(_ entry: Any?) -> [String: [String]] {
        guard let all = (entry as? [String: Any])?["localizations"] as? [String: Any] else { return [:] }
        func values(_ any: Any) -> [String] {
            guard let node = any as? [String: Any] else { return [] }
            if let unit = node["stringUnit"] as? [String: Any] {
                return unit["state"] as? String == "translated" ? [unit["value"] as? String ?? ""] : [""]
            }
            return node.values.flatMap(values)
        }
        return all.mapValues(values)
    }

    private static func catalog(_ name: String) -> [String: Any] {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Resources/\(name).xcstrings")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json["strings"] as? [String: Any] ?? [:]
    }

    /// What is wrong with a catalog, one line per fault.
    static func faults(in strings: [String: Any], keysAreEnglish: Bool) -> [String] {
        let languages = Set(strings.values.flatMap { entry in Array(texts(entry).keys) })
        var faults: [String] = []
        for (key, entry) in strings {
            let all = texts(entry)
            for language in languages.sorted() {
                guard let values = all[language], !values.isEmpty, !values.contains("") else {
                    faults.append("no \(language): \(key)"); continue
                }
                if keysAreEnglish, values.contains(where: { placeholders($0) != placeholders(key) }) {
                    faults.append("other numbers in \(language): \(key)")
                }
            }
        }
        return faults.sorted()
    }

    static func checkKeys() -> Set<String> {
        var keys = Set(CheckText.sideKeys + CheckText.MacAdvice.allCases.map(\.rawValue))
        let names = ["scan passes", "usable pictures", "blur", "light", "bottom", "low-angle pictures", "all sides seen",
                     "under side seen all round", "closed mesh", "manifold", "size against entered"]
        for name in names {
            for passed in [true, false] {
                for measured in [0.0, 1.0] {
                    let check = EnoughToPrint.Check(name: name, passed: passed, measured: measured, threshold: 1, reason: "?")
                    keys.insert(CheckText.nameKey(check))
                    keys.insert(CheckText.reason(check, sides: []).key)
                }
            }
        }
        return keys
    }

    public static func all() -> [Result] {
        let strings = catalog("Localizable"), permissions = catalog("InfoPlist")
        var results: [Result] = []
        func none(_ name: String, _ faults: [String]) {
            results.append((faults.isEmpty ? name : "\(name): \(faults.prefix(5).joined(separator: " | "))", faults.isEmpty))
        }
        var used = checkKeys(), loose: [String] = []
        let files = (FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "swift" && !$0.lastPathComponent.hasPrefix(".") }
        for file in files where !developerScreens.contains(file.lastPathComponent) {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            used.formUnion(matches("\\bt\\(\"((?:[^\"\\\\]|\\\\.)*)\"", in: code))
            let widgets = "Text|Label|Button|BigButton|Section|TextField|ProgressView|NavigationLink|LabeledContent|Toggle|"
                + "ContentUnavailableView|navigationTitle|alert|confirmationDialog|quiet|note"
            loose += matches("\\b(?:\(widgets))\\((\"[A-Za-z][^\"]*\")", in: code).map { "\(file.lastPathComponent) \($0)" }
        }
        results.append(("the app's files and the catalog were found", files.count > 10 && strings.count > 100))
        none("no text outside the catalog", loose)
        none("every text used is in the catalog", used.subtracting(strings.keys).sorted())
        none("nothing in the catalog is unused", Set(strings.keys).subtracting(used).sorted())
        none("every text has every language, with the same numbers", faults(in: strings, keysAreEnglish: true))
        none("the permission texts have every language", faults(in: permissions, keysAreEnglish: false))
        let languages = Set(strings.values.flatMap { entry in Array(texts(entry).keys) })
        results.append(("the permission texts have the same languages",
                        languages == Set(permissions.values.flatMap { entry in Array(texts(entry).keys) }) && languages.contains("zh-Hant")))
        // The check itself must be able to fail.
        func unit(_ v: String) -> [String: Any] { ["stringUnit": ["state": "translated", "value": v]] }
        results.append(("a missing translation is caught", faults(in: [
            "A": ["localizations": ["en": unit("A"), "fr": unit("B")]], "C": ["localizations": ["en": unit("C")]]],
            keysAreEnglish: true) == ["no fr: C"]))
        results.append(("a lost number is caught", faults(in: [
            "%lld a": ["localizations": ["en": unit("%lld a"), "fr": unit("a")]]], keysAreEnglish: true).count == 1))
        return results
    }
}
