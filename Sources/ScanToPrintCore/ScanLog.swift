// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// What happened during one scan, one JSON line per event, in the project
/// folder on the phone: Logs/scan-001.jsonl. Nothing sends it anywhere (the
/// Mac transfer sends the Images folder only). It holds times, numbers and
/// button names; no pictures and no location.
public final class ScanLog {
    public struct Event: Codable, Equatable {
        public var t: Double            // seconds since the log began
        public var kind: String
        public var detail: String?
        public var numbers: [String: Double]?
    }

    public let url: URL
    private let start: Date
    private let handle: FileHandle?
    private let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e
    }()

    /// Never throws: a scan must not stop because its log cannot be written.
    public init(projectURL: URL, name: String, now: Date = Date()) {
        let folder = projectURL.appendingPathComponent("Logs")
        url = folder.appendingPathComponent("\(name).jsonl")
        start = now
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        add("log started", detail: ISO8601DateFormatter().string(from: now), at: now)
    }

    deinit { try? handle?.close() }

    public func add(_ kind: String, detail: String? = nil, numbers: [String: Double]? = nil, at now: Date = Date()) {
        let event = Event(t: (now.timeIntervalSince(start) * 100).rounded() / 100, kind: kind,
                          detail: detail, numbers: numbers)
        guard var data = try? encoder.encode(event) else { return }
        data.append(0x0A)
        try? handle?.write(contentsOf: data)
    }

    public static func read(_ url: URL) -> [Event] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(Event.self, from: $0) }
    }
}
