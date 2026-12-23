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

        public init(passesCompleted: Int, usableImageCount: Int, blurredShare: Double,
                    lowLightShare: Double, bottomCaptured: Bool, bottomSkippedOnPurpose: Bool = false) {
            self.passesCompleted = passesCompleted
            self.usableImageCount = usableImageCount
            self.blurredShare = blurredShare
            self.lowLightShare = lowLightShare
            self.bottomCaptured = bottomCaptured
            self.bottomSkippedOnPurpose = bottomSkippedOnPurpose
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
    public static let minimumUsableImages = 40
    public static let maximumBlurredShare = 0.30
    public static let maximumLowLightShare = 0.30

    public static func captureChecks(_ stats: CaptureStats) -> [Check] {
        var checks: [Check] = []
        checks.append(Check(
            name: "scan passes",
            passed: stats.passesCompleted >= minimumPasses,
            measured: Double(stats.passesCompleted), threshold: Double(minimumPasses),
            reason: stats.passesCompleted >= minimumPasses
                ? "all \(minimumPasses) passes done"
                : "only \(stats.passesCompleted) of \(minimumPasses) passes done - go around again"))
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
                    ? "bottom skipped on purpose - it will stay open unless you choose Close bottom"
                    : "the bottom was not captured - turn the object over for the third pass"))
        return checks
    }

    /// Combine the capture layer with the mesh layer (pass `nil` before the
    /// quick model exists; the answer then rests on capture checks alone,
    /// and the app says the model is still coming).
    public static func decide(capture: CaptureStats, mesh: ScanCheckReport?) -> Answer {
        var checks = captureChecks(capture)
        var missingSides: [String] = []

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
            missingSides = mesh.boundarySides
        }

        return Answer(enough: checks.allSatisfy(\.passed), checks: checks, missingSides: missingSides)
    }
}
