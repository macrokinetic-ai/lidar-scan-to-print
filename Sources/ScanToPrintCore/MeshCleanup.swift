// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Cleanup steps ported from `scan_to_print.py` (steps 4-6 of its pipeline),
/// so the app (on the phone) and the Mac helper judge a mesh the same way,
/// without needing Blender at runtime.
public enum MeshCleanup {

    public struct Result {
        public var mergedVertexCount: Int
        public var looseVerticesRemoved: Int
        public var partsFound: Int
        public var partsRemoved: Int
        public var partsRemovedFaces: Int
        public var partRule: String
    }

    /// Weld vertices closer than `distance` apart. Uses a uniform grid so it
    /// stays fast on a few hundred thousand points (no O(n^2) scan).
    /// Returns the new mesh and how many vertices were merged away.
    public static func mergeDuplicateVertices(_ mesh: Mesh, distance: Double) -> (Mesh, Int) {
        guard distance > 0, !mesh.vertices.isEmpty else { return (mesh, 0) }
        let cell = max(distance, 1e-12)
        func key(_ v: Vec3) -> [Int] { [Int(floor(v.x / cell)), Int(floor(v.y / cell)), Int(floor(v.z / cell))] }

        var buckets: [Int64: [Int]] = [:]
        func hash(_ k: [Int]) -> Int64 {
            // Cheap spatial hash; collisions just mean a couple of extra
            // distance checks, never a wrong merge (we still compare coordinates).
            var h: Int64 = 1469598103934665603
            for c in k { h = (h ^ Int64(c)) &* 1099511628211 }
            return h
        }
        for (i, v) in mesh.vertices.enumerated() {
            buckets[hash(key(v)), default: []].append(i)
        }

        var remap = [Int](repeating: -1, count: mesh.vertices.count)
        var newVertices: [Vec3] = []
        newVertices.reserveCapacity(mesh.vertices.count)
        let dist2 = distance * distance

        for (i, v) in mesh.vertices.enumerated() {
            if remap[i] != -1 { continue }
            let newIndex = newVertices.count
            newVertices.append(v)
            remap[i] = newIndex
            let base = key(v)
            for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                let k = [base[0] + dx, base[1] + dy, base[2] + dz]
                guard let candidates = buckets[hash(k)] else { continue }
                for j in candidates where remap[j] == -1 {
                    if mesh.vertices[j].distance(to: v) * mesh.vertices[j].distance(to: v) <= dist2 {
                        remap[j] = newIndex
                    }
                }
            }}}
        }

        let merged = mesh.vertices.count - newVertices.count
        var out = Mesh(vertices: newVertices, triangles: [])
        out.triangles = mesh.triangles.compactMap { t in
            let a = remap[t.a], b = remap[t.b], c = remap[t.c]
            guard a != b, b != c, a != c else { return nil } // degenerate after welding
            var nt = IndexTriangle(a, b, c)
            nt.addedByTool = t.addedByTool
            return nt
        }
        return (out, merged)
    }

    /// Drop vertices no triangle refers to (the equivalent of the Python
    /// tool's "loose vertices"; we have no standalone edge elements since we
    /// only read triangles, so there is no separate "loose edges" count).
    public static func removeLooseVertices(_ mesh: Mesh) -> (Mesh, Int) {
        var used = [Bool](repeating: false, count: mesh.vertices.count)
        for t in mesh.triangles { used[t.a] = true; used[t.b] = true; used[t.c] = true }
        var remap = [Int](repeating: -1, count: mesh.vertices.count)
        var newVertices: [Vec3] = []
        for (i, keep) in used.enumerated() where keep {
            remap[i] = newVertices.count
            newVertices.append(mesh.vertices[i])
        }
        let removed = mesh.vertices.count - newVertices.count
        var out = Mesh(vertices: newVertices, triangles: [])
        out.triangles = mesh.triangles.map { t in
            var nt = IndexTriangle(remap[t.a], remap[t.b], remap[t.c])
            nt.addedByTool = t.addedByTool
            return nt
        }
        return (out, removed)
    }

    /// Connected parts of the mesh, grouped by shared vertices (union-find).
    /// Returns, for each part, the triangle indices that belong to it.
    public static func connectedParts(_ mesh: Mesh) -> [[Int]] {
        var parent = Array(0..<mesh.vertices.count)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
        for t in mesh.triangles { union(t.a, t.b); union(t.b, t.c) }

        var faceGroups: [Int: [Int]] = [:]
        for (fi, t) in mesh.triangles.enumerated() {
            faceGroups[find(t.a), default: []].append(fi)
        }
        return Array(faceGroups.values)
    }

    public enum PartRule {
        case keepAll
        case keepLargestOnly
        case removeSmallerThan(Int)
    }

    /// Apply the largest-part / min-part-faces rule described in the README.
    public static func applyPartRule(_ mesh: Mesh, rule: PartRule) -> (Mesh, dropped: Int, droppedFaces: Int, found: Int, ruleText: String) {
        let parts = connectedParts(mesh)
        var keepFaceIndices = Set<Int>()
        var droppedFaces = 0
        var droppedParts = 0
        let ruleText: String
        switch rule {
        case .keepAll:
            for p in parts { keepFaceIndices.formUnion(p) }
            ruleText = "kept all parts (0 = off)"
        case .keepLargestOnly:
            let biggestIndex = parts.indices.max(by: { parts[$0].count < parts[$1].count })
            for (i, p) in parts.enumerated() {
                if i == biggestIndex {
                    keepFaceIndices.formUnion(p)
                } else {
                    droppedFaces += p.count
                    droppedParts += 1
                }
            }
            ruleText = "kept largest part only"
        case .removeSmallerThan(let n):
            for p in parts {
                if p.count < n {
                    droppedFaces += p.count
                    droppedParts += 1
                } else {
                    keepFaceIndices.formUnion(p)
                }
            }
            ruleText = "removed parts with < \(n) faces"
        }
        var out = mesh
        out.triangles = keepFaceIndices.sorted().map { mesh.triangles[$0] }
        return (out, droppedParts, droppedFaces, parts.count, ruleText)
    }
}
