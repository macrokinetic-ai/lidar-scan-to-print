// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
//
// Runs every ScanToPrintCore rule against synthetic good/bad meshes, with no
// Xcode, no XCTest, no Blender: `swift run selftest`. Mirrors
// Tests/ScanToPrintCoreTests/*.swift one-for-one (same cases, same
// expectations) so the two suites cannot quietly drift apart; the XCTest
// copies are the ones Xcode's Test navigator runs once Xcode is set up.
import Foundation
import ScanToPrintCore
import ScanToPrintCoreTestSupport

print("scan2print selftest (Command Line Tools, no Xcode needed)")
print(String(repeating: "=", count: 64))

runCase("closed box passes") { t in
    let report = MeshChecker.check(SyntheticMeshes.closedBox(), longestMM: 60.0)
    t.checkEqual(report.status, .pass, "status")
    t.checkEqual(report.boundaryEdges, 0, "boundary edges")
    t.checkEqual(report.nonManifoldEdges, 0, "non-manifold edges")
    if let d = report.dimensionsMM {
        t.checkClose(d.x, 60.0, accuracy: 0.001, "size x")
        t.checkClose(d.y, 40.0, accuracy: 0.001, "size y")
        t.checkClose(d.z, 20.0, accuracy: 0.001, "size z")
    } else {
        t.check(false, "dimensionsMM was nil")
    }
    t.checkClose(report.volumeMM3 ?? -1, 60.0 * 40.0 * 20.0, accuracy: 1.0, "volume")
}

runCase("closed sphere (stand-in for the Pony) passes") { t in
    let report = MeshChecker.check(SyntheticMeshes.closedSphere(radius: 0.0375), longestMM: 75.0)
    t.checkEqual(report.status, .pass, "status: \(report.reasons.joined(separator: "; "))")
    t.checkEqual(report.boundaryEdges, 0, "boundary edges")
    t.checkEqual(report.nonManifoldEdges, 0, "non-manifold edges")
}

runCase("missing bottom fails and names the bottom") { t in
    let report = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60.0)
    t.checkEqual(report.status, .fail, "status")
    t.check(report.boundaryEdges > 0, "boundary edges > 0")
    t.check(report.boundarySides.contains("the bottom"), "boundarySides contains 'the bottom', got \(report.boundarySides)")
    t.check(report.reasons.contains { $0.contains("the bottom") }, "a reason names 'the bottom'")
}

runCase("missing side (not bottom) fails and names that side") { t in
    var box = SyntheticMeshes.closedBox()
    let maxX = box.vertices.map(\.x).max()!
    box.triangles.removeAll { tri in
        [tri.a, tri.b, tri.c].allSatisfy { abs(box.vertices[$0].x - maxX) < 1e-9 }
    }
    let report = MeshChecker.check(box, longestMM: 60.0)
    t.checkEqual(report.status, .fail, "status")
    t.check(report.boundarySides.contains("the right side"), "boundarySides contains 'the right side', got \(report.boundarySides)")
}

runCase("non-manifold edge is detected") { t in
    let report = MeshChecker.check(SyntheticMeshes.boxWithNonManifoldEdge(), longestMM: 60.0)
    t.checkEqual(report.status, .fail, "status")
    t.check(report.nonManifoldEdges > 0, "non-manifold edges > 0")
}

runCase("point cloud is rejected") { t in
    let report = MeshChecker.check(SyntheticMeshes.pointCloud(), longestMM: 75.0)
    t.checkEqual(report.status, .error, "status")
    t.check(report.reasons.first?.contains("point cloud") ?? false, "reason mentions 'point cloud'")
}

runCase("close-bottom caps the hole and marks it amber") { t in
    var options = MeshChecker.Options()
    options.closeBottom = true
    let report = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60.0, options: options)
    t.checkEqual(report.status, .pass, "status: \(report.reasons.joined(separator: "; "))")
    t.checkEqual(report.closedPlaces.count, 1, "closed places count")
    t.checkEqual(report.closedPlaces.first?.side, "the bottom", "closed place side")
    t.check((report.closedPlaces.first?.addedFaceCount ?? 0) > 0, "closed place added faces")
}

runCase("close-bottom never closes a hole that is not the bottom") { t in
    var box = SyntheticMeshes.closedBox()
    let maxX = box.vertices.map(\.x).max()!
    box.triangles.removeAll { tri in
        [tri.a, tri.b, tri.c].allSatisfy { abs(box.vertices[$0].x - maxX) < 1e-9 }
    }
    var options = MeshChecker.Options()
    options.closeBottom = true
    let report = MeshChecker.check(box, longestMM: 60.0, options: options)
    t.checkEqual(report.status, .fail, "status (must still fail: this hole is on the right side, not the bottom)")
    t.checkEqual(report.closedPlaces.count, 0, "nothing silently closed")
}

runCase("reports the difference between the LiDAR size and the typed size") { t in
    let box = SyntheticMeshes.closedBox(sx: 0.074, sy: 0.04, sz: 0.02) // raw mesh says 74 mm
    let report = MeshChecker.check(box, longestMM: 75.0) // person typed 75 mm
    t.checkClose(report.longestSideMeasuredMM ?? -1, 74.0, accuracy: 0.01, "measured longest side")
    t.checkClose(report.sizeDifferenceMM ?? -1, 1.0, accuracy: 0.01, "size difference")
}

runCase("STL round-trip: binary STL bounding box matches the mesh") { t in
    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".stl")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var box = SyntheticMeshes.closedBox(sx: 60, sy: 40, sz: 20)
        box = MeshTopology.makeWindingConsistent(box)
        try STLIO.write(box, to: tmp.path)
        let (count, size) = try STLIO.readBoundingBox(path: tmp.path)
        t.checkEqual(count, box.triangles.count, "triangle count")
        t.checkClose(size.x, 60.0, accuracy: 1e-4, "stl size x")
        t.checkClose(size.y, 40.0, accuracy: 1e-4, "stl size y")
        t.checkClose(size.z, 20.0, accuracy: 1e-4, "stl size z")
    } catch {
        t.check(false, "threw \(error)")
    }
}

runCase("OBJ round-trip") { t in
    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let box = SyntheticMeshes.closedBox()
        try OBJIO.write(box, to: tmp.path)
        let loaded = try OBJIO.load(path: tmp.path)
        t.checkEqual(loaded.vertices.count, box.vertices.count, "vertex count")
        t.checkEqual(loaded.triangles.count, box.triangles.count, "triangle count")
    } catch {
        t.check(false, "threw \(error)")
    }
}

selfTestSummaryAndExit()
