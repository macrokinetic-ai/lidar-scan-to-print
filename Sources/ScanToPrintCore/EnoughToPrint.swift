// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// The app's answer screen: "Enough to print" or "Not yet" (BRIEF.md Part 1).
/// It must rest on real checks, never on a feeling. Two layers:
///
/// 1. Capture checks (this file): passes completed, number of usable
///    pictures, share of low-light and blurred ones, bottom captured or
///    skipped on purpose. These run before any mesh exists.
/// 2. Mesh checks (`MeshChecker`): closed mesh, open edges (count and
///    place), bounding size against the entered size. These run after the
///    quick on-phone model.
///
/// `EnoughToPrint.decide` combines both. Every check gives pass/fail, the
/// number it measured and a plain reason - the UI only formats them.
public enum EnoughToPrint {

    /// What the capture flow measured. The app fills this from
    /// ObjectCaptureSession's real feedback; tests fill it by hand.
    public struct CaptureStats: Codable, Sendable {
        public var passesCompleted: Int       // of 3 (around, higher, flipped)
        public var usableImageCount: Int
        public var blurredShare: Double       // 0...1
        public var lowLightShare: Double      // 0...1
        public var bottomCaptured: Bool
        /// true when the person chose "cannot turn this object over";
        /// the bottom then stays open and that is said, not hidden.
        public var bottomSkippedOnPurpose: Bool
        /// Pictures looking up at the object from below the horizon
        /// (elevation <= -10 deg). nil = unknown (old projects). Job 2
        /// found 6 such pictures leave a ~2 mm bulge on the unseen bottom
        /// edge; the flip pass must be a full ring.
        public var lowAngleImageCount: Int?

        public init(passesCompleted: Int, usableImageCount: Int, blurredShare: Double,
                    lowLightShare: Double, bottomCaptured: Bool, bottomSkippedOnPurpose: Bool = false,
                    lowAngleImageCount: Int? = nil) {
            self.passesCompleted = passesCompleted
            self.usableImageCount = usableImageCount
            self.blurredShare = blurredShare
            self.lowLightShare = lowLightShare
            self.bottomCaptured = bottomCaptured
            self.bottomSkippedOnPurpose = bottomSkippedOnPurpose
            self.lowAngleImageCount = lowAngleImageCount
        }
    }

    /// One check's outcome: what was measured, against what bar, and a
    /// sentence a person can act on.
    public struct Check: Codable, Sendable {
        public var name: String
        public var passed: Bool
        public var measured: Double
        public var threshold: Double
        public var reason: String

        public init(name: String, passed: Bool, measured: Double, threshold: Double, reason: String) {
            self.name = name; self.passed = passed; self.measured = measured
            self.threshold = threshold; self.reason = reason
        }
    }

    public struct Answer: Codable, Sendable {
        public var enough: Bool
        public var checks: [Check]
        /// The sides with open edges, from the mesh layer, so "Not yet"
        /// can point at the missing side and send the scan back there.
        public var missingSides: [String]
        public var failedChecks: [Check] { checks.filter { !$0.passed } }
    }

    // The bars. One place, shared by phone and Mac, tests pin them.
    public static let minimumPasses = 3
    /// Without the flipped pass, when the person said the object cannot be
    /// turned over. The answer then says the bottom was not scanned.
    public static let minimumPassesBottomSkipped = 2
    public static let minimumUsableImages = 40
    public static let maximumBlurredShare = 0.30
    public static let maximumLowLightShare = 0.30
    /// Same bar as CoverageCheck.minLowAngleCount - job 2 measured a
    /// ~2 mm bulge on the bottom edge with only 6 pictures from below.
    public static let minimumLowAngleImages = CoverageCheck.minLowAngleCount

    public static func captureChecks(_ stats: CaptureStats) -> [Check] {
        var checks: [Check] = []
        let passesNeeded = stats.bottomSkippedOnPurpose ? minimumPassesBottomSkipped : minimumPasses
        checks.append(Check(
            name: "scan passes",
            passed: stats.passesCompleted >= passesNeeded,
            measured: Double(stats.passesCompleted), threshold: Double(passesNeeded),
            reason: stats.passesCompleted < passesNeeded
                ? "only \(stats.passesCompleted) of \(passesNeeded) passes done - go around again"
                : stats.bottomSkippedOnPurpose
                    ? "\(stats.passesCompleted) passes done, without the bottom"
                    : "all \(minimumPasses) passes done"))
        checks.append(Check(
            name: "usable pictures",
            passed: stats.usableImageCount >= minimumUsableImages,
            measured: Double(stats.usableImageCount), threshold: Double(minimumUsableImages),
            reason: stats.usableImageCount >= minimumUsableImages
                ? "\(stats.usableImageCount) usable pictures"
                : "only \(stats.usableImageCount) usable pictures (need \(minimumUsableImages)) - scan more of the object"))
        checks.append(Check(
            name: "blur",
            passed: stats.blurredShare <= maximumBlurredShare,
            measured: stats.blurredShare, threshold: maximumBlurredShare,
            reason: stats.blurredShare <= maximumBlurredShare
                ? "\(Int(stats.blurredShare * 100))% blurred"
                : "\(Int(stats.blurredShare * 100))% of pictures are blurred - move slower"))
        checks.append(Check(
            name: "light",
            passed: stats.lowLightShare <= maximumLowLightShare,
            measured: stats.lowLightShare, threshold: maximumLowLightShare,
            reason: stats.lowLightShare <= maximumLowLightShare
                ? "\(Int(stats.lowLightShare * 100))% low light"
                : "\(Int(stats.lowLightShare * 100))% of pictures are too dark - more light"))
        let bottomOK = stats.bottomCaptured || stats.bottomSkippedOnPurpose
        checks.append(Check(
            name: "bottom",
            passed: bottomOK,
            measured: stats.bottomCaptured ? 1 : 0, threshold: 1,
            reason: stats.bottomCaptured ? "bottom captured"
                : stats.bottomSkippedOnPurpose
                    ? "the bottom was not scanned, by your choice - it will stay open unless you choose Close bottom"
                    : "the bottom was not captured - turn the object over for the third pass"))
        // Low-angle pictures: only when the capture flow could count them
        // (and not when the bottom was skipped on purpose - then there are
        // none by choice, and the bottom check above already says so).
        if let lowAngle = stats.lowAngleImageCount, !stats.bottomSkippedOnPurpose {
            checks.append(Check(
                name: "low-angle pictures",
                passed: lowAngle >= minimumLowAngleImages,
                measured: Double(lowAngle), threshold: Double(minimumLowAngleImages),
                reason: lowAngle >= minimumLowAngleImages
                    ? "\(lowAngle) pictures from below"
                    : "only \(lowAngle) pictures from below (need \(minimumLowAngleImages)) - " +
                      "after turning it over, go all the way around, not just a few shots"))
        }
        return checks
    }

    /// Combine the capture layer with the mesh layer (pass `nil` before the
    /// quick model exists; the answer then rests on capture checks alone,
    /// and the app says the model is still coming). `coverage` is the
    /// camera-position check - the only thing that catches a side Apple's
    /// engine silently invented (job 2, point 4).
    public static func decide(capture: CaptureStats, coverage: CoverageCheck.Report? = nil,
                              mesh: ScanCheckReport?) -> Answer {
        var checks = captureChecks(capture)
        var missingSides: [String] = []

        if let coverage {
            let sidesOK = coverage.walkGapDeg <= CoverageCheck.maxWalkGapDeg
            checks.append(Check(
                name: "all sides seen",
                passed: sidesOK,
                measured: coverage.walkGapDeg, threshold: CoverageCheck.maxWalkGapDeg,
                reason: sidesOK
                    ? String(format: "biggest gap in the walk-around: %.0f degrees", coverage.walkGapDeg)
                    : "one side was never photographed" +
                      (coverage.walkGapSide.map { ": \($0)" } ?? "") +
                      String(format: " (%.0f degree gap) - go around again there", coverage.walkGapDeg)))
            if let side = coverage.walkGapSide, !sidesOK { missingSides.append(side) }
            if !capture.bottomSkippedOnPurpose {
                let underOK = coverage.lowAngleCount >= CoverageCheck.minLowAngleCount
                    && coverage.lowGapDeg <= CoverageCheck.maxLowGapDeg
                checks.append(Check(
                    name: "under side seen all round",
                    passed: underOK,
                    measured: Double(coverage.lowAngleCount),
                    threshold: Double(CoverageCheck.minLowAngleCount),
                    reason: underOK
                        ? "\(coverage.lowAngleCount) pictures from below, all the way around"
                        : coverage.failures.last
                            ?? "the under side was not seen properly - after the flip, go all the way around"))
                if !underOK { missingSides.append("the bottom") }
            }
        }

        if let mesh {
            checks.append(Check(
                name: "closed mesh",
                passed: mesh.boundaryEdges == 0,
                measured: Double(mesh.boundaryEdges), threshold: 0,
                reason: mesh.boundaryEdges == 0 ? "no open edges"
                    : "\(mesh.boundaryEdges) open edges at \(mesh.boundarySides.joined(separator: ", ")) - scan that side again"))
            checks.append(Check(
                name: "manifold",
                passed: mesh.nonManifoldEdges == 0,
                measured: Double(mesh.nonManifoldEdges), threshold: 0,
                reason: mesh.nonManifoldEdges == 0 ? "no non-manifold edges"
                    : "\(mesh.nonManifoldEdges) non-manifold edges - rescan, the surface folded over itself"))
            if let measured = mesh.longestSideMeasuredMM, let difference = mesh.sizeDifferenceMM {
                // Over 15% off usually means the scan locked onto the wrong
                // thing (the table, a hand) - worth saying, not worth failing
                // alone if everything else is clean. 15% is a first guess;
                // revisit with real-phone numbers (BRIEF "Proof" table).
                let share = abs(difference) / max(mesh.longestSideEnteredMM, 0.001)
                checks.append(Check(
                    name: "size against entered",
                    passed: share <= 0.15,
                    measured: measured, threshold: mesh.longestSideEnteredMM,
                    reason: share <= 0.15
                        ? String(format: "scan says %.1f mm, you entered %.1f mm (%+.1f mm)",
                                 measured, mesh.longestSideEnteredMM, -difference)
                        : String(format: "scan says %.1f mm but you entered %.1f mm - check the number, or rescan",
                                 measured, mesh.longestSideEnteredMM)))
            }
            for side in mesh.boundarySides where !missingSides.contains(side) {
                missingSides.append(side)
            }
        }

        return Answer(enough: checks.allSatisfy(\.passed), checks: checks, missingSides: missingSides)
    }
}
