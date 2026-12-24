// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Where a picture was taken from: camera -> model, the camera looking along
/// its own -Z with +X to the right and +Y up (as PhotogrammetrySession says).
public struct CameraPose: Sendable {
    public var position: Vec3
    /// Columns: the camera's own x, y and z axes in the model's frame.
    public var axes: [Vec3]

    public init(position: Vec3, axes: [Vec3]) { self.position = position; self.axes = axes }

    /// The poses in the table the Mac tool writes next to a rebuild.
    public static func table(_ text: String) -> [String: CameraPose] {
        var poses: [String: CameraPose] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let cells = line.split(separator: ",")
            let n = cells.dropFirst().compactMap { Double($0) }
            guard cells.count == 13, n.count == 12 else { continue }
            func v(_ i: Int) -> Vec3 { Vec3(n[i], n[i + 1], n[i + 2]) }
            poses[String(cells[0])] = CameraPose(position: v(0), axes: [v(3), v(6), v(9)])
        }
        return poses
    }

    public init(position: Vec3, x: Double, y: Double, z: Double, w: Double) {
        let n = (x * x + y * y + z * z + w * w).squareRoot()
        let (x, y, z, w) = (x / n, y / n, z / n, w / n)
        self.position = position
        axes = [Vec3(1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w)),
                Vec3(2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w)),
                Vec3(2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y))]
    }
}

/// The lens, in pixels of the picture.
public struct Lens: Sendable, Equatable {
    public var focal: Double, centreX: Double, centreY: Double, width: Int, height: Int
    public init(focal: Double, centreX: Double, centreY: Double, width: Int, height: Int) {
        self.focal = focal; self.centreX = centreX; self.centreY = centreY
        self.width = width; self.height = height
    }
    /// From the 35 mm focal length that every phone writes in the picture.
    public init(focal35: Double, width: Int, height: Int) {
        self.init(focal: focal35 / 36 * Double(max(width, height)),
                  centreX: Double(width) / 2, centreY: Double(height) / 2, width: width, height: height)
    }
}

/// The object's outline in one picture, drawn from an earlier rebuild. It
/// hides the table and the room, so pictures taken before and after the
/// object was moved can be matched on the object alone.
public enum Silhouette {
    /// 255 = object, 0 = the rest, row by row from the top.
    public static func draw(_ mesh: Mesh, pose: CameraPose, lens: Lens, margin: Int) -> [UInt8] {
        let w = lens.width, h = lens.height
        var mask = [UInt8](repeating: 0, count: w * h)
        let points: [(x: Double, y: Double)?] = mesh.vertices.map { v in
            let d = v - pose.position
            let depth = -d.dot(pose.axes[2])
            guard depth > 1e-6 else { return nil }
            return (lens.centreX + lens.focal * d.dot(pose.axes[0]) / depth,
                    lens.centreY - lens.focal * d.dot(pose.axes[1]) / depth)
        }
        for t in mesh.triangles {
            guard let a = points[t.a], let b = points[t.b], let c = points[t.c] else { continue }
            // Kept within the picture before rounding: a point almost beside
            // the camera lands very far out.
            let top = Int(max(0, min(Double(h), min(a.y, b.y, c.y))).rounded(.down))
            let bottom = Int(max(-1, min(Double(h - 1), max(a.y, b.y, c.y))).rounded(.up))
            guard top <= bottom else { continue }
            for row in top...bottom {
                let y = Double(row)
                var from = Double.infinity, to = -Double.infinity
                for (p, q) in [(a, b), (b, c), (c, a)] where min(p.y, q.y) <= y && y <= max(p.y, q.y) {
                    let x = p.y == q.y ? p.x : p.x + (q.x - p.x) * (y - p.y) / (q.y - p.y)
                    from = min(from, x); to = max(to, x)
                    if p.y == q.y { from = min(from, q.x); to = max(to, q.x) }
                }
                guard from <= to else { continue }      // the row only touches it
                let first = max(0, Int(min(Double(w), max(from, -1)).rounded(.down))), last = min(w - 1, Int(max(-1, min(to, Double(w))).rounded(.up)))
                guard first <= last else { continue }
                for column in first...last { mask[row * w + column] = 255 }
            }
        }
        return margin > 0 ? grow(mask, width: w, height: h, by: margin) : mask
    }

    static func grow(_ mask: [UInt8], width w: Int, height h: Int, by margin: Int) -> [UInt8] {
        func pass(_ input: [UInt8], lines: Int, length: Int, lineStep: Int, step: Int) -> [UInt8] {
            var out = input
            for line in 0..<lines {
                var last = -margin - 1      // the latest object pixel seen, both ways
                for i in 0..<length {
                    let at = line * lineStep + i * step
                    if input[at] != 0 { last = i }
                    if i - last <= margin { out[at] = 255 }
                }
                last = length + margin + 1
                for i in stride(from: length - 1, through: 0, by: -1) {
                    let at = line * lineStep + i * step
                    if input[at] != 0 { last = i }
                    if last - i <= margin { out[at] = 255 }
                }
            }
            return out
        }
        return pass(pass(mask, lines: h, length: w, lineStep: w, step: 1),
                    lines: w, length: h, lineStep: 1, step: w)
    }
}

/// Turn, move and scale that best takes one set of points onto another
/// (Horn 1987, by quaternion).
public struct Similarity: Sendable {
    public var scale: Double
    public var rows: [Vec3]
    public var move: Vec3

    public init(scale: Double, rows: [Vec3], move: Vec3) {
        self.scale = scale; self.rows = rows; self.move = move
    }

    public func turn(_ v: Vec3) -> Vec3 { Vec3(rows[0].dot(v), rows[1].dot(v), rows[2].dot(v)) }
    public func apply(_ v: Vec3) -> Vec3 { turn(v) * scale + move }

    public static func fit(from: [Vec3], to: [Vec3]) -> Similarity? {
        guard from.count == to.count, from.count >= 3 else { return nil }
        let n = 1 / Double(from.count)
        let cf = from.reduce(.zero, +) * n, ct = to.reduce(.zero, +) * n
        var s = [[Double]](repeating: [0, 0, 0], count: 3)
        var spread = 0.0, target = 0.0
        for (p, q) in zip(from, to) {
            let a = p - cf, b = q - ct
            let u = [a.x, a.y, a.z], v = [b.x, b.y, b.z]
            for i in 0..<3 { for j in 0..<3 { s[i][j] += u[i] * v[j] } }
            spread += a.dot(a); target += b.dot(b)
        }
        guard spread > 0, target > 0 else { return nil }
        var m = [[s[0][0] + s[1][1] + s[2][2], s[1][2] - s[2][1], s[2][0] - s[0][2], s[0][1] - s[1][0]],
                 [0, s[0][0] - s[1][1] - s[2][2], s[0][1] + s[1][0], s[2][0] + s[0][2]],
                 [0, 0, -s[0][0] + s[1][1] - s[2][2], s[1][2] + s[2][1]],
                 [0, 0, 0, -s[0][0] - s[1][1] + s[2][2]]]
        for i in 0..<4 { for j in 0..<i { m[i][j] = m[j][i] } }
        let q = largestEigenvector(m)
        let turn = CameraPose(position: .zero, x: q[1], y: q[2], z: q[3], w: q[0]).axes
        let rows = [Vec3(turn[0].x, turn[1].x, turn[2].x), Vec3(turn[0].y, turn[1].y, turn[2].y),
                    Vec3(turn[0].z, turn[1].z, turn[2].z)]
        let scale = (target / spread).squareRoot()
        var out = Similarity(scale: scale, rows: rows, move: .zero)
        out.move = ct - out.apply(cf)
        return out
    }

    /// Jacobi rotations on a symmetric 4x4.
    private static func largestEigenvector(_ input: [[Double]]) -> [Double] {
        var a = input
        var v = (0..<4).map { i in (0..<4).map { $0 == i ? 1.0 : 0.0 } }
        for _ in 0..<50 {
            var off = 0.0
            for p in 0..<3 {
                for q in (p + 1)..<4 where a[p][q] != 0 {
                    off += abs(a[p][q])
                    let theta = 0.5 * atan2(2 * a[p][q], a[q][q] - a[p][p])
                    let c = cos(theta), s = sin(theta)
                    for k in 0..<4 { (a[k][p], a[k][q]) = (c * a[k][p] - s * a[k][q], s * a[k][p] + c * a[k][q]) }
                    for k in 0..<4 { (a[p][k], a[q][k]) = (c * a[p][k] - s * a[q][k], s * a[p][k] + c * a[q][k]) }
                    for k in 0..<4 { (v[k][p], v[k][q]) = (c * v[k][p] - s * v[k][q], s * v[k][p] + c * v[k][q]) }
                }
            }
            if off < 1e-15 * (1 + abs(a[0][0])) { break }
        }
        let best = (0..<4).max { a[$0][$0] < a[$1][$1] }!
        return (0..<4).map { v[$0][best] }
    }
}

/// The decisions of the two-step rebuild, apart from Apple's engine.
///
/// The engine places pictures by the background. When the object is moved
/// between circles, the background no longer fits it, and the later circle
/// is left out (measured: 0 of 28 pictures joined). So: rebuild everything;
/// the pictures left out are the moved object; rebuild them alone; hide the
/// background in both sets with those two models; rebuild all together.
public enum TwoSetRebuild {
    /// Fewer left-out pictures than this are odd ones, not a circle.
    public static let smallestSet = 12
    /// A joined rebuild must place this share of each set...
    public static let placedShare = 0.8
    /// ...and keep each set's cameras in the arrangement the set had alone,
    /// to this share of the camera distance (made pictures: about 0.002).
    public static let largestMisfit = 0.02

    public static func movedSet(all: [String], placed: Set<String>) -> [String]? {
        let left = all.filter { !placed.contains($0) }
        return left.count >= smallestSet && placed.count >= smallestSet ? left : nil
    }

    /// Were the pictures joined by the table and not by the object? The room
    /// has one up; an object that was laid down has another one in each
    /// position. On a plain box the engine followed the sheet under it: both
    /// sides became one, with half of the box missing.
    /// `ups`: up in the model for each picture of each position.
    public static func joinedByBackground(_ ups: [[Vec3]]) -> Bool {
        let limit = cos(Upright.samePositionDeg * .pi / 180)
        var means: [Vec3] = []
        for all in ups where !all.isEmpty {
            guard let (mean, others) = Upright.first(all) else { continue }
            // One position has one up, or a part of it is in the wrong place.
            if Double(others) > (1 - placedShare) * Double(all.count) { return true }
            means.append(mean)
        }
        for i in means.indices { for j in 0..<i where means[i].dot(means[j]) > limit { return true } }
        return false
    }

    /// Pictures of ONE position must agree on up. On an object that looks
    /// alike from several sides the engine put half of the circle of a plain
    /// box below the table: the shape looks fine and is not measured there.
    public static func misplaced(_ ups: [Vec3]) -> Bool {
        guard let (_, others) = Upright.first(ups) else { return false }
        return Double(others) > (1 - placedShare) * Double(ups.count)
    }

    /// What a person can do about pictures that do not fit together.
    public static let addMarks = "stick small pieces of paper tape with different pen marks on it, on every side, and scan again"

    /// The fit that takes the joined model onto a set's own rebuild, or nil
    /// when the set was not really joined.
    public static func check(joined: [String: CameraPose], alone: [String: CameraPose]) -> Similarity? {
        let names = alone.keys.filter { joined[$0] != nil }.sorted()
        guard Double(names.count) >= placedShare * Double(alone.count) else { return nil }
        let to = names.map { alone[$0]!.position }
        guard let fit = Similarity.fit(from: names.map { joined[$0]!.position }, to: to) else { return nil }
        let centre = to.reduce(.zero, +) * (1 / Double(to.count))
        let distance = to.map { $0.distance(to: centre) }.reduce(0, +) / Double(to.count)
        let misfit = zip(names, to).map { fit.apply(joined[$0]!.position).distance(to: $1) }.sorted()[to.count / 2]
        return misfit <= largestMisfit * distance ? fit : nil
    }

    /// The model used for the outline: without its lowest rim, where a bit
    /// of the table or paper can hang on.
    public static func outlineMesh(_ mesh: Mesh) -> Mesh {
        guard let box = mesh.boundingBox() else { return mesh }
        let floor = box.min.z + 0.025 * (box.max.z - box.min.z)
        var out = mesh
        out.triangles = mesh.triangles.filter {
            mesh.vertices[$0.a].z > floor && mesh.vertices[$0.b].z > floor && mesh.vertices[$0.c].z > floor
        }
        return out
    }
}

/// Which way is up. A model of pictures from two positions has no up of its
/// own, and the engine may tilt it; then the longest side is measured
/// aslant and the print gets the wrong size. Every phone picture holds the
/// direction of gravity, and the first circle shows the object upright.
public enum Upright {
    /// Pictures whose up differs by less than this are the same position.
    public static let samePositionDeg = 25.0

    /// Up as the camera sees it, from the gravity stored in the picture.
    /// Checked on 90 solved pictures of the first real scan: the 90
    /// directions agree with each other within 5.5 degrees.
    public static func up(gravity g: Vec3, pose: CameraPose) -> Vec3 {
        pose.axes[0] * g.y + pose.axes[1] * -g.x + pose.axes[2] * -g.z
    }

    /// `ups`: one direction per picture, in the order they were taken.
    /// Returns up in the first position and how many pictures show another.
    public static func first(_ ups: [Vec3]) -> (up: Vec3, others: Int)? {
        let unit = ups.filter { $0.length > 0.5 }.map { $0 * (1 / $0.length) }
        guard unit.count >= 3 else { return nil }
        let limit = cos(samePositionDeg * .pi / 180)
        // The first pictures decide; the one most of them agree with, so a
        // single bad one does not.
        let start = unit.prefix(9)
        var up = start.max { a, b in
            start.filter { $0.dot(a) > limit }.count < start.filter { $0.dot(b) > limit }.count
        }!
        for _ in 0..<3 {
            let mean = unit.filter { $0.dot(up) > limit }.reduce(.zero, +)
            up = mean * (1 / mean.length)
        }
        return (up, unit.filter { $0.dot(up) <= limit }.count)
    }

    /// Group pictures by the way the object lay: 0 for the first position,
    /// 1 for the next one, and so on. nil = the picture has no gravity.
    public static func positions(_ ups: [Vec3?]) -> [Int?] {
        let limit = cos(samePositionDeg * .pi / 180)
        var known: [Vec3] = []
        return ups.map { up in
            guard let up, up.length > 0.5 else { return nil }
            let unit = up * (1 / up.length)
            if let i = known.firstIndex(where: { $0.dot(unit) > limit }) { return i }
            known.append(unit)
            return known.count - 1
        }
    }

    /// The shortest turn that takes `up` to +Y.
    public static func turn(_ up: Vec3) -> (Vec3) -> Vec3 {
        let y = Vec3(0, 1, 0), c = up.dot(y)
        guard c > -0.999999 else { return { Vec3($0.x, -$0.y, -$0.z) } }
        let axis = up.cross(y)
        return { v in v + axis.cross(v) + axis.cross(axis.cross(v)) * (1 / (1 + c)) }
    }
}
