// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// The longest side is measured along the model's axes. A real object stands
/// on the table at any angle, and measured aslant a 90 x 55 mm box is 105 mm
/// long: the print would come out 14% too small. So the model is first turned
/// about the vertical until its outline from above fits the smallest
/// rectangle, as a person would hold a ruler along it.
public extension Mesh {
    /// Z-up. Turns by 45 degrees at most, so front stays front.
    mutating func squareUp() {
        guard let turn = squareUpAngle(), abs(turn) > 1e-9 else { return }
        let c = cos(turn), s = sin(turn)
        for i in vertices.indices {
            let v = vertices[i]
            vertices[i] = Vec3(c * v.x - s * v.y, s * v.x + c * v.y, v.z)
        }
    }

    /// Of the largest part only: a loose crumb does not count.
    internal func squareUpAngle() -> Double? {
        let (merged, _) = MeshCleanup.mergeDuplicateVertices(self, distance: MeshChecker.Options().mergeDistance)
        let part = MeshCleanup.applyPartRule(merged, rule: MeshChecker.Options().partRule).0
        var used = Set<Int>()
        for t in part.triangles { used.insert(t.a); used.insert(t.b); used.insert(t.c) }
        let outline = Self.hull(used.map { part.vertices[$0] })
        guard outline.count >= 3 else { return nil }
        // The smallest rectangle has one side along the outline.
        func area(_ angle: Double) -> Double {
            let c = cos(angle), s = sin(angle)
            var x = (Double.infinity, -Double.infinity), y = x
            for p in outline {
                let a = c * p.x - s * p.y, b = s * p.x + c * p.y
                x = (min(x.0, a), max(x.1, a)); y = (min(y.0, b), max(y.1, b))
            }
            return (x.1 - x.0) * (y.1 - y.0)
        }
        var best = (angle: 0.0, area: area(0))
        for (i, p) in outline.enumerated() {
            let q = outline[(i + 1) % outline.count]
            var angle = -atan2(q.y - p.y, q.x - p.x)
            angle -= (angle / (.pi / 2)).rounded() * (.pi / 2)
            let size = area(angle)
            // Clearly smaller, so a round thing is not turned for nothing.
            if size < best.area * 0.999 { best = (angle, size) }
        }
        return best.angle
    }

    /// The outline from above, counter-clockwise (Andrew's monotone chain).
    private static func hull(_ points: [Vec3]) -> [Vec3] {
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ list: [Vec3]) -> [Vec3] {
            var out: [Vec3] = []
            for p in list {
                while out.count >= 2 {
                    let a = out[out.count - 2], b = out[out.count - 1]
                    let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
                    if cross > 0 { break }
                    out.removeLast()
                }
                out.append(p)
            }
            return Array(out.dropLast())
        }
        return half(sorted) + half(sorted.reversed())
    }
}
