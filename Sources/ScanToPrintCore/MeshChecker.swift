// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// The one shared "is this mesh enough to print" engine (job file Part C):
/// "One shared Swift package used by the app and the Mac. Real checks only."
/// Same pipeline as `scan_to_print.py` (merge, clean, parts, scale, normals,
/// boundary/non-manifold check), reimplemented in pure Swift so it runs on
/// the phone too, without Blender. New vs the Python tool: an auto scale
/// from a single "longest side" number (no manual calibration points, since
/// the app cannot ask someone to click two vertices), and named "close
/// bottom" / "close holes" steps that are off unless asked.
public enum MeshChecker {

    public struct Options {
        /// Vertices closer than this (in the mesh's own raw units, e.g.
        /// metres out of PhotogrammetrySession) are welded together.
        public var mergeDistance: Double
        public var partRule: MeshCleanup.PartRule
        /// How many of the mesh's raw units make one millimetre, before the
        /// `--longest-mm` calibration is applied. PhotogrammetrySession and
        /// ARKit/LiDAR both report in metres, so the default is 1000. Tests
        /// that build a mesh already in millimetres should pass 1.0.
        public var rawUnitsPerMM: Double
        public var closeBottom: Bool
        public var closeHoles: Bool

        public init(mergeDistance: Double = 0.0001, partRule: MeshCleanup.PartRule = .keepLargestOnly,
                    rawUnitsPerMM: Double = 1000.0, closeBottom: Bool = false, closeHoles: Bool = false) {
            self.mergeDistance = mergeDistance
            self.partRule = partRule
            self.rawUnitsPerMM = rawUnitsPerMM
            self.closeBottom = closeBottom
            self.closeHoles = closeHoles
        }
    }

    public static func check(_ rawMesh: Mesh, longestMM: Double, options: Options = Options()) -> ScanCheckReport {
        var report = ScanCheckReport(
            status: .error, reasons: [], longestSideEnteredMM: longestMM,
            beforeCounts: .init(vertices: rawMesh.vertices.count, triangles: rawMesh.triangles.count),
            afterCounts: .init(vertices: 0, triangles: 0), mergedVertexCount: 0, looseVerticesRemoved: 0,
            partsFound: 0, partsRemoved: 0, partsRemovedFaces: 0, partRule: "", boundaryEdges: 0,
            nonManifoldEdges: 0, boundarySides: [], closedPlaces: [])

        guard longestMM.isFinite, longestMM > 0 else {
            report.reasons = ["--longest-mm must be a positive number, got \(longestMM)"]
            return report
        }
        guard !rawMesh.triangles.isEmpty else {
            report.reasons = [MeshIOError.noFaces(vertexCount: rawMesh.vertices.count).description]
            return report
        }

        var mesh = rawMesh
        let (merged, mergedCount) = MeshCleanup.mergeDuplicateVertices(mesh, distance: options.mergeDistance)
        mesh = merged
        report.mergedVertexCount = mergedCount

        let (looseless, looseCount) = MeshCleanup.removeLooseVertices(mesh)
        mesh = looseless
        report.looseVerticesRemoved = looseCount

        let (partApplied, dropped, droppedFaces, found, ruleText) = MeshCleanup.applyPartRule(mesh, rule: options.partRule)
        mesh = partApplied
        report.partsFound = found
        report.partsRemoved = dropped
        report.partsRemovedFaces = droppedFaces
        report.partRule = ruleText

        guard !mesh.triangles.isEmpty else {
            report.reasons = ["nothing left after cleanup (every part was removed)"]
            return report
        }

        guard let rawLongest = mesh.longestBoundingBoxDimension(), rawLongest > 1e-12 else {
            report.reasons = ["the mesh has no size (all points are at the same place)"]
            return report
        }
        // "The scan's own size": PhotogrammetrySession/ARKit already reports
        // real-world metres, with no calibration from us. We show this next
        // to the typed value so the difference (LiDAR error) is visible,
        // exactly as BRIEF.md Part "What is true" asks for - but we always
        // scale the OUTPUT to the typed value, never to this raw guess
        // (museum study: scaling by a measured length, not sensor instinct,
        // is what gets sub-millimetre error).
        let measuredMM = rawLongest * options.rawUnitsPerMM
        report.longestSideMeasuredMM = measuredMM
        report.sizeDifferenceMM = longestMM - measuredMM

        let scaleFactor = longestMM / rawLongest
        mesh.scale(by: scaleFactor)

        mesh = MeshTopology.makeWindingConsistent(mesh)

        if options.closeBottom {
            let (closed, places) = CloseBottomHoles.closeBottom(mesh)
            mesh = closed
            report.closedPlaces.append(contentsOf: places.map(ScanCheckReport.ClosedPlaceReport.init))
        }
        if options.closeHoles {
            let (closed, places) = CloseBottomHoles.closeHoles(mesh)
            mesh = closed
            report.closedPlaces.append(contentsOf: places.map(ScanCheckReport.ClosedPlaceReport.init))
        }
        if !report.closedPlaces.isEmpty {
            // Capping added faces whose winding may disagree with their
            // neighbours; make the whole mesh consistent once more.
            mesh = MeshTopology.makeWindingConsistent(mesh)
        }

        report.afterCounts = .init(vertices: mesh.vertices.count, triangles: mesh.triangles.count)

        let counts = MeshTopology.edgeCounts(mesh)
        report.boundaryEdges = counts.boundary
        report.nonManifoldEdges = counts.nonManifold
        let loops = MeshTopology.boundaryLoops(mesh)
        report.boundarySides = Array(Set(loops.map { $0.side })).sorted()

        guard let bb = mesh.boundingBox() else {
            report.reasons = ["the mesh has no size after cleanup"]
            return report
        }
        let size = bb.max - bb.min
        report.dimensionsMM = .init(x: size.x, y: size.y, z: size.z)

        let closed = counts.boundary == 0 && counts.nonManifold == 0
        if closed {
            var volume = mesh.signedVolume()
            if volume < 0 { mesh.flipAllFaces(); volume = -volume }
            report.volumeMM3 = volume
            report.status = .pass
            report.reasons = ["0 open boundary edges and 0 non-manifold edges"]
        } else {
            report.status = .fail
            var reasons: [String] = []
            if counts.boundary > 0 {
                let where_ = report.boundarySides.isEmpty ? "" : " at \(report.boundarySides.joined(separator: ", "))"
                reasons.append("\(counts.boundary) open boundary edges\(where_): the mesh has a hole or an open border there")
            }
            if counts.nonManifold > 0 {
                reasons.append("\(counts.nonManifold) non-manifold edges: some edges are shared by 3+ faces, " +
                               "or by two faces that disagree about inside and outside")
            }
            report.reasons = reasons
        }
        return report
    }
}
