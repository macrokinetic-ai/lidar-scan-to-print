// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// The capture-folder and pass-order checks, shared by `selftest` and the
/// XCTest target. Each returned line is one check: what it is, and if it held.
public enum CaptureScenarios {
    public typealias Result = (name: String, passed: Bool)

    public static func folders() throws -> [Result] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let folders = CaptureFolders(projectURL: root)
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func write(_ text: String, _ name: String, to folder: URL) throws {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        func read(_ name: String) -> String? {
            try? String(contentsOf: folders.imagesURL.appendingPathComponent(name), encoding: .utf8)
        }
        func list(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

        // A project from before this change: its picture has Apple's own name.
        try fm.createDirectory(at: folders.imagesURL, withIntermediateDirectories: true)
        try write("old", "IMG_0001.HEIC", to: folders.imagesURL)

        let first = try folders.makeSession()
        check("a new session's folders exist and are empty",
              fm.fileExists(atPath: first.imagesURL.path) && fm.fileExists(atPath: first.checkpointURL.path)
              && list(first.imagesURL).isEmpty && list(first.checkpointURL).isEmpty)
        try write("one", "IMG_0001.HEIC", to: first.imagesURL)
        try write("depth", "IMG_0001_depth.TIF", to: first.imagesURL)
        try write("gravity", "IMG_0001_gravity.TXT", to: first.imagesURL)
        try write("", "IMG_0002.HEIC", to: first.imagesURL)
        try write("x", ".IMG_0003.HEIC", to: first.imagesURL)
        try write("apple", "session.data", to: first.checkpointURL)
        check("a running session's pictures are not counted yet", folders.pictureCount == 1)
        check("only the finished picture is counted as moved", try folders.importPictures(from: first) == 1)
        check("companion files keep their picture's name",
              read("scan-001-IMG_0001_depth.TIF") == "depth" && read("scan-001-IMG_0001_gravity.TXT") == "gravity")
        check("Images holds the pictures and companions, nothing else",
              list(folders.imagesURL) == ["IMG_0001.HEIC", "scan-001-IMG_0001.HEIC",
                                          "scan-001-IMG_0001_depth.TIF", "scan-001-IMG_0001_gravity.TXT"])
        check("an empty file stays where it was", list(first.imagesURL).contains("IMG_0002.HEIC"))

        // Continue: the same Apple file names again.
        let second = try folders.makeSession()
        check("a continued scan gets other, empty folders",
              second != first && list(second.imagesURL).isEmpty && list(second.checkpointURL).isEmpty)
        try write("two", "IMG_0001.HEIC", to: second.imagesURL)
        // This session is interrupted; the next start finds its picture.
        check("an interrupted session's picture is recovered", try folders.importLeftovers() == 1)
        check("importing again moves nothing", try folders.importLeftovers() == 0)
        check("no earlier picture was overwritten",
              read("IMG_0001.HEIC") == "old" && read("scan-001-IMG_0001.HEIC") == "one"
              && read("scan-002-IMG_0001.HEIC") == "two" && folders.pictureCount == 3)

        // If a name is somehow taken: keep both, report it, move the rest.
        try write("late", "IMG_0001.HEIC", to: second.imagesURL)
        try write("next", "IMG_0002.HEIC", to: second.imagesURL)
        var threw = false
        do { try folders.importPictures(from: second) } catch { threw = true }
        check("a taken name is reported and never replaced",
              threw && read("scan-002-IMG_0001.HEIC") == "two" && list(second.imagesURL) == ["IMG_0001.HEIC"])
        check("the other pictures still arrive", read("scan-002-IMG_0002.HEIC") == "next")

        // Even with the session folders gone, a used number is not reused.
        try fm.removeItem(at: folders.sessionsURL)
        check("a prefix used in Images is not used again", try folders.makeSession().name == "scan-003")
        return results
    }

    public static func passes() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func first(_ done: Int, skipped: Bool = false) -> ScanPass {
            .first(passesCompleted: done, bottomSkippedOnPurpose: skipped)
        }
        check("a new scan starts at pass 1", first(0) == .around)
        check("a continued scan starts at the missing pass", first(1) == .higher && first(2) == .flipped)
        check("a complete scan gets one extra ring", first(3) == .extra)
        check("an object that cannot be turned is not asked to turn first", first(2, skipped: true) == .extra)
        for done in 0...3 {
            for pass in [ScanPass.around, .higher, .flipped, .extra] {
                check("pass \(pass) never lowers \(done) done", pass.passesCompleted(before: done) >= done)
            }
        }
        check("an extra ring is not a pass", ScanPass.extra.passesCompleted(before: 2) == 2)
        check("a full scan is around, higher, flipped, finish",
              ScanPass.around.next(passesCompleted: 1) == .higher
              && ScanPass.higher.next(passesCompleted: 2) == .flipped
              && ScanPass.flipped.next(passesCompleted: 3) == nil)
        check("only the missing pass, then finish",
              first(2).passesCompleted(before: 2) == 3 && first(2).next(passesCompleted: 3) == nil)
        check("an extra ring in a complete scan finishes", ScanPass.extra.next(passesCompleted: 3) == nil)
        check("an extra ring without the bottom offers the flip", ScanPass.extra.next(passesCompleted: 2) == .flipped)
        return results
    }
}
