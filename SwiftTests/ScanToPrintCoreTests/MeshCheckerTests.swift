// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import XCTest
import ScanToPrintCore
import ScanToPrintCoreTestSupport

final class MeshCheckerTests: XCTestCase {

    func testClosedBoxPasses() {
        let box = SyntheticMeshes.closedBox() // 0.06 x 0.04 x 0.02 metres
        let report = MeshChecker.check(box, longestMM: 60.0)
        XCTAssertEqual(report.status, .pass)
        XCTAssertEqual(report.boundaryEdges, 0)
        XCTAssertEqual(report.nonManifoldEdges, 0)
        XCTAssertNotNil(report.dimensionsMM)
        XCTAssertEqual(report.dimensionsMM!.x, 60.0, accuracy: 0.001)
        XCTAssertEqual(report.dimensionsMM!.y, 40.0, accuracy: 0.001)
        XCTAssertEqual(report.dimensionsMM!.z, 20.0, accuracy: 0.001)
        XCTAssertNotNil(report.volumeMM3)
        XCTAssertEqual(report.volumeMM3!, 60.0 * 40.0 * 20.0, accuracy: 1.0)
    }

    func testClosedSpherePasses() {
        let sphere = SyntheticMeshes.closedSphere(radius: 0.0375) // 75 mm across, like the Pony
        let report = MeshChecker.check(sphere, longestMM: 75.0)
        XCTAssertEqual(report.status, .pass, report.reasons.joined(separator: "; "))
        XCTAssertEqual(report.boundaryEdges, 0)
        XCTAssertEqual(report.nonManifoldEdges, 0)
    }

    func testMissingBottomFailsAndNamesTheBottom() {
        let box = SyntheticMeshes.boxMissingBottom()
        let report = MeshChecker.check(box, longestMM: 60.0)
        XCTAssertEqual(report.status, .fail)
        XCTAssertGreaterThan(report.boundaryEdges, 0)
        XCTAssertTrue(report.boundarySides.contains("the bottom"),
                      "expected 'the bottom' in \(report.boundarySides)")
        XCTAssertTrue(report.reasons.contains { $0.contains("the bottom") })
    }

    func testNonManifoldEdgeIsDetected() {
        let box = SyntheticMeshes.boxWithNonManifoldEdge()
        let report = MeshChecker.check(box, longestMM: 60.0)
        XCTAssertEqual(report.status, .fail)
        XCTAssertGreaterThan(report.nonManifoldEdges, 0)
    }

    func testPointCloudIsRejected() {
        let report = MeshChecker.check(SyntheticMeshes.pointCloud(), longestMM: 75.0)
        XCTAssertEqual(report.status, .error)
        XCTAssertTrue(report.reasons.first?.contains("point cloud") ?? false)
    }

    func testCloseBottomCapsTheHoleAndMarksItAmber() {
        let box = SyntheticMeshes.boxMissingBottom()
        var options = MeshChecker.Options()
        options.closeBottom = true
        let report = MeshChecker.check(box, longestMM: 60.0, options: options)
        XCTAssertEqual(report.status, .pass, report.reasons.joined(separator: "; "))
        XCTAssertEqual(report.closedPlaces.count, 1)
        XCTAssertEqual(report.closedPlaces.first?.side, "the bottom")
        XCTAssertGreaterThan(report.closedPlaces.first?.addedFaceCount ?? 0, 0)
    }

    func testCloseBottomDoesNothingWhenThereIsNoBottomHole() {
        // A box missing a *side* face (not the bottom): closeBottom must not
        // touch it, and the check must still fail (never close in silence).
        var box = SyntheticMeshes.closedBox()
        let maxX = box.vertices.map(\.x).max()!
        box.triangles.removeAll { t in
            [t.a, t.b, t.c].allSatisfy { abs(box.vertices[$0].x - maxX) < 1e-9 }
        }
        var options = MeshChecker.Options()
        options.closeBottom = true
        let report = MeshChecker.check(box, longestMM: 60.0, options: options)
        XCTAssertEqual(report.status, .fail)
        XCTAssertEqual(report.closedPlaces.count, 0)
        XCTAssertTrue(report.boundarySides.contains("the right side"))
    }

    func testSizeDifferenceReportsLiDARVsTypedSize() {
        // Raw mesh says 0.074 m (= 74 mm) longest side; the person typed 75 mm.
        let box = SyntheticMeshes.closedBox(sx: 0.074, sy: 0.04, sz: 0.02)
        let report = MeshChecker.check(box, longestMM: 75.0)
        XCTAssertEqual(report.longestSideMeasuredMM!, 74.0, accuracy: 0.01)
        XCTAssertEqual(report.sizeDifferenceMM!, 1.0, accuracy: 0.01)
    }

    func testOptionsRawUnitsPerMMOneForMeshesAlreadyInMillimetres() {
        var options = MeshChecker.Options()
        options.rawUnitsPerMM = 1.0
        let box = SyntheticMeshes.closedBox(sx: 60, sy: 40, sz: 20) // already "mm"
        let report = MeshChecker.check(box, longestMM: 60.0, options: options)
        XCTAssertEqual(report.status, .pass)
        XCTAssertEqual(report.dimensionsMM!.x, 60.0, accuracy: 0.001)
    }
}
