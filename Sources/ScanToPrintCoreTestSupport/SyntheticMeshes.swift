// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// Small meshes built in code (no files, no Blender), shared by the XCTest
/// target (`swift test`, needs Xcode for XCTest.framework) and the `selftest`
/// executable (plain Swift + Foundation, runs under Command Line Tools
/// alone). These are NOT the same as the rendered-photo test sets in job
/// Part A (which test PhotogrammetrySession itself); these test the
/// mesh-check math directly, in under a second, with no Blender and no Xcode.
public enum SyntheticMeshes {

    /// A closed, watertight box. Raw units are "metres" by convention (x1000 = mm),
    /// sized to 0.06 x 0.04 x 0.02 (i.e. 60 x 40 x 20 mm when rawUnitsPerMM = 1000).
    public static func closedBox(sx: Double = 0.06, sy: Double = 0.04, sz: Double = 0.02) -> Mesh {
        let hx = sx / 2, hy = sy / 2, hz = sz / 2
        let corners = [
            Vec3(-hx, -hy, -hz), Vec3(hx, -hy, -hz), Vec3(hx, hy, -hz), Vec3(-hx, hy, -hz), // bottom 0-3
            Vec3(-hx, -hy, hz), Vec3(hx, -hy, hz), Vec3(hx, hy, hz), Vec3(-hx, hy, hz),      // top 4-7
        ]
        // Each face as two CCW (outward) triangles.
        let faces: [(Int, Int, Int, Int)] = [
            (0, 1, 2, 3), // bottom (z = -hz), normal should point -Z
            (7, 6, 5, 4), // top (z = +hz), normal should point +Z
            (0, 4, 5, 1), // front (y = -hy)
            (1, 5, 6, 2), // right (x = +hx)
            (2, 6, 7, 3), // back (y = +hy)
            (3, 7, 4, 0), // left (x = -hx)
        ]
        var triangles: [IndexTriangle] = []
        for (a, b, c, d) in faces {
            triangles.append(IndexTriangle(a, b, c))
            triangles.append(IndexTriangle(a, c, d))
        }
        return Mesh(vertices: corners, triangles: triangles)
    }

    /// The closed box with every triangle on the bottom face (z = -hz) removed.
    public static func boxMissingBottom(sx: Double = 0.06, sy: Double = 0.04, sz: Double = 0.02) -> Mesh {
        var mesh = closedBox(sx: sx, sy: sy, sz: sz)
        let minZ = mesh.vertices.map(\.z).min()!
        mesh.triangles.removeAll { t in
            [t.a, t.b, t.c].allSatisfy { abs(mesh.vertices[$0].z - minZ) < 1e-9 }
        }
        return mesh
    }

    /// The closed box with one triangle duplicated with reversed winding,
    /// so that edge is shared by 2 faces going the *same* direction twice
    /// plus the original correct face: 3 uses of that edge -> non-manifold.
    public static func boxWithNonManifoldEdge(sx: Double = 0.06, sy: Double = 0.04, sz: Double = 0.02) -> Mesh {
        var mesh = closedBox(sx: sx, sy: sy, sz: sz)
        if let first = mesh.triangles.first {
            mesh.triangles.append(first) // one more face sharing all 3 edges
        }
        return mesh
    }

    /// A UV sphere, closed, radius in metres.
    public static func closedSphere(radius: Double, rings: Int = 12, segments: Int = 20) -> Mesh {
        var vertices: [Vec3] = []
        var triangles: [IndexTriangle] = []
        for i in 0...rings {
            let theta = Double.pi * Double(i) / Double(rings) // 0 (top) ... pi (bottom)
            let y = cos(theta) * radius
            let r = sin(theta) * radius
            for j in 0..<segments {
                let phi = 2 * Double.pi * Double(j) / Double(segments)
                vertices.append(Vec3(r * cos(phi), r * sin(phi), y))
            }
        }
        func idx(_ i: Int, _ j: Int) -> Int { i * segments + (j % segments) }
        for i in 0..<rings {
            for j in 0..<segments {
                let a = idx(i, j), b = idx(i, j + 1), c = idx(i + 1, j + 1), d = idx(i + 1, j)
                triangles.append(IndexTriangle(a, b, c))
                triangles.append(IndexTriangle(a, c, d))
            }
        }
        return Mesh(vertices: vertices, triangles: triangles)
    }

    /// Point cloud only (vertices, no triangles) — must be rejected.
    public static func pointCloud() -> Mesh {
        Mesh(vertices: [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0)], triangles: [])
    }
}
