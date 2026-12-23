// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import XCTest
import ScanToPrintCore
import ScanToPrintCoreTestSupport

final class MeshIOTests: XCTestCase {

    func testOBJRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let box = SyntheticMeshes.closedBox()
        try OBJIO.write(box, to: tmp.path)
        let loaded = try OBJIO.load(path: tmp.path)
        XCTAssertEqual(loaded.vertices.count, box.vertices.count)
        XCTAssertEqual(loaded.triangles.count, box.triangles.count)
        for (a, b) in zip(loaded.vertices, box.vertices) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-9)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-9)
            XCTAssertEqual(a.z, b.z, accuracy: 1e-9)
        }
    }

    func testOBJLoadRejectsPointCloud() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try "v 0 0 0\nv 1 0 0\nv 0 1 0\n".write(to: tmp, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try OBJIO.load(path: tmp.path))
    }

    func testSTLBinaryRoundTripBoundingBox() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".stl")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var box = SyntheticMeshes.closedBox(sx: 60, sy: 40, sz: 20) // already mm-sized for this test
        box = MeshTopology.makeWindingConsistent(box)
        try STLIO.write(box, to: tmp.path)
        let (count, size) = try STLIO.readBoundingBox(path: tmp.path)
        XCTAssertEqual(count, box.triangles.count)
        XCTAssertEqual(size.x, 60.0, accuracy: 1e-4)
        XCTAssertEqual(size.y, 40.0, accuracy: 1e-4)
        XCTAssertEqual(size.z, 20.0, accuracy: 1e-4)
    }
}
