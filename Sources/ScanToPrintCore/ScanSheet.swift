// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// The printed A4 scan sheet (Tools/scan_sheet.py draws the same layout):
/// 14 square marks per page whose places are known in millimetres, so the
/// pictures can be measured with them. It only gives a second opinion; the
/// size the person typed decides.
public enum ScanSheet {
    public static let markMM = 24.0
    /// Middle of each mark, from the top left corner of the page, y down.
    public static let centres: [(x: Double, y: Double)] = [
        (25, 38), (78, 38), (132, 38), (185, 38), (25, 256), (78, 256), (132, 256), (185, 256),
        (25, 92), (185, 92), (25, 147), (185, 147), (25, 202), (185, 202)]
    /// The 4 x 4 inner squares of each mark, row by row, white = 1 (marks 0
    /// to 13 on page 1 and 20 to 33 on page 2 of ArUco's DICT_4X4_50).
    public static let codes: [Int: UInt16] = [
        0: 0xB532, 1: 0x0F9A, 2: 0x332D, 3: 0x9946, 4: 0x549E, 5: 0x79CD, 6: 0x9E2E, 7: 0xC4F2, 8: 0xFEDA,
        9: 0xCF56, 10: 0xF991, 11: 0x11A7, 12: 0x0EB7, 13: 0x2A0F,
        20: 0x868B, 21: 0xB02B, 22: 0xCCD5, 23: 0xDD82, 24: 0xFE47, 25: 0x9471, 26: 0xACE4, 27: 0xA554,
        28: 0x2123, 29: 0x346F, 30: 0x4415, 31: 0x57B2, 32: 0x9ECF, 33: 0xF0CB]

    public struct Point: Sendable, Equatable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }
    /// Corners in pixels: top left, top right, bottom right, bottom left of
    /// the mark as printed.
    public struct Mark: Sendable {
        public var id: Int
        public var corners: [Point]
        public init(id: Int, corners: [Point]) { self.id = id; self.corners = corners }
    }
    public struct Picture: Sendable {
        public var pose: CameraPose
        public var lens: Lens
        public var marks: [Mark]
        public init(pose: CameraPose, lens: Lens, marks: [Mark]) { self.pose = pose; self.lens = lens; self.marks = marks }
    }
    public struct Reading: Codable, Sendable {
        /// Millimetres per unit of the model.
        public var mmPerUnit: Double
        public var corners: Int
        /// How well the corners fit the printed layout.
        public var errorMM: Double
        public init(mmPerUnit: Double, corners: Int, errorMM: Double) {
            self.mmPerUnit = mmPerUnit; self.corners = corners; self.errorMM = errorMM
        }
    }

    /// Where a corner of a mark is on the paper, in mm.
    public static func place(id: Int, corner: Int) -> Vec3 {
        let c = centres[id % 20], h = markMM / 2
        let d = [(-h, -h), (h, -h), (h, h), (-h, h)][corner]
        return Vec3(c.x + d.0, -(c.y + d.1), 0)
    }

    // MARK: finding a mark

    /// Where the point (u, v) of the unit square lies inside four corners.
    static func inside(_ q: [Point]) -> (Double, Double) -> Point {
        let dx1 = q[1].x - q[2].x, dx2 = q[3].x - q[2].x, sx = q[0].x - q[1].x + q[2].x - q[3].x
        let dy1 = q[1].y - q[2].y, dy2 = q[3].y - q[2].y, sy = q[0].y - q[1].y + q[2].y - q[3].y
        let d = dx1 * dy2 - dx2 * dy1
        let g = d == 0 ? 0 : (sx * dy2 - dx2 * sy) / d, h = d == 0 ? 0 : (dx1 * sy - sx * dy1) / d
        let a = q[1].x - q[0].x + g * q[1].x, b = q[3].x - q[0].x + h * q[3].x
        let c = q[1].y - q[0].y + g * q[1].y, e = q[3].y - q[0].y + h * q[3].y
        return { u, v in
            let w = g * u + h * v + 1
            return Point((a * u + b * v + q[0].x) / w, (c * u + e * v + q[0].y) / w)
        }
    }

    /// All marks in a grey picture. Each mark is one connected dark frame
    /// with white around it, so: darker than its surroundings, connected,
    /// four corners, and then the code inside must be right.
    public static func marks(grey: UnsafeBufferPointer<UInt8>, width: Int, height: Int) -> [Mark] {
        // Look in a smaller copy; measure in the full picture.
        let step = max(1, width / 1600), w = width / step, h = height / step
        guard w > 40, h > 40 else { return [] }
        var small = [Int32](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var sum: Int32 = 0
                for j in 0..<step { for i in 0..<step { sum += Int32(grey[(y * step + j) * width + x * step + i]) } }
                small[y * w + x] = sum / Int32(step * step)
            }
        }
        var sums = [Int32](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h {
            var row: Int32 = 0
            for x in 0..<w {
                row += small[y * w + x]
                sums[(y + 1) * (w + 1) + x + 1] = sums[y * (w + 1) + x + 1] + row
            }
        }
        let r = w / 40
        var dark = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            let top = max(0, y - r), bottom = min(h, y + r + 1)
            for x in 0..<w {
                let left = max(0, x - r), right = min(w, x + r + 1)
                let sum = sums[bottom * (w + 1) + right] - sums[top * (w + 1) + right] - sums[bottom * (w + 1) + left] + sums[top * (w + 1) + left]
                dark[y * w + x] = small[y * w + x] * Int32((bottom - top) * (right - left)) * 10 < sum * 8
            }
        }
        var found: [Int: Mark] = [:]
        var stack: [Int] = []
        for start in 0..<(w * h) where dark[start] {
            dark[start] = false
            stack.append(start)
            var rows: [Int: (low: Int, high: Int)] = [:]
            var count = 0
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                count += 1
                let old = rows[y] ?? (x, x)
                rows[y] = (min(old.low, x), max(old.high, x))
                if x > 0, dark[p - 1] { dark[p - 1] = false; stack.append(p - 1) }
                if x + 1 < w, dark[p + 1] { dark[p + 1] = false; stack.append(p + 1) }
                if y > 0, dark[p - w] { dark[p - w] = false; stack.append(p - w) }
                if y + 1 < h, dark[p + w] { dark[p + w] = false; stack.append(p + w) }
            }
            guard count > 150, rows.count > 12, let four = corners(of: rows) else { continue }
            let full = four.map { Point(($0.x + 0.5) * Double(step), ($0.y + 0.5) * Double(step)) }
            let better = refine(full, grey: grey, width: width, height: height)
            if let mark = read(better, grey: grey, width: width, height: height) { found[mark.id] = mark }
        }
        return Array(found.values)
    }

    /// The four corners of a shape given by its left and right end per row,
    /// clockwise in the picture; nil when it is not four-sided.
    static func corners(of rows: [Int: (low: Int, high: Int)]) -> [Point]? {
        let edge = rows.flatMap { [Point(Double($0.value.low), Double($0.key)), Point(Double($0.value.high), Double($0.key))] }
        let n = Double(edge.count)
        let middle = Point(edge.map(\.x).reduce(0, +) / n, edge.map(\.y).reduce(0, +) / n)
        func far(_ a: Point) -> Point {
            edge.max { pow($0.x - a.x, 2) + pow($0.y - a.y, 2) < pow($1.x - a.x, 2) + pow($1.y - a.y, 2) }!
        }
        func side(_ a: Point, _ b: Point, _ p: Point) -> Double { (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }
        let a = far(middle), c = far(a)
        let b = edge.min { side(a, c, $0) < side(a, c, $1) }!, d = edge.max { side(a, c, $0) < side(a, c, $1) }!
        let area = (side(a, c, d) - side(a, c, b)) / 2
        // Its own area between the ends, against the four corners' area.
        let filled = rows.values.reduce(0.0) { $0 + Double($1.high - $1.low) }
        guard area > 150, abs(filled / area - 1) < 0.15, -side(a, c, b) > 0.2 * area, side(a, c, d) > 0.2 * area else { return nil }
        return [a, b, c, d]
    }

    /// Is this four-sided shape one of the sheet's marks? `corners` go
    /// clockwise in the picture; `grey` is row by row, 0 = black.
    public static func read(_ corners: [Point], grey: UnsafeBufferPointer<UInt8>, width: Int, height: Int) -> Mark? {
        guard corners.count == 4 else { return nil }
        let at = inside(corners)
        var cells = [Double](repeating: 0, count: 36)
        for row in 0..<6 {
            for column in 0..<6 {
                var sum = 0.0
                for (du, dv) in [(0.0, 0.0), (-0.2, -0.2), (0.2, -0.2), (0.2, 0.2), (-0.2, 0.2)] {
                    let p = at((Double(column) + 0.5 + du) / 6, (Double(row) + 0.5 + dv) / 6)
                    guard p.x >= 0, p.y >= 0, p.x < Double(width), p.y < Double(height) else { return nil }
                    sum += Double(grey[Int(p.y) * width + Int(p.x)])
                }
                cells[row * 6 + column] = sum / 5
            }
        }
        let low = cells.min()!, high = cells.max()!
        guard high - low > 40 else { return nil }
        let white = cells.map { $0 > (low + high) / 2 }
        for i in 0..<6 where white[i] || white[30 + i] || white[i * 6] || white[i * 6 + 5] { return nil }
        var inner = [Bool]()
        for row in 1...4 { inner += white[(row * 6 + 1)...(row * 6 + 4)] }
        for turn in 0..<4 {
            var code: UInt16 = 0
            for bit in inner { code = code << 1 | (bit ? 1 : 0) }
            if let id = codes.first(where: { $0.value == code })?.key {
                return Mark(id: id, corners: (0..<4).map { corners[($0 + turn) % 4] })
            }
            // A quarter turn: the next corner becomes the first.
            var turned = inner
            for row in 0..<4 { for column in 0..<4 { turned[row * 4 + column] = inner[column * 4 + 3 - row] } }
            inner = turned
        }
        return nil
    }

    /// Move the corners onto the real black-white edges: find the edge at
    /// places along each side, put a line through them, and cross the lines.
    public static func refine(_ corners: [Point], grey: UnsafeBufferPointer<UInt8>, width: Int, height: Int) -> [Point] {
        func value(_ x: Double, _ y: Double) -> Double? {
            let i = Int(x - 0.5), j = Int(y - 0.5)
            guard x >= 0.5, y >= 0.5, i + 1 < width, j + 1 < height else { return nil }
            let a = x - 0.5 - Double(i), b = y - 0.5 - Double(j)
            let p = j * width + i
            let upper = Double(grey[p]) * (1 - a) + Double(grey[p + 1]) * a
            let lower = Double(grey[p + width]) * (1 - a) + Double(grey[p + width + 1]) * a
            return upper * (1 - b) + lower * b
        }
        var lines: [(p: Point, d: Point)] = []
        for side in 0..<4 {
            let a = corners[side], b = corners[(side + 1) % 4]
            let length = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
            guard length > 12 else { return corners }
            let along = Point((b.x - a.x) / length, (b.y - a.y) / length), out = Point(along.y, -along.x)
            let reach = max(3, min(8, length / 14))
            var found: [Point] = []
            for step in 2...18 {
                let t = Double(step) / 20 * length
                let c = Point(a.x + along.x * t, a.y + along.y * t)
                var weight = 0.0, sum = 0.0
                for k in stride(from: -reach, through: reach, by: 0.5) {
                    guard let far = value(c.x + out.x * (k + 0.5), c.y + out.y * (k + 0.5)),
                          let near = value(c.x + out.x * (k - 0.5), c.y + out.y * (k - 0.5)) else { continue }
                    let rise = max(0, far - near)     // black inside, white outside
                    weight += rise * rise; sum += rise * rise * k
                }
                if weight > 200 { found.append(Point(c.x + out.x * sum / weight, c.y + out.y * sum / weight)) }
            }
            guard found.count >= 8 else { return corners }
            // Line through the middle one of the found places, twice, the
            // second time without the worst ones.
            var line = (p: a, d: along)
            for _ in 0..<2 {
                let n = Double(found.count)
                let mx = found.map(\.x).reduce(0, +) / n, my = found.map(\.y).reduce(0, +) / n
                var xx = 0.0, xy = 0.0, yy = 0.0
                for q in found { xx += (q.x - mx) * (q.x - mx); xy += (q.x - mx) * (q.y - my); yy += (q.y - my) * (q.y - my) }
                let angle = 0.5 * atan2(2 * xy, xx - yy)
                line = (Point(mx, my), Point(cos(angle), sin(angle)))
                let off = found.map { abs(($0.x - mx) * line.d.y - ($0.y - my) * line.d.x) }
                let limit = max(0.3, 2.5 * off.sorted()[off.count / 2])
                found = zip(found, off).filter { $0.1 <= limit }.map(\.0)
            }
            lines.append(line)
        }
        var out: [Point] = []
        for i in 0..<4 {
            let a = lines[(i + 3) % 4], b = lines[i]
            let d = a.d.x * b.d.y - a.d.y * b.d.x
            guard abs(d) > 0.05 else { return corners }
            let t = ((b.p.x - a.p.x) * b.d.y - (b.p.y - a.p.y) * b.d.x) / d
            out.append(Point(a.p.x + a.d.x * t, a.p.y + a.d.y * t))
        }
        let moved = zip(out, corners).map { abs($0.x - $1.x) + abs($0.y - $1.y) }.max()!
        return moved < 20 ? out : corners
    }

    // MARK: measuring

    /// The scale of the model from the marks. Only pictures of ONE placing
    /// of the sheet and object may go in together. nil = not enough marks,
    /// or they do not fit the layout (page not turned, sheet moved).
    public static func measure(_ pictures: [Picture], page: Int) -> Reading? {
        let ids = page == 1 ? 0..<14 : 20..<34
        var rays: [Int: [(from: Vec3, along: Vec3)]] = [:]
        for picture in pictures {
            for mark in picture.marks where ids.contains(mark.id) {
                for (k, corner) in mark.corners.enumerated() {
                    let x = (corner.x - picture.lens.centreX) / picture.lens.focal
                    let y = (picture.lens.centreY - corner.y) / picture.lens.focal
                    let axes = picture.pose.axes
                    let d = axes[0] * x + axes[1] * y - axes[2]
                    rays[mark.id * 4 + k, default: []].append((picture.pose.position, d * (1 / d.length)))
                }
            }
        }
        var from: [Vec3] = [], to: [Vec3] = []
        for (key, all) in rays.sorted(by: { $0.key < $1.key }) where all.count >= 4 {
            var use = all.map { (position: $0.from, direction: $0.along) }
            var point: Vec3?
            for _ in 0..<3 {
                point = PicturePlaces.centre(use, smallestSpread: 0.002)
                guard let p = point else { break }
                let off = all.map { ($0.along.cross(p - $0.from)).length }
                let limit = max(3 * off.sorted()[off.count / 2], 1e-9)
                use = zip(all, off).filter { $0.1 <= limit }.map { (position: $0.0.from, direction: $0.0.along) }
            }
            if let point { from.append(point); to.append(place(id: key / 4, corner: key % 4)) }
        }
        guard from.count >= 12, let fit = Similarity.fit(from: from, to: to) else { return nil }
        let error = (zip(from, to).map { pow(fit.apply($0).distance(to: $1), 2) }.reduce(0, +) / Double(from.count)).squareRoot()
        // A sheet that curls up 8 mm fits to 3.7 mm and is still right to
        // 0.1% in size, so curling is no reason to refuse.
        guard error < 4 else { return nil }
        return Reading(mmPerUnit: fit.scale, corners: from.count, errorMM: error)
    }
}
