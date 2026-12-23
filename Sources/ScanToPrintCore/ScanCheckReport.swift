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
