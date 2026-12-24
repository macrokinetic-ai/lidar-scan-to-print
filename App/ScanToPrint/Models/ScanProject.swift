// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import Observation
import ScanToPrintCore

/// One scanned object. Everything lives in one folder under Documents/
/// Projects/<id>/ so a better engine can rebuild later without a new scan
/// (BRIEF.md Part 1: "All pictures and depth data are kept in the project"):
///
///   Images/            every photo (+ depth/gravity files Object Capture saves)
///   Sessions/          one new folder per capture session (CaptureFolders)
///   Logs/              what happened during each scan (ScanLog), stays here
///   quick.usdz         the quick on-phone model (.reduced), when built
///   state.json         everything below
@Observable
final class ScanProject: Identifiable, Codable {
    let id: UUID
    var name: String
    var createdAt: Date
    /// Circles that were really completed, one by one: an unfinished circle
    /// never counts, also when a later one was finished.
    var completedCircles: Set<ScanPass> = []
    var passesCompleted: Int { completedCircles.count }
    var circlePlan: [ScanPass] { ScanPass.plan(done: completedCircles, bottomSkippedOnPurpose: bottomSkippedOnPurpose) }
    /// The best estimate per circle (0-100), for the answer screen.
    var circlePercents: [Int: Int] = [:]
    var bottomSkippedOnPurpose: Bool = false
    /// The longest side of the real object in mm, typed by the person,
    /// measured with a ruler or caliper. nil until typed.
    var enteredLongestMM: Double?
    /// What the scan itself thinks that side is (from the quick model's
    /// bounding box, LiDAR scale), to show beside the entered number.
    var scannedLongestMM: Double?
    var captureStats: EnoughToPrint.CaptureStats?
    /// Camera coverage (which directions actually saw the object). From
    /// the synthetic set's manifest in the Simulator; on a real scan the
    /// Mac helper computes it from the solved camera poses.
    var coverage: CoverageCheck.Report?
    var lastAnswer: EnoughToPrint.Answer?
    /// Set when the capture used the MADE (synthetic) picture sets in the
    /// Simulator; shown in the UI so a synthetic test is never mistaken
    /// for a real scan.
    var isSyntheticTestData: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, createdAt, passesCompleted, completedCircles, circlePercents, bottomSkippedOnPurpose
        case enteredLongestMM, scannedLongestMM, captureStats, coverage, lastAnswer, isSyntheticTestData
    }

    init(name: String) {
        self.id = UUID()
        self.name = name
        self.createdAt = Date()
        try? FileManager.default.createDirectory(at: imagesURL, withIntermediateDirectories: true)
    }

    // Codable (Observation's @Observable needs explicit Codable plumbing).
    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        completedCircles = try c.decodeIfPresent(Set<ScanPass>.self, forKey: .completedCircles)
            ?? ScanPass.fromOldCount(c.decodeIfPresent(Int.self, forKey: .passesCompleted) ?? 0)
        circlePercents = try c.decodeIfPresent([Int: Int].self, forKey: .circlePercents) ?? [:]
        bottomSkippedOnPurpose = try c.decodeIfPresent(Bool.self, forKey: .bottomSkippedOnPurpose) ?? false
        enteredLongestMM = try c.decodeIfPresent(Double.self, forKey: .enteredLongestMM)
        scannedLongestMM = try c.decodeIfPresent(Double.self, forKey: .scannedLongestMM)
        captureStats = try c.decodeIfPresent(EnoughToPrint.CaptureStats.self, forKey: .captureStats)
        coverage = try c.decodeIfPresent(CoverageCheck.Report.self, forKey: .coverage)
        lastAnswer = try c.decodeIfPresent(EnoughToPrint.Answer.self, forKey: .lastAnswer)
        isSyntheticTestData = try c.decodeIfPresent(Bool.self, forKey: .isSyntheticTestData) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(passesCompleted, forKey: .passesCompleted)
        try c.encode(completedCircles, forKey: .completedCircles)
        try c.encode(circlePercents, forKey: .circlePercents)
        try c.encode(bottomSkippedOnPurpose, forKey: .bottomSkippedOnPurpose)
        try c.encodeIfPresent(enteredLongestMM, forKey: .enteredLongestMM)
        try c.encodeIfPresent(scannedLongestMM, forKey: .scannedLongestMM)
        try c.encodeIfPresent(captureStats, forKey: .captureStats)
        try c.encodeIfPresent(coverage, forKey: .coverage)
        try c.encodeIfPresent(lastAnswer, forKey: .lastAnswer)
        try c.encode(isSyntheticTestData, forKey: .isSyntheticTestData)
    }

    // MARK: locations

    static var projectsRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Projects")
    }
    var folderURL: URL { Self.projectsRoot.appendingPathComponent(id.uuidString) }
    var captureFolders: CaptureFolders { CaptureFolders(projectURL: folderURL) }
    var imagesURL: URL { captureFolders.imagesURL }
    var quickModelURL: URL { folderURL.appendingPathComponent("quick.usdz") }
    private var stateURL: URL { folderURL.appendingPathComponent("state.json") }

    var imageCount: Int { captureFolders.pictureCount }

    func save() {
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    static func loadAll() -> [ScanProject] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: projectsRoot, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("state.json")),
                  let project = try? JSONDecoder().decode(ScanProject.self, from: data) else { return nil }
            // Pictures of a scan that was cut off (app closed, phone off).
            // Runs once at launch, before any capture session exists.
            _ = try? project.captureFolders.importLeftovers()
            return project
        }.sorted { $0.createdAt > $1.createdAt }
    }
}
