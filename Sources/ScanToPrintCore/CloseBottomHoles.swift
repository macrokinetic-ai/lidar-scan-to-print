// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// "Close bottom" and "Close holes" (BRIEF.md, Part 3): both OFF unless the
/// person explicitly asks, both cap with a flat fan from a new centre point
/// (never a smooth fill, never a guess at missing shape), and every face
/// this adds is tagged `addedByTool = true` so the report can list it and a
/// viewer can colour it amber. Closing is never silent.
public enum CloseBottomHoles {

    public struct ClosedPlace {
        public var side: String
        public var addedFaceCount: Int
        public var loopVertexCount: Int
    }

    /// Cap one boundary loop with a fan from its centroid. Adds 1 new vertex
    /// and `loop.count` new triangles, each marked `addedByTool`.
    private static func capLoop(_ loop: [Int], in mesh: inout Mesh) -> Int {
        var centroid = Vec3.zero
        for v in loop { centroid = centroid + mesh.vertices[v] }
        centroid = centroid * (1.0 / Double(loop.count))
        let centreIndex = mesh.vertices.count
        mesh.vertices.append(centroid)
        for i in 0..<loop.count {
            let a = loop[i]
            let b = loop[(i + 1) % loop.count]
            var t = IndexTriangle(centreIndex, a, b)
            t.addedByTool = true
            mesh.triangles.append(t)
        }
        return loop.count
    }

    /// Close only the boundary loop(s) nearest the bottom of the bounding
    /// box (side name "the bottom" from `MeshTopology.sideName`). Does
    /// nothing, and returns no closed places, if there is no such loop
    /// (e.g. the object is already closed, or its only hole is elsewhere).
    public static func closeBottom(_ mesh: Mesh) -> (Mesh, [ClosedPlace]) {
        var out = mesh
        guard let bbox = mesh.boundingBox() else { return (out, []) }
        let orderedLoops = MeshTopology.orderedBoundaryLoops(mesh)
        var closed: [ClosedPlace] = []
        for loop in orderedLoops {
            var centroid = Vec3.zero
            for v in loop { centroid = centroid + mesh.vertices[v] }
            centroid = centroid * (1.0 / Double(loop.count))
            let side = MeshTopology.sideName(of: centroid, in: bbox)
            guard side == "the bottom" else { continue }
            let added = capLoop(loop, in: &out)
            closed.append(ClosedPlace(side: side, addedFaceCount: added, loopVertexCount: loop.count))
        }
        return (out, closed)
    }

    /// Close every boundary loop, wherever it is. Use after `closeBottom`
    /// (or instead of it) when every remaining hole should be capped.
    public static func closeHoles(_ mesh: Mesh) -> (Mesh, [ClosedPlace]) {
        var out = mesh
        guard let bbox = mesh.boundingBox() else { return (out, []) }
        let orderedLoops = MeshTopology.orderedBoundaryLoops(mesh)
        var closed: [ClosedPlace] = []
        for loop in orderedLoops {
            var centroid = Vec3.zero
            for v in loop { centroid = centroid + mesh.vertices[v] }
            centroid = centroid * (1.0 / Double(loop.count))
            let side = MeshTopology.sideName(of: centroid, in: bbox)
            let added = capLoop(loop, in: &out)
            closed.append(ClosedPlace(side: side, addedFaceCount: added, loopVertexCount: loop.count))
        }
        return (out, closed)
    }
}
