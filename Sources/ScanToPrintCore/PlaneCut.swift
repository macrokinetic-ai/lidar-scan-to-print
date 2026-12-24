// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// A level cut that removes everything under one height, for an object that
/// was scanned on a stand and came out as one piece with it. Only ever done
/// when the person asks and gives the height. The new flat faces are made by
/// the app, not measured, and are marked `addedByTool`.
public enum PlaneCut {

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case nothingLeft, nothingCut, unclearSection

        public var description: String {
            switch self {
            case .nothingLeft: return "the cut is above the whole model"
            case .nothingCut: return "the cut is below the whole model, so there is nothing to remove"
            case .unclearSection: return "the cut goes through a hollow or tangled place; choose another height"
            }
        }
    }

    public struct Result {
        public var mesh: Mesh
        /// Width and depth of each new flat face, in the mesh's own units.
        public var faces: [(x: Double, y: Double)]
        public var addedFaceCount: Int
        public var removedHeight: Double
    }

    /// Keep what is above `height` (measured from the lowest point), then
    /// only the largest piece of it, and close the cut flat.
    public static func removeBelow(_ height: Double, in input: Mesh) throws -> Result {
        var mesh = MeshTopology.makeWindingConsistent(input)
        if mesh.signedVolume() < 0 { mesh.flipAllFaces() }
        guard let box = mesh.boundingBox() else { throw Problem.nothingLeft }
        guard height > 0 else { throw Problem.nothingCut }
        let total = box.max.z - box.min.z
        guard height < total else { throw Problem.nothingLeft }

        // Move the plane a hair when it touches a corner, so every edge
        // either crosses it or does not.
        var z = box.min.z + height
        var tries = 0
        while tries < 100, mesh.vertices.contains(where: { abs($0.z - z) < total * 1e-9 }) {
            z += total * 1e-7
            tries += 1
        }

        var out = Mesh(vertices: mesh.vertices)
        var crossing: [Int: [Int: Int]] = [:]
        func cross(_ a: Int, _ b: Int) -> Int {
            let lo = min(a, b), hi = max(a, b)
            if let found = crossing[lo]?[hi] { return found }
            let p = mesh.vertices[lo], q = mesh.vertices[hi]
            var v = p + (q - p) * ((z - p.z) / (q.z - p.z))
            v.z = z
            out.vertices.append(v)
            crossing[lo, default: [:]][hi] = out.vertices.count - 1
            return out.vertices.count - 1
        }
        for t in mesh.triangles {
            let corners = [t.a, t.b, t.c]
            let above = corners.map { mesh.vertices[$0].z > z }
            if above.allSatisfy({ $0 }) { out.triangles.append(t); continue }
            guard above.contains(true) else { continue }
            var polygon: [Int] = []
            for i in 0..<3 {
                let j = (i + 1) % 3
                if above[i] { polygon.append(corners[i]) }
                if above[i] != above[j] { polygon.append(cross(corners[i], corners[j])) }
            }
            for i in 1..<(polygon.count - 1) {
                var piece = IndexTriangle(polygon[0], polygon[i], polygon[i + 1])
                piece.addedByTool = t.addedByTool
                out.triangles.append(piece)
            }
        }

        // Only the object itself: drop anything the cut left loose.
        if let largest = MeshCleanup.connectedParts(out).max(by: { $0.count < $1.count }) {
            out.triangles = largest.map { out.triangles[$0] }
        }

        // Close the open edges in the plane, walked against the direction of
        // the kept faces so the new faces look outward (down). A hole higher
        // up stays open: the normal check finds and names it.
        let inPlane = Set(crossing.values.flatMap(\.values))
        var directed = Set<[Int]>()
        for t in out.triangles { directed.formUnion([[t.a, t.b], [t.b, t.c], [t.c, t.a]]) }
        var next: [Int: Int] = [:]
        for e in directed where inPlane.contains(e[0]) && inPlane.contains(e[1])
            && !directed.contains([e[1], e[0]]) {
            guard next[e[1]] == nil else { throw Problem.unclearSection }
            next[e[1]] = e[0]
        }
        guard !next.isEmpty else { throw Problem.nothingCut }

        var faces: [(x: Double, y: Double)] = []
        var added = 0
        while let start = next.keys.min() {
            var loop = [start]
            var here = next.removeValue(forKey: start)!
            while here != start {
                loop.append(here)
                guard let following = next.removeValue(forKey: here) else { throw Problem.unclearSection }
                here = following
            }
            let points = loop.map { out.vertices[$0] }
            for piece in try fill(points) {
                var t = IndexTriangle(loop[piece.0], loop[piece.1], loop[piece.2])
                t.addedByTool = true
                out.triangles.append(t)
                added += 1
            }
            let xs = points.map(\.x), ys = points.map(\.y)
            faces.append((xs.max()! - xs.min()!, ys.max()! - ys.min()!))
        }
        let (clean, _) = MeshCleanup.removeLooseVertices(out)
        return Result(mesh: clean, faces: faces, addedFaceCount: added, removedHeight: z - box.min.z)
    }

    /// Ear clipping of a simple loop that runs clockwise seen from above. A
    /// loop the other way round is the inside of a hollow: not handled.
    static func fill(_ points: [Vec3]) throws -> [(Int, Int, Int)] {
        func turn(_ a: Int, _ b: Int, _ c: Int) -> Double {
            let p = points[a], q = points[b], r = points[c]
            return -((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x))
        }
        var area = 0.0
        for i in points.indices {
            let p = points[i], q = points[(i + 1) % points.count]
            area -= p.x * q.y - q.x * p.y
        }
        guard points.count >= 3, area > 0 else { throw Problem.unclearSection }
        var left = Array(points.indices)
        var out: [(Int, Int, Int)] = []
        while left.count > 3 {
            let n = left.count
            // Prefer a real ear; a straight run of points has none, so then
            // take the flattest corner that covers no other point.
            var best: (at: Int, area: Double)?
            for i in 0..<n {
                let a = left[(i + n - 1) % n], b = left[i], c = left[(i + 1) % n]
                let size = turn(a, b, c)
                guard size >= 0, size > (best?.area ?? -1) else { continue }
                let covers = left.contains { p in
                    p != a && p != b && p != c && turn(a, b, p) >= 0 && turn(b, c, p) >= 0 && turn(c, a, p) >= 0
                }
                if !covers || size == 0 { best = (i, size) }
            }
            guard let best else { throw Problem.unclearSection }
            let i = best.at
            out.append((left[(i + n - 1) % n], left[i], left[(i + 1) % n]))
            left.remove(at: i)
        }
        out.append((left[0], left[1], left[2]))
        return out
    }

    /// What a cut would go through at several heights, to help choose one:
    /// legs above a stand show up as several small separate faces.
    public static func preview(_ mesh: Mesh, steps: Int = 40) -> [(height: Double, faces: [(x: Double, y: Double)])] {
        guard let box = mesh.boundingBox() else { return [] }
        let total = box.max.z - box.min.z
        return (1..<steps).compactMap { step in
            let height = total * Double(step) / Double(steps)
            guard let result = try? removeBelow(height, in: mesh) else { return nil }
            return (height, result.faces)
        }
    }
}
