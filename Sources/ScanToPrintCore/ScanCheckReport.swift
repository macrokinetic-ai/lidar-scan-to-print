// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

public enum ScanCheckStatus: String, Codable, Sendable { case pass = "PASS", fail = "FAIL", error = "ERROR" }

/// Same shape of answer as `scan_to_print.py`'s JSON report, so the app, the
/// Mac helper and this repo's root Blender tool can be compared side by
/// side. This is the ONE place both the phone and the Mac ask "is the mesh
/// itself printable" (BRIEF.md Part 3 / job file Part C). It does not know
/// about scan-capture quality (number of photos, blur, light) — see
/// `EnoughToPrint` for the layer above this one that the app shows first.
public struct ScanCheckReport: Codable, Sendable {
    public var tool = "scan2print (Swift)"
    public var version = "0.1.0"
    public var status: ScanCheckStatus
    public var reasons: [String]
    public var longestSideEnteredMM: Double
    public var longestSideMeasuredMM: Double?
    public var sizeDifferenceMM: Double?
    public var beforeCounts: Counts
    public var afterCounts: Counts
    public var mergedVertexCount: Int
    public var looseVerticesRemoved: Int
    public var partsFound: Int
    public var partsRemoved: Int
    public var partsRemovedFaces: Int
    public var partRule: String
    public var boundaryEdges: Int
    public var nonManifoldEdges: Int
    public var boundarySides: [String]
    public var closedPlaces: [ClosedPlaceReport]
    public var dimensionsMM: Dims?
    public var volumeMM3: Double?
    public var outputSTLPath: String?
    public var outputOBJPath: String?
    /// Camera-position coverage (job 2, point 4). nil when no camera
    /// positions were available (plain `check` on a mesh file).
    public var coverage: CoverageCheck.Report?
    /// true when the person chose "cannot turn it over". nil or false (also
    /// in older reports) = the bottom had to be scanned.
    public var bottomSkippedOnPurpose: Bool?
    /// How the rebuild went, in plain words. Never changes the result.
    public var notes: [String]?
    /// Set when the person asked for a stand to be cut off.
    public var standCut: StandCut?

    /// The size by the printed scan sheet. Only shown next to the size the
    /// person typed: the typed size always decides.
    public var sheet: SheetSize?

    public struct SheetSize: Codable, Sendable {
        public var longestMM: Double
        public var checkLineMM: Double
        public var corners: Int
        public var errorMM: Double
        /// Sheet against the phone's own depth measure, 1 = the same. nil =
        /// the pictures are not from a phone.
        public var againstPhone: Double?
        /// More than the phone's depth can be wrong by on a small object.
        public var disagreesWithPhone: Bool { againstPhone.map { abs($0 - 1) > 0.08 } ?? false }
    }

    public mutating func compare(sheet: ScanSheet.Reading, checkLineMM: Double, mmPerUnit: Double, fromPhone: Bool) {
        guard let measured = longestSideMeasuredMM, mmPerUnit > 0 else { return }
        let real = sheet.mmPerUnit * checkLineMM / 100
        self.sheet = SheetSize(longestMM: measured / mmPerUnit * real, checkLineMM: checkLineMM, corners: sheet.corners,
                               errorMM: sheet.errorMM, againstPhone: fromPhone ? real / mmPerUnit : nil)
    }

    /// What to tell the person after the Mac's checks. The full report is
    /// for whoever wants the numbers.
    public var advice: CheckText.MacAdvice {
        if status == .pass { return .passed }
        if status == .error { return .notChecked }
        if reasons.contains(where: { $0.contains(TwoSetRebuild.addMarks) }) { return .addMarks }
        if let coverage, !coverage.passed { return .sidesMissing }
        return boundaryEdges > 0 ? .holes : .other
    }

    /// The scan sheet and the typed size are too far apart to be explained by
    /// a model that is a little thin. The typed size still decides, and it
    /// hides a wrong shape: a plain vase came out 5 mm too thin all round.
    public var sizeDoubt: (sheetMM: Double, typedMM: Double)? {
        guard let sheet, abs(longestSideEnteredMM / sheet.longestMM - 1) > 0.05 else { return nil }
        return (sheet.longestMM, longestSideEnteredMM)
    }

    public struct StandCut: Codable, Sendable {
        public var heightMM: Double     // in the scan's own size, from the lowest point
        public var flatFaces: Int
        public init(heightMM: Double, flatFaces: Int) { self.heightMM = heightMM; self.flatFaces = flatFaces }
    }

    /// Add what the camera positions say, and whether the bottom was left
    /// out on purpose. A coverage failure beats a clean mesh check: a
    /// watertight mesh over unseen sides is INVENTED surface - Apple's
    /// engine closes such holes itself (job 2, point 4).
    public mutating func apply(coverage: CoverageCheck.Report?, bottomSkippedOnPurpose: Bool) {
        self.coverage = coverage
        if let coverage, !coverage.passed {
            if status == .pass { reasons = [] }
            status = .fail
            reasons.append(contentsOf: coverage.failures)
        }
        guard bottomSkippedOnPurpose else { return }
        self.bottomSkippedOnPurpose = true
        reasons.append(boundarySides.contains("the bottom")
            ? "the bottom was NOT scanned, on purpose, and it is open - --close-bottom closes it flat"
            : "the bottom was NOT scanned, on purpose - its closed surface is made up by the app, not measured")
    }

    /// The rebuild itself went wrong. `certain`: the shape cannot be trusted
    /// whatever the other checks say. Otherwise it only explains a failure
    /// that is there already, so it comes first.
    public mutating func apply(trouble: String, certain: Bool) {
        guard certain || status == .fail else { return }
        if status == .pass { reasons = [] }
        if status != .error { status = .fail }
        reasons.insert(trouble, at: 0)
    }

    public struct Counts: Codable, Sendable { public var vertices: Int; public var triangles: Int }
    public struct Dims: Codable, Sendable { public var x: Double; public var y: Double; public var z: Double }
    public struct ClosedPlaceReport: Codable, Sendable {
        public var side: String
        public var addedFaceCount: Int
        public init(_ p: CloseBottomHoles.ClosedPlace) { side = p.side; addedFaceCount = p.addedFaceCount }
    }

    /// One-page, human-readable report — the same information as the JSON,
    /// formatted for a terminal or a text file (used for the Mac helper's
    /// "a one-page report" and job file Part B.2).
    public func formatted() -> String {
        var lines: [String] = []
        lines.append(String(repeating: "=", count: 64))
        lines.append("\(tool) \(version)")
        lines.append(String(repeating: "=", count: 64))
        lines.append("before          \(beforeCounts.vertices) vertices, \(beforeCounts.triangles) triangles")
        lines.append("merged          \(mergedVertexCount) duplicate vertices")
        lines.append("loose removed   \(looseVerticesRemoved) vertices")
        lines.append("parts           \(partsFound) found, \(partsRemoved) removed (\(partsRemovedFaces) faces)  [\(partRule)]")
        lines.append("after           \(afterCounts.vertices) vertices, \(afterCounts.triangles) triangles")
        lines.append(String(format: "entered size    %.2f mm (longest side)", longestSideEnteredMM))
        if let measured = longestSideMeasuredMM, let diff = sizeDifferenceMM {
            lines.append(String(format: "scan's own size %.2f mm (longest side), difference %.2f mm", measured, diff))
        }
        if let sheet {
            lines.append(String(format: "by scan sheet   %.2f mm (longest side); your size differs by %+.1f%% and is the one used",
                                sheet.longestMM, (longestSideEnteredMM / sheet.longestMM - 1) * 100))
            lines.append(sizeDoubt == nil
                ? "                (up to 4% is normal: the rebuild comes out about 1 mm thin all round)"
                : "                CHECK: too much. Measure the longest side again, and the sheet's 100 mm line. If both are right, the shape is wrong")
            lines.append(sheet.checkLineMM == 100
                ? "                if the sheet's 100 mm line is not exactly 100 mm on paper, give its length with --check-line-mm"
                : String(format: "                with the sheet's 100 mm line measured as %.1f mm", sheet.checkLineMM))
            if sheet.disagreesWithPhone {
                lines.append(String(format: "                CHECK: the phone's own measure differs by %.0f%% - was the sheet printed at 100%%?",
                                    abs(sheet.againstPhone! - 1) * 100))
            }
        }
        if let d = dimensionsMM {
            lines.append(String(format: "size (mm)       X %.2f  x  Y %.2f  x  Z %.2f", d.x, d.y, d.z))
        }
        lines.append("open edges      \(boundaryEdges)   (must be 0)")
        if !boundarySides.isEmpty {
            lines.append("open edges at   \(boundarySides.joined(separator: ", "))")
        }
        lines.append("non-manifold    \(nonManifoldEdges)   (must be 0)")
        if let cov = coverage {
            lines.append("cameras         \(cov.cameraCount) solved, \(cov.lowAngleCount) from below " +
                         String(format: "(walk gap %.0f deg, low gap %.0f deg)", cov.walkGapDeg, cov.lowGapDeg))
            for f in cov.failures { lines.append("coverage        FAIL: \(f)") }
            if cov.passed {
                lines.append("coverage        " + (bottomSkippedOnPurpose == true
                    ? "every side was really seen, but NOT the bottom (left out on purpose)"
                    : "every side and the under side were really seen"))
            }
        }
        if let v = volumeMM3 {
            lines.append(String(format: "volume          %.1f mm^3 (%.2f cm^3)", v, v / 1000.0))
        } else {
            lines.append("volume          n/a (mesh is not closed)")
        }
        if !closedPlaces.isEmpty {
            lines.append("closed by tool  " + closedPlaces.map { "\($0.side) (\($0.addedFaceCount) faces, amber)" }.joined(separator: "; "))
        }
        if let cut = standCut {
            lines.append(String(format: "stand cut off   level cut %.1f mm above the lowest point (scan's own size)", cut.heightMM))
            lines.append("                \(cut.flatFaces) flat places there were cut and closed by the app, not measured")
        }
        for note in notes ?? [] { lines.append("note            \(note)") }
        lines.append(String(repeating: "-", count: 64))
        lines.append("RESULT          \(status.rawValue)")
        for r in reasons { lines.append("  - \(r)") }
        if let p = outputSTLPath { lines.append("STL written     \(p)") } else { lines.append("STL written     no") }
        lines.append(String(repeating: "=", count: 64))
        return lines.joined(separator: "\n")
    }

    public func writeJSON(to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: URL(fileURLWithPath: path))
    }
}
