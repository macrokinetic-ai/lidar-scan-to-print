// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// Joining circles by shape, on an object whose true shape is known. A lot
/// of arithmetic: about a minute, and only quick enough in a release build.
public enum ShapeJoinScenarios {
    public static func all() -> [CaptureScenarios.Result] {
        var results: [CaptureScenarios.Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name: name, passed: passed)) }

        let turn = Similarity(scale: 2, rows: [Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)], move: Vec3(3, 4, 5))
        let p = Vec3(1, 2, 3)
        check("shape: there and back", turn.inverse.apply(turn.apply(p)).distance(to: p) < 1e-12)
        check("shape: one after the other", turn.after(turn).apply(p).distance(to: turn.apply(turn.apply(p))) < 1e-12)

        // Standing, then on two sides, each in its own size and place. The
        // space between the legs is filled where no camera could look.
        let filled = under.union(animal)
        let same = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)]
        let side = [Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(0, -1, 0)], other = [Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0)]
        let standing = part(filled, same, scale: 0.001), left = part(animal, side, scale: 0.0013), right = part(animal, other, scale: 0.0008)
        let truth = RebuildScenarios.cells(animal, size: cell)
        let joined = try? ShapeJoin.join([standing, left, right])
        if let joined {
            let back = Similarity(scale: 1000, rows: same, move: .zero)
            // Every face of the true shape is half of a square along the axes.
            let squares = truth.triangles.map { t -> (Vec3, Vec3) in
                let v = [t.a, t.b, t.c].map { truth.vertices[$0] }
                return (Vec3(v.map(\.x).min()!, v.map(\.y).min()!, v.map(\.z).min()!), Vec3(v.map(\.x).max()!, v.map(\.y).max()!, v.map(\.z).max()!))
            }
            let some = stride(from: 0, to: joined.mesh.vertices.count, by: 20).map { back.apply(joined.mesh.vertices[$0]) }
            let far = some.map { p in
                squares.map { lo, hi in
                    p.distance(to: Vec3(min(max(p.x, lo.x), hi.x), min(max(p.y, lo.y), hi.y), min(max(p.z, lo.z), hi.z)))
                }.min()!
            }.sorted()
            check("shape: three circles give the true shape", far[far.count / 2] < 0.5 && far[far.count * 95 / 100] < 1.5)
            let edges = MeshTopology.edgeCounts(joined.mesh)
            check("shape: the result is closed", edges.boundary == 0 && edges.nonManifold == 0)
            check("shape: the circles agree", joined.apart.middle < 0.005 && joined.unseen < ShapeJoin.largestUnseen)
        } else { check("shape: three circles give the true shape", false) }

        check("shape: never turned over is refused", (try? ShapeJoin.join([standing, part(filled, same, scale: 0.0011)])) == nil)
        let table = part(Set((0..<10).flatMap { x in (0..<10).map { [x, 0, $0] } }), same, scale: 0.001)
        check("shape: a table in place of the object is refused", (try? ShapeJoin.join([standing, table, right])) == nil)
        var below = left
        for i in below.poses.indices where i % 3 == 0 { below.poses[i].position.y *= -1 }
        check("shape: cameras below the table are refused", (try? ShapeJoin.join([standing, below, right])) == nil)
        return results
    }

    static let cell = 8.0
    static func block(_ x: ClosedRange<Int>, _ y: ClosedRange<Int>, _ z: ClosedRange<Int>) -> Set<[Int]> {
        Set(x.flatMap { x in y.flatMap { y in z.map { [x, y, $0] } } })
    }
    /// Four legs, a body, a head to one side and a tail: no side like another.
    static let animal = block(0...7, 2...4, 0...3).union(block(0...1, 0...1, 0...0)).union(block(0...0, 0...1, 3...3))
        .union(block(6...7, 0...1, 0...0)).union(block(6...6, 0...1, 3...3)).union(block(7...9, 4...7, 1...3)).union(block(0...0, 5...6, 1...1))
    static let under = block(2...5, 0...1, 1...2)

    static func part(_ filled: Set<[Int]>, _ rows: [Vec3], scale: Double) -> ShapeJoin.Part {
        let place = Similarity(scale: scale, rows: rows, move: .zero)
        var mesh = RebuildScenarios.cells(filled, size: cell)
        mesh.vertices = mesh.vertices.map(place.apply)
        let box = mesh.boundingBox()!, middle = (box.min + box.max) * 0.5
        let poses = [20.0, 45, 70].flatMap { up in (0..<12).map { i -> CameraPose in
            let a = Double(i) * .pi / 6, e = up * .pi / 180
            return CameraPose(position: middle + Vec3(cos(e) * cos(a), sin(e), cos(e) * sin(a)) * (250 * scale), axes: [])
        } }
        return ShapeJoin.Part(mesh: mesh, poses: poses)
    }
}
