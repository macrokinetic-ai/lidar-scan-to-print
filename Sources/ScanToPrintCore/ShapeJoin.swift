// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Dispatch
import Foundation

/// Joins the circles by the SHAPE of the object, for when Apple's engine
/// cannot join them by its pattern (shiny or one-colour things).
///
/// Each position was rebuilt alone, so each model is right where that circle
/// saw it and made up where it did not: under the object, mostly. The models
/// are fitted onto each other, every point is weighed by how well it was
/// photographed, and the surface between them becomes one closed model.
public enum ShapeJoin {
    public struct Part {
        public var mesh: Mesh           // y up, as it lay
        public var poses: [CameraPose]
        public init(mesh: Mesh, poses: [CameraPose]) { self.mesh = mesh; self.poses = poses }
    }

    public struct Output {
        public var mesh: Mesh           // in the first part's frame and size
        public var fits: [Similarity]   // each part -> the first one
        /// Where two or more circles saw the surface well: how far they lie
        /// apart, as a share of the longest side (middle and 90% value).
        public var apart: (middle: Double, most: Double)
        /// Share of the surface that no circle saw well.
        public var unseen: Double
    }

    public enum Failure: Error, CustomStringConvertible {
        case noFit(Int), notTurned(Int), underTable(Int), apart(Double), unseen(Double), noOverlap, empty
        public var description: String {
            switch self {
            case .noFit(let i): return "position \(i + 1) does not fit onto the others by its shape"
            case .notTurned(let i): return "position \(i + 1) looks the same way up as another one, so the table was rebuilt and not the object"
            case .underTable(let i): return "position \(i + 1) has pictures from below the table, so they were put in the wrong place"
            case .apart(let share): return String(format: "the circles disagree about the shape by %.1f%% of its size", share * 100)
            case .unseen(let share): return String(format: "%.0f%% of the surface was not seen well by any circle", share * 100)
            case .noOverlap: return "no part of the object was seen well from two positions, so the fit cannot be checked"
            case .empty: return "a position has no surface"
            }
        }
    }

    // All lengths below are for an object whose longest side is 80.
    static let size = 80.0
    static let cell = 0.6
    /// Above these the result is refused, not repaired.
    public static let largestApart = 0.0125
    public static let largestUnseen = 0.03

    struct Cloud { var p: [Vec3], n: [Vec3], w: [Double] }

    public static func join(_ input: [Part]) throws -> Output {
        guard let box = input.first?.mesh.boundingBox(), input.count > 1 else { throw Failure.empty }
        let d = box.max - box.min, unit = size / max(d.x, d.y, d.z)
        guard unit.isFinite else { throw Failure.empty }
        let first = diameter(input[0].mesh.vertices)
        var fits: [Similarity] = [], meshes: [Mesh] = [], clouds: [Cloud] = [], views: [[View]] = [], starts: [Similarity] = []
        for (i, part) in input.enumerated() {
            let own = diameter(part.mesh.vertices)
            guard own > 0, !part.mesh.isEmpty else { throw Failure.empty }
            let s = i == 0 ? unit : unit * first / own
            let start = Similarity(scale: s, rows: [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)], move: .zero)
            var mesh = part.mesh
            mesh.vertices = mesh.vertices.map(start.apply)
            var cloud = sample(mesh, count: 60_000)
            let cameras = part.poses.map { start.apply($0.position) }
            let floor = mesh.boundingBox()!.min.y
            guard cameras.filter({ $0.y < floor }).count * 10 <= cameras.count else { throw Failure.underTable(i) }
            views.append(View.all(mesh, cameras: cameras))
            cloud.w = weights(cloud, floor: floor + 1.5, views: views[i])
            starts.append(start); fits.append(start); meshes.append(mesh); clouds.append(cloud)
        }
        func moved(_ i: Int, _ s: Similarity) {
            clouds[i].p = clouds[i].p.map(s.apply); clouds[i].n = clouds[i].n.map(s.turn)
            meshes[i].vertices = meshes[i].vertices.map(s.apply); fits[i] = s.after(fits[i])
        }
        for i in 1..<input.count {
            guard let fit = firstFit(clouds[i], onto: clouds[0]) else { throw Failure.noFit(i) }
            moved(i, fit)
        }
        // Again, each one onto all the others and only by what was seen well.
        for i in Array(1..<input.count) + Array(0..<input.count) + Array(1..<input.count) {
            var others = Cloud(p: [], n: [], w: [])
            for j in clouds.indices where j != i {
                for k in clouds[j].p.indices where clouds[j].w[k] > seenWell { others.p.append(clouds[j].p[k]); others.n.append(clouds[j].n[k]) }
            }
            let own = clouds[i].w.indices.filter { clouds[i].w[$0] > seenWell }
            guard others.p.count > 500, own.count > 500 else { throw Failure.noFit(i) }
            let some = stride(from: 0, to: own.count, by: max(1, own.count / 8000)).map { own[$0] }
            let (fit, _) = closer(some.map { clouds[i].p[$0] }, some.map { clouds[i].n[$0] }, onto: Tree(others.p), others.n,
                                  from: .same, steps: 40, reach: 3, to: 1, scaling: true)
            moved(i, fit)
        }
        // Laid on a side, up points another way. A sheet or table that was
        // rebuilt in place of the object lies the same way every time.
        let ups = fits.map { $0.turn(Vec3(0, 1, 0)) }
        for i in ups.indices { for j in 0..<i where ups[i].dot(ups[j]) > cos(45 * .pi / 180) { throw Failure.notTurned(i) } }
        let back = fits[0].inverse
        let field = Field(meshes: meshes, clouds: clouds, views: views, own: fits.indices.map { starts[$0].after(fits[$0].inverse) })
        guard field.unseen <= largestUnseen else { throw Failure.unseen(field.unseen) }
        guard field.middle.isFinite else { throw Failure.noOverlap }
        guard field.middle / size <= largestApart else { throw Failure.apart(field.middle / size) }
        guard field.most / size <= 4 * largestApart else { throw Failure.apart(field.most / size) }
        var mesh = field.surface()
        mesh.vertices = mesh.vertices.map(back.apply)
        return Output(mesh: mesh, fits: fits.map { back.after($0) }, apart: (field.middle / size, field.most / size), unseen: field.unseen)
    }

    // MARK: points

    static let seenWell = 0.3

    static func diameter(_ points: [Vec3]) -> Double {
        // Far enough apart in one of many directions is as good as exact here.
        var best = 0.0
        for d in directions(200) {
            var lo = Double.infinity, hi = -Double.infinity
            for p in points { let v = p.dot(d); lo = min(lo, v); hi = max(hi, v) }
            best = max(best, hi - lo)
        }
        return best
    }

    static func directions(_ count: Int) -> [Vec3] {
        (0..<count).map { i in
            let y = 1 - (Double(i) + 0.5) / Double(count), r = (1 - y * y).squareRoot(), a = Double(i) * 2.399963
            return Vec3(r * cos(a), y, r * sin(a))
        }
    }

    /// The same numbers every time, so a rebuild can be repeated.
    struct Dice {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / 9_007_199_254_740_992
        }
    }

    static func sample(_ mesh: Mesh, count: Int) -> Cloud {
        var sums: [Double] = [], total = 0.0
        for t in mesh.triangles { total += mesh.faceNormal(t).length; sums.append(total) }
        var out = Cloud(p: [], n: [], w: []), dice = Dice(state: 7), at = 0
        guard total > 0 else { return out }
        for i in 0..<count {
            let goal = (Double(i) + dice.next()) / Double(count) * total
            while at < sums.count - 1 && sums[at] < goal { at += 1 }
            let t = mesh.triangles[at], n = mesh.faceNormal(t)
            guard n.length > 0 else { continue }
            let r = dice.next().squareRoot(), s = dice.next()
            out.p.append(mesh.vertices[t.a] * (1 - r) + mesh.vertices[t.b] * (r * (1 - s)) + mesh.vertices[t.c] * (r * s))
            out.n.append(n * (1 / n.length))
        }
        return out
    }

    /// What one camera saw: a small depth picture that just holds the object.
    struct View {
        let from: Vec3, x: Vec3, y: Vec3, z: Vec3, zoom: Double
        var near = [Double](repeating: .infinity, count: side * side)
        static let side = 180

        static func all(_ mesh: Mesh, cameras: [Vec3]) -> [View] {
            guard let box = mesh.boundingBox() else { return [] }
            let middle = (box.min + box.max) * 0.5, dense = sample(mesh, count: 150_000).p, lock = NSLock()
            var out = [View?](repeating: nil, count: cameras.count)
            DispatchQueue.concurrentPerform(iterations: cameras.count) { c in
                let from = cameras[c], far = middle.distance(to: from)
                guard far > 1 else { return }
                let z = (middle - from) * (1 / far), x0 = z.cross(abs(z.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)), x = x0 * (1 / x0.length)
                var view = View(from: from, x: x, y: z.cross(x), z: z, zoom: Double(side) / 2 * far / (0.6 * box.max.distance(to: box.min)))
                for p in dense { if let (at, depth) = view.pixel(p) { view.near[at] = min(view.near[at], depth) } }
                lock.lock(); out[c] = view; lock.unlock()
            }
            return out.compactMap { $0 }
        }

        func pixel(_ p: Vec3) -> (at: Int, depth: Double)? {
            let d = p - from, depth = d.dot(z), half = Double(View.side) / 2
            guard depth > 1 else { return nil }
            let u = Int(half + zoom * d.dot(x) / depth), v = Int(half + zoom * d.dot(y) / depth)
            return u >= 0 && v >= 0 && u < View.side && v < View.side ? (v * View.side + u, depth) : nil
        }

        /// The camera looked through this place at something behind it.
        func isEmpty(at p: Vec3) -> Bool { pixel(p).map { $0.depth < near[$0.at] - 2.5 } ?? false }
    }

    /// 0...1: how often and how squarely each point was photographed. Hidden
    /// points, and the rim that touches the table, get 0.
    static func weights(_ cloud: Cloud, floor: Double, views: [View]) -> [Double] {
        cloud.p.indices.map { i in
            guard cloud.p[i].y >= floor else { return 0 }
            var sum = 0.0
            for view in views {
                guard let (at, depth) = view.pixel(cloud.p[i]), depth < view.near[at] + 2.5 else { continue }
                let to = view.from - cloud.p[i], square = to.dot(cloud.n[i]) / to.length
                if square > 0.25 { sum += square * square }
            }
            return pow(min(1, sum / 6), 1.5)
        }
    }

    // MARK: fitting

    /// Tries the object every way round.
    static func firstFit(_ cloud: Cloud, onto target: Cloud) -> Similarity? {
        func few(_ c: Cloud, _ count: Int) -> Cloud {
            let good = c.p.indices.filter { c.w[$0] > 0.02 }
            let at = stride(from: 0, to: good.count, by: max(1, good.count / count)).map { good[$0] }
            return Cloud(p: at.map { c.p[$0] }, n: at.map { c.n[$0] }, w: [])
        }
        let coarse = few(target, 4000), own = few(cloud, 600), fine = few(target, 20_000), more = few(cloud, 4000)
        guard coarse.p.count > 500, own.p.count > 200 else { return nil }
        let tree = Tree(coarse.p), fineTree = Tree(fine.p)
        let c0 = own.p.reduce(.zero, +) * (1 / Double(own.p.count)), c1 = coarse.p.reduce(.zero, +) * (1 / Double(coarse.p.count))
        var dice = Dice(state: 11), starts: [Similarity] = []
        for _ in 0..<700 {
            let a = dice.next(), b = dice.next() * 2 * .pi, c = dice.next() * 2 * .pi
            let turn = CameraPose(position: .zero, x: (1 - a).squareRoot() * sin(b), y: (1 - a).squareRoot() * cos(b),
                                  z: a.squareRoot() * sin(c), w: a.squareRoot() * cos(c)).axes
            var s = Similarity(scale: 1, rows: turn, move: .zero)
            s.move = c1 - s.apply(c0)
            starts.append(s)
        }
        var found = [(fit: Similarity, share: Double)](repeating: (.same, 0), count: starts.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: starts.count) { i in
            let r = closer(own.p, own.n, onto: tree, coarse.n, from: starts[i], steps: 25, reach: 14, to: 3, scaling: false)
            lock.lock(); found[i] = r; lock.unlock()
        }
        let best = found.sorted { $0.share > $1.share }.prefix(16)
            .map { closer(more.p, more.n, onto: fineTree, fine.n, from: $0.fit, steps: 40, reach: 3, to: 1.2, scaling: true) }
            .max { $0.share < $1.share }
        guard let best, best.share > 0.2, abs(best.fit.scale - 1) < 0.2 else { return nil }
        return best.fit
    }

    /// Point-to-plane fitting. `share`: points that end within 1 of the target.
    static func closer(_ p: [Vec3], _ n: [Vec3], onto tree: Tree, _ normals: [Vec3], from start: Similarity,
                       steps: Int, reach: Double, to last: Double, scaling: Bool) -> (fit: Similarity, share: Double) {
        var fit = start
        let size = scaling ? 7 : 6
        for step in 0..<steps {
            let cut = reach + (last - reach) * min(1, Double(step) / (Double(steps) * 0.7))
            var pairs: [(q: Vec3, to: Vec3, n: Vec3)] = []
            for i in p.indices {
                let q = fit.apply(p[i])
                guard let (j, _) = tree.nearest(q, within: cut), normals[j].dot(fit.turn(n[i])) > 0.5 else { continue }
                pairs.append((q, tree.points[j], normals[j]))
            }
            guard pairs.count > 50 else { return (fit, 0) }
            let m = pairs.map(\.q).reduce(.zero, +) * (1 / Double(pairs.count))
            var a = [[Double]](repeating: [Double](repeating: 0, count: size + 1), count: size)
            for (q, to, n) in pairs {
                let r = (q - m).cross(n), e = (to - q).dot(n)
                let row = [r.x, r.y, r.z, n.x, n.y, n.z] + (scaling ? [(q - m).dot(n)] : [])
                for i in 0..<size { for j in 0..<size { a[i][j] += row[i] * row[j] }; a[i][size] += row[i] * e }
            }
            for i in 0..<size { a[i][i] += 1e-6 * (1 + a[i][i]) }
            let x = solve(a), w = Vec3(x[0], x[1], x[2]), half = w.length / 2
            let s = half > 1e-12 ? sin(half) / (2 * half) : 0.5
            let axes = CameraPose(position: .zero, x: w.x * s, y: w.y * s, z: w.z * s, w: cos(half)).axes
            var more = Similarity(scale: scaling ? 1 + max(-0.05, min(0.05, x[6])) : 1,
                                  rows: [Vec3(axes[0].x, axes[1].x, axes[2].x), Vec3(axes[0].y, axes[1].y, axes[2].y),
                                         Vec3(axes[0].z, axes[1].z, axes[2].z)], move: .zero)
            more.move = m + Vec3(x[3], x[4], x[5]) - more.apply(m)
            fit = more.after(fit)
        }
        let near = p.indices.filter { i in
            tree.nearest(fit.apply(p[i]), within: 1).map { normals[$0.index].dot(fit.turn(n[i])) > 0.5 } ?? false
        }.count
        return (fit, Double(near) / Double(max(1, p.count)))
    }

    private static func solve(_ input: [[Double]]) -> [Double] {
        var a = input
        let n = a.count
        for c in 0..<n {
            let best = (c..<n).max { abs(a[$0][c]) < abs(a[$1][c]) }!
            a.swapAt(c, best)
            guard abs(a[c][c]) > 1e-12 else { return [Double](repeating: 0, count: n) }
            for r in 0..<n where r != c {
                let f = a[r][c] / a[c][c]
                if f != 0 { for k in c...n { a[r][k] -= f * a[c][k] } }
            }
        }
        return (0..<n).map { a[$0][n] / a[$0][$0] }
    }

    // MARK: the surface

    /// Distance to the surface on a grid, negative inside.
    struct Field {
        var n: (x: Int, y: Int, z: Int), low: Vec3, value: [Double]
        var middle = 0.0, most = 0.0, unseen = 0.0

        func at(_ x: Int, _ y: Int, _ z: Int) -> Int { (x * n.y + y) * n.z + z }

        init(meshes: [Mesh], clouds: [Cloud], views: [[View]], own: [Similarity]) {
            var lo = Vec3(.infinity, .infinity, .infinity), hi = lo * -1
            for v in meshes.flatMap(\.vertices) {
                lo = Vec3(min(lo.x, v.x), min(lo.y, v.y), min(lo.z, v.z)); hi = Vec3(max(hi.x, v.x), max(hi.y, v.y), max(hi.z, v.z))
            }
            // Off the round numbers, so no vertex lies exactly on a grid line.
            low = lo - Vec3(3.0137, 3.0071, 3.0193)
            func count(_ d: Double) -> Int { Int((d + 6.1) / cell) + 2 }
            n = (count(hi.x - lo.x), count(hi.y - lo.y), count(hi.z - lo.z))
            value = [Double](repeating: 3, count: n.x * n.y * n.z)
            let trees = clouds.map { Tree($0.p) }
            let inside = meshes.map { Field.inside($0, n: n, low: low) }
            let size = n, origin = low
            var rows = [[(Double, Double, [(Double, Double)])]](repeating: [], count: n.x)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: size.x) { x in
                var row: [(Double, Double, [(Double, Double)])] = []
                row.reserveCapacity(size.y * size.z)
                for y in 0..<size.y { for z in 0..<size.z {
                    let q = origin + Vec3(Double(x), Double(y), Double(z)) * cell
                    var said: [(d: Double, w: Double)] = []
                    for i in clouds.indices {
                        let isIn = inside[i][(x * size.y + y) * size.z + z]
                        // Three cameras looked through it: that is sure, too.
                        var through = 0
                        if !isIn { let p = own[i].apply(q); for view in views[i] where through < 3 && view.isEmpty(at: p) { through += 1 } }
                        let sure = through == 3 ? 0.6 : 0
                        guard let (j, far) = trees[i].nearest(q, within: 6) else { said.append((isIn ? -6 : 6, max(0.05, sure))); continue }
                        // Along the normal is finer than from point to point.
                        let flat = abs((q - clouds[i].p[j]).dot(clouds[i].n[j]))
                        said.append(((isIn ? -1 : 1) * (far < 1.2 ? flat : far), max(far > 2.5 ? sure : 0, clouds[i].w[j] + 0.001)))
                    }
                    func mean(_ w: [Double]) -> Double { zip(said, w).map { $0.d * $1 }.reduce(0, +) / w.reduce(0, +) }
                    var m = mean(said.map(\.w))
                    for _ in 0..<3 { m = mean(said.map { $0.w / (1 + ($0.d - m) * ($0.d - m)) }) }
                    row.append((m, said.map(\.w).max()!, abs(m) < cell / 2 ? said : []))
                } }
                lock.lock(); rows[x] = row; lock.unlock()
            }
            var differ: [Double] = [], surface = 0, blind = 0
            for x in 0..<n.x { for (k, cellValue) in rows[x].enumerated() {
                value[x * n.y * n.z + k] = max(-3, min(3, cellValue.0))
                guard !cellValue.2.isEmpty else { continue }
                surface += 1
                if cellValue.1 < 0.07 { blind += 1 }
                let good = cellValue.2.filter { $0.1 > seenWell }.map(\.0)
                if good.count > 1 { differ.append(good.max()! - good.min()!) }
            } }
            differ.sort()
            if !differ.isEmpty { middle = differ[differ.count / 2]; most = differ[differ.count * 9 / 10] } else { middle = .infinity; most = .infinity }
            unseen = surface == 0 ? 1 : Double(blind) / Double(surface)
            smooth()
            keepOne { $0 < 0 }
            keepOne { $0 >= 0 }
        }

        /// Inside or outside, by counting walls along all three directions;
        /// two of the three decide, so one bad edge does no harm.
        static func inside(_ mesh: Mesh, n: (x: Int, y: Int, z: Int), low: Vec3) -> [Bool] {
            let all = [n.x, n.y, n.z], step = [n.y * n.z, n.z, 1]
            var votes = [UInt8](repeating: 0, count: n.x * n.y * n.z)
            func list(_ v: Vec3) -> [Double] { [(v.x - low.x) / cell, (v.y - low.y) / cell, (v.z - low.z) / cell] }
            let points = mesh.vertices.map(list)
            for axis in 0..<3 {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                var walls = [[Double]](repeating: [], count: all[u] * all[v])
                for t in mesh.triangles {
                    let a = points[t.a], b = points[t.b], c = points[t.c]
                    let area = (b[u] - a[u]) * (c[v] - a[v]) - (c[u] - a[u]) * (b[v] - a[v])
                    guard area != 0 else { continue }
                    let u0 = max(0, Int(min(a[u], b[u], c[u]).rounded(.up))), u1 = min(all[u] - 1, Int(max(a[u], b[u], c[u]).rounded(.down)))
                    let v0 = max(0, Int(min(a[v], b[v], c[v]).rounded(.up))), v1 = min(all[v] - 1, Int(max(a[v], b[v], c[v]).rounded(.down)))
                    guard u0 <= u1, v0 <= v1 else { continue }
                    for i in u0...u1 { for j in v0...v1 {
                        let p = Double(i) - a[u], q = Double(j) - a[v]
                        let s = (p * (c[v] - a[v]) - q * (c[u] - a[u])) / area, r = (q * (b[u] - a[u]) - p * (b[v] - a[v])) / area
                        if s >= 0, r >= 0, s + r <= 1 { walls[i * all[v] + j].append(a[axis] + s * (b[axis] - a[axis]) + r * (c[axis] - a[axis])) }
                    } }
                }
                for i in 0..<all[u] { for j in 0..<all[v] {
                    let w = walls[i * all[v] + j].sorted()
                    for k in stride(from: 0, to: w.count - 1, by: 2) {
                        let from = max(0, Int(w[k].rounded(.up))), to = min(all[axis] - 1, Int(w[k + 1].rounded(.down)))
                        guard from <= to else { continue }
                        for d in from...to { votes[i * step[u] + j * step[v] + d * step[axis]] += 1 }
                    }
                } }
            }
            return votes.map { $0 >= 2 }
        }

        /// 1-2-1 along each direction: takes off the steps of the grid.
        private mutating func smooth() {
            for step in [n.y * n.z, n.z, 1] {
                let old = value
                for x in 1..<(n.x - 1) { for y in 1..<(n.y - 1) { for z in 1..<(n.z - 1) {
                    let i = at(x, y, z)
                    value[i] = 0.5 * old[i] + 0.25 * (old[i - step] + old[i + step])
                } } }
            }
        }

        /// Only the largest piece stays: no loose bits, no closed bubbles.
        private mutating func keepOne(_ belongs: (Double) -> Bool) {
            var group = [Int32](repeating: 0, count: value.count), sizes = [0]
            for start in value.indices where group[start] == 0 && belongs(value[start]) {
                let id = Int32(sizes.count)
                var stack = [start], count = 0
                group[start] = id
                while let i = stack.popLast() {
                    count += 1
                    let z = i % n.z, y = i / n.z % n.y, x = i / (n.y * n.z)
                    func visit(_ j: Int) { if group[j] == 0, belongs(value[j]) { group[j] = id; stack.append(j) } }
                    if x > 0 { visit(i - n.y * n.z) }; if x < n.x - 1 { visit(i + n.y * n.z) }
                    if y > 0 { visit(i - n.z) }; if y < n.y - 1 { visit(i + n.z) }
                    if z > 0 { visit(i - 1) }; if z < n.z - 1 { visit(i + 1) }
                }
                sizes.append(count)
            }
            guard let best = sizes.indices.dropFirst().max(by: { sizes[$0] < sizes[$1] }) else { return }
            for i in value.indices where group[i] != 0 && group[i] != Int32(best) { value[i] = value[i] < 0 ? 0.3 : -0.3 }
        }

        /// Marching tetrahedra: always closed, and never an edge with three faces.
        func surface() -> Mesh {
            var mesh = Mesh(), known: [Int: Int] = [:]
            let sx = n.y * n.z, sy = n.z
            let corner = [0, sx, sx + sy, sy, 1, sx + 1, sx + sy + 1, sy + 1]
            let tets = [[0, 1, 2, 6], [0, 2, 3, 6], [0, 3, 7, 6], [0, 7, 4, 6], [0, 4, 5, 6], [0, 5, 1, 6]]
            func place(_ i: Int) -> Vec3 { low + Vec3(Double(i / sx), Double(i / sy % n.y), Double(i % sy)) * cell }
            func cut(_ a: Int, _ b: Int) -> Int {
                let (a, b) = a < b ? (a, b) : (b, a), key = a * value.count + b
                if let k = known[key] { return k }
                // Not right at a corner: very short edges would be merged away.
                let t = max(0.2, min(0.8, value[a] / (value[a] - value[b])))
                mesh.vertices.append(place(a) * (1 - t) + place(b) * t)
                known[key] = mesh.vertices.count - 1
                return mesh.vertices.count - 1
            }
            func face(_ a: Int, _ b: Int, _ c: Int, inner: Vec3) {
                let v = mesh.vertices, normal = (v[b] - v[a]).cross(v[c] - v[a])
                mesh.triangles.append(normal.dot(inner - v[a]) > 0 ? IndexTriangle(a, c, b) : IndexTriangle(a, b, c))
            }
            for x in 0..<(n.x - 1) { for y in 0..<(n.y - 1) { for z in 0..<(n.z - 1) {
                let i = at(x, y, z), negative = corner.filter { value[i + $0] < 0 }.count
                guard negative > 0, negative < 8 else { continue }
                for t in tets {
                    let all = t.map { i + corner[$0] }, own = all.filter { value[$0] < 0 }, out = all.filter { value[$0] >= 0 }
                    guard !own.isEmpty, !out.isEmpty else { continue }
                    let inner = own.map(place).reduce(.zero, +) * (1 / Double(own.count))
                    if own.count == 1 { face(cut(own[0], out[0]), cut(own[0], out[1]), cut(own[0], out[2]), inner: inner) }
                    else if own.count == 3 { face(cut(own[0], out[0]), cut(own[1], out[0]), cut(own[2], out[0]), inner: inner) }
                    else {
                        let a = cut(own[0], out[0]), b = cut(own[0], out[1]), c = cut(own[1], out[1]), d = cut(own[1], out[0])
                        face(a, b, c, inner: inner); face(a, c, d, inner: inner)
                    }
                }
            } } }
            return mesh
        }
    }

    // MARK: nearest point

    /// A k-d tree kept in one sorted list.
    final class Tree: @unchecked Sendable {
        let points: [Vec3]
        private var order: [Int32]
        private var axis: [UInt8]
        private var sorted: [Vec3]

        init(_ points: [Vec3]) {
            self.points = points
            order = points.indices.map { Int32($0) }
            axis = [UInt8](repeating: 0, count: points.count)
            sorted = []
            split(0, points.count)
            sorted = order.map { points[Int($0)] }
        }

        private static func part(_ v: Vec3, _ a: UInt8) -> Double { a == 0 ? v.x : a == 1 ? v.y : v.z }

        private func split(_ from: Int, _ to: Int) {
            guard to - from > 1 else { return }
            var lo = Vec3(.infinity, .infinity, .infinity), hi = lo * -1
            for i in from..<to {
                let v = points[Int(order[i])]
                lo = Vec3(min(lo.x, v.x), min(lo.y, v.y), min(lo.z, v.z)); hi = Vec3(max(hi.x, v.x), max(hi.y, v.y), max(hi.z, v.z))
            }
            let d = hi - lo, a: UInt8 = d.x >= d.y && d.x >= d.z ? 0 : d.y >= d.z ? 1 : 2
            order[from..<to].sort { Tree.part(points[Int($0)], a) < Tree.part(points[Int($1)], a) }
            let middle = (from + to) / 2
            axis[middle] = a
            split(from, middle); split(middle + 1, to)
        }

        func nearest(_ q: Vec3, within reach: Double) -> (index: Int, distance: Double)? {
            var best = reach * reach, found = -1
            sorted.withUnsafeBufferPointer { s in axis.withUnsafeBufferPointer { axis in
                func look(_ from: Int, _ to: Int) {
                    guard from < to else { return }
                    let m = (from + to) / 2, p = s[m], d = q - p, square = d.dot(d)
                    if square < best { best = square; found = m }
                    let side = Tree.part(d, axis[m])
                    if side < 0 { look(from, m); if side * side < best { look(m + 1, to) } }
                    else { look(m + 1, to); if side * side < best { look(from, m) } }
                }
                look(0, s.count)
            } }
            return found < 0 ? nil : (Int(order[found]), best.squareRoot())
        }
    }
}

extension Similarity {
    static let same = Similarity(scale: 1, rows: [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)], move: .zero)

    /// First `other`, then this one.
    public func after(_ other: Similarity) -> Similarity {
        let columns = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)].map { turn(other.turn($0)) }
        return Similarity(scale: scale * other.scale,
                          rows: [Vec3(columns[0].x, columns[1].x, columns[2].x), Vec3(columns[0].y, columns[1].y, columns[2].y),
                                 Vec3(columns[0].z, columns[1].z, columns[2].z)], move: apply(other.move))
    }

    public var inverse: Similarity {
        var out = Similarity(scale: 1 / scale, rows: [Vec3(rows[0].x, rows[1].x, rows[2].x), Vec3(rows[0].y, rows[1].y, rows[2].y),
                                                      Vec3(rows[0].z, rows[1].z, rows[2].z)], move: .zero)
        out.move = out.apply(move) * -1
        return out
    }
}
