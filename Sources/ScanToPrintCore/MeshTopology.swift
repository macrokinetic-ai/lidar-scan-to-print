// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Edge analysis: open (boundary) edges, non-manifold edges, consistent
/// outward normals, and labelling which side of the object a hole is on
/// ("the bottom", "the left side", ...). This is the Swift equivalent of
/// steps 8-9 of `scan_to_print.py` (`bmesh.ops.recalc_face_normals`, the
/// boundary/non-manifold counts), plus a new feature the Python tool does
/// not have: naming *where* a hole is, which the bad test sets in part A
/// need ("every bad set must fail for the RIGHT reason and name the missing
/// side").
public enum MeshTopology {

    struct EdgeKey: Hashable {
        let lo: Int
        let hi: Int
        init(_ a: Int, _ b: Int) { lo = min(a, b); hi = max(a, b) }
    }

    /// One occurrence of an edge inside a specific triangle, in the
    /// direction that triangle's winding gives it.
    private struct Occurrence {
        var face: Int
        var from: Int
        var to: Int
    }

    private static func edgeMap(_ mesh: Mesh) -> [EdgeKey: [Occurrence]] {
        var map: [EdgeKey: [Occurrence]] = [:]
        for (fi, t) in mesh.triangles.enumerated() {
            let edges = [(t.a, t.b), (t.b, t.c), (t.c, t.a)]
            for (from, to) in edges {
                map[EdgeKey(from, to), default: []].append(Occurrence(face: fi, from: from, to: to))
            }
        }
        return map
    }

    public struct EdgeCounts {
        public var boundary: Int
        public var nonManifold: Int
    }

    /// Boundary = used by exactly 1 face. Non-manifold = used by 3+ faces,
    /// or by exactly 2 faces that both run the edge the same direction
    /// (meaning the two faces disagree about which side is "outside" -
    /// `e.is_contiguous == false` in Blender's bmesh).
    public static func edgeCounts(_ mesh: Mesh) -> EdgeCounts {
        let map = edgeMap(mesh)
        var boundary = 0, nonManifold = 0
        for occurrences in map.values {
            if occurrences.count == 1 {
                boundary += 1
            } else if occurrences.count == 2 {
                if occurrences[0].from == occurrences[1].from {
                    nonManifold += 1 // same direction twice: not contiguous
                }
            } else if occurrences.count > 2 {
                nonManifold += 1
            }
        }
        return EdgeCounts(boundary: boundary, nonManifold: nonManifold)
    }

    /// Make winding consistent across the mesh by a breadth-first flood fill
    /// over faces that share a clean 2-face edge (mirrors
    /// `bmesh.ops.recalc_face_normals`'s flood fill, run separately per
    /// connected island so one bad face elsewhere cannot flip everything).
    /// Faces joined only by non-manifold or boundary edges are left as
    /// imported — there is no "correct" direction to flood from there.
    public static func makeWindingConsistent(_ mesh: Mesh) -> Mesh {
        let map = edgeMap(mesh)
        var adjacency: [Int: [(Int, Bool)]] = [:] // face -> [(other face, sameDirection)]
        for occurrences in map.values where occurrences.count == 2 {
            let x = occurrences[0], y = occurrences[1]
            let sameDirection = x.from == y.from
            adjacency[x.face, default: []].append((y.face, sameDirection))
            adjacency[y.face, default: []].append((x.face, sameDirection))
        }

        var visited = [Bool](repeating: false, count: mesh.triangles.count)
        var flip = [Bool](repeating: false, count: mesh.triangles.count)
        var out = mesh

        for start in mesh.triangles.indices where !visited[start] {
            visited[start] = true
            var queue = [start]
            var head = 0
            while head < queue.count {
                let f = queue[head]; head += 1
                for (other, sameDirection) in adjacency[f] ?? [] where !visited[other] {
                    visited[other] = true
                    // If the shared edge ran the same direction in both
                    // faces, their windings disagree, so the neighbour must
                    // flip relative to `f` (taking `f`'s current flip state
                    // into account).
                    flip[other] = sameDirection ? !flip[f] : flip[f]
                    queue.append(other)
                }
            }
        }

        for i in out.triangles.indices where flip[i] {
            let t = out.triangles[i]
            out.triangles[i] = {
                var nt = IndexTriangle(t.a, t.c, t.b)
                nt.addedByTool = t.addedByTool
                return nt
            }()
        }
        return out
    }

    public struct BoundaryLoop {
        public var vertexIndices: [Int]
        public var centroid: Vec3
        /// A short, human name for where this loop sits on the object, e.g.
        /// "the bottom", "the left side". Relative to the mesh's own
        /// bounding box; see `sideName(of:in:)`.
        public var side: String
    }

    /// Group boundary edges into loops (by shared vertices) and name each
    /// loop's position. A loop usually means one hole or one missing side.
    public static func boundaryLoops(_ mesh: Mesh) -> [BoundaryLoop] {
        let map = edgeMap(mesh)
        var boundaryNeighbours: [Int: [Int]] = [:]
        for (key, occurrences) in map where occurrences.count == 1 {
            boundaryNeighbours[key.lo, default: []].append(key.hi)
            boundaryNeighbours[key.hi, default: []].append(key.lo)
        }
        guard !boundaryNeighbours.isEmpty else { return [] }

        var visited = Set<Int>()
        var loops: [BoundaryLoop] = []
        guard let bbox = mesh.boundingBox() else { return [] }

        for start in boundaryNeighbours.keys where !visited.contains(start) {
            var stack = [start]
            visited.insert(start)
            var members: [Int] = []
            while let v = stack.popLast() {
                members.append(v)
                for n in boundaryNeighbours[v] ?? [] where !visited.contains(n) {
                    visited.insert(n)
                    stack.append(n)
                }
            }
            var centroid = Vec3.zero
            for v in members { centroid = centroid + mesh.vertices[v] }
            centroid = centroid * (1.0 / Double(members.count))
            loops.append(BoundaryLoop(vertexIndices: members, centroid: centroid,
                                      side: sideName(of: centroid, in: bbox)))
        }
        return loops
    }

    /// Boundary loops as an ordered walk (a cycle of vertex indices), for
    /// capping. Works cleanly for the simple case this tool is meant for
    /// (one hole = one simple loop, each vertex touching exactly two
    /// boundary edges); a branching boundary is walked best-effort and
    /// stops once it cannot continue, which still caps most of the hole
    /// rather than crashing.
    static func orderedBoundaryLoops(_ mesh: Mesh) -> [[Int]] {
        let map = edgeMap(mesh)
        var neighbours: [Int: [Int]] = [:]
        for (key, occurrences) in map where occurrences.count == 1 {
            neighbours[key.lo, default: []].append(key.hi)
            neighbours[key.hi, default: []].append(key.lo)
        }
        var visitedVerts = Set<Int>()
        var loops: [[Int]] = []
        for start in neighbours.keys.sorted() where !visitedVerts.contains(start) {
            var loop = [start]
            var visitedEdges = Set<EdgeKey>()
            visitedVerts.insert(start)
            var current = start
            var previous = -1
            while true {
                let options = (neighbours[current] ?? []).filter { next in
                    next != previous && !visitedEdges.contains(EdgeKey(current, next))
                }
                guard let next = options.first else { break }
                visitedEdges.insert(EdgeKey(current, next))
                if next == start { break } // closed the loop
                loop.append(next)
                visitedVerts.insert(next)
                previous = current
                current = next
            }
            if loop.count >= 3 { loops.append(loop) }
        }
        return loops
    }

    /// Name a point's dominant side of a bounding box. Axis convention:
    /// Z = up/down (top/bottom), Y = front/back, X = left/right. This
    /// matches how `scan2print` and the app both orient a scan (Z up, after
    /// PhotogrammetrySession's own coordinate frame is kept as-is).
    public static func sideName(of point: Vec3, in bbox: (min: Vec3, max: Vec3)) -> String {
        let size = bbox.max - bbox.min
        func fraction(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
            hi > lo ? (v - lo) / (hi - lo) : 0.5
        }
        let fx = fraction(point.x, bbox.min.x, bbox.max.x)
        let fy = fraction(point.y, bbox.min.y, bbox.max.y)
        let fz = fraction(point.z, bbox.min.z, bbox.max.z)
        // Distance from the middle (0.5) on each axis, scaled by that axis's
        // real extent, so a flat object does not get mislabelled on its
        // thin axis.
        let candidates: [(name: String, extent: Double, offCentre: Double)] = [
            ("the bottom", size.z, fz < 0.5 ? (0.5 - fz) : -1),
            ("the top", size.z, fz >= 0.5 ? (fz - 0.5) : -1),
            ("the left side", size.x, fx < 0.5 ? (0.5 - fx) : -1),
            ("the right side", size.x, fx >= 0.5 ? (fx - 0.5) : -1),
            ("the front", size.y, fy < 0.5 ? (0.5 - fy) : -1),
            ("the back", size.y, fy >= 0.5 ? (fy - 0.5) : -1),
        ]
        let best = candidates
            .filter { $0.offCentre >= 0 }
            .max(by: { $0.offCentre * $0.extent < $1.offCentre * $1.extent })
        return best?.name ?? "an unclear side"
    }
}
