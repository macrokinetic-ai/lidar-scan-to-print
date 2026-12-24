// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// The stand cut and the two-step rebuild, without Apple's engine. Shared by
/// `swift test` and `selftest`.
public enum RebuildScenarios {
    typealias Check = (String, Bool) -> Void

    public static func all() -> [CaptureScenarios.Result] {
        var results: [CaptureScenarios.Result] = []
        for part in [standCut, outline, joining, upright, sheet, circles] {
            part { results.append((name: $0, passed: $1)) }
        }
        return results
    }

    /// Boxes stacked on a grid of cells, as one closed surface: every cell
    /// face that has no neighbour becomes two triangles.
    static func cells(_ filled: Set<[Int]>, size: Double) -> Mesh {
        var index: [[Int]: Int] = [:]
        var mesh = Mesh()
        func corner(_ p: [Int]) -> Int {
            if let i = index[p] { return i }
            mesh.vertices.append(Vec3(Double(p[0]), Double(p[1]), Double(p[2])) * size)
            index[p] = mesh.vertices.count - 1
            return mesh.vertices.count - 1
        }
        for c in filled {
            for axis in 0..<3 {
                for side in [0, 1] {
                    var beside = c; beside[axis] += side == 1 ? 1 : -1
                    if filled.contains(beside) { continue }
                    let u = (axis + 1) % 3, v = (axis + 2) % 3
                    let ring = [[0, 0], [1, 0], [1, 1], [0, 1]].map { step -> Int in
                        var p = c; p[axis] += side; p[u] += step[0]; p[v] += step[1]
                        return corner(p)
                    }
                    let r = side == 1 ? ring : ring.reversed()
                    mesh.triangles.append(IndexTriangle(r[0], r[1], r[2]))
                    mesh.triangles.append(IndexTriangle(r[0], r[2], r[3]))
                }
            }
        }
        return mesh
    }

    /// A table shape with two legs, on a plate: heights 0-1 plate, 1-3 legs, 3-4 top.
    static var onStand: Mesh {
        var filled = Set<[Int]>()
        for x in -1..<6 { for y in -1..<3 { filled.insert([x, y, 0]) } }
        for z in 1..<3 { for y in 0..<2 { filled.insert([0, y, z]); filled.insert([4, y, z]) } }
        for x in 0..<5 { for y in 0..<2 { filled.insert([x, y, 3]) } }
        return cells(filled, size: 0.01)
    }

    static func standCut(_ check: Check) {
        let mesh = onStand
        check("the test shape is closed", MeshTopology.edgeCounts(mesh).boundary == 0)
        guard let cut = try? PlaneCut.removeBelow(0.015, in: mesh), let box = cut.mesh.boundingBox() else {
            check("the cut works", false); return
        }
        check("two legs leave two flat places", cut.faces.count == 2)
        check("each is as big as the leg", cut.faces.allSatisfy { abs($0.x - 0.01) < 1e-9 && abs($0.y - 0.02) < 1e-9 })
        let edges = MeshTopology.edgeCounts(cut.mesh)
        check("the result is closed", edges.boundary == 0 && edges.nonManifold == 0)
        check("its volume is right", abs(cut.mesh.signedVolume() - (2 * 2 * 1.5 + 10) * 1e-6) < 1e-12)
        check("the plate is gone", abs(box.max.x - box.min.x - 0.05) < 1e-9 && abs(box.max.z - box.min.z - 0.025) < 1e-6)
        check("the new faces are marked", cut.mesh.triangles.filter(\.addedByTool).count == cut.addedFaceCount && cut.addedFaceCount > 0)
        check("the new faces look down", cut.mesh.triangles.filter(\.addedByTool).allSatisfy { cut.mesh.faceNormal($0).z < 0 })
        check("a cut exactly at a corner height works", (try? PlaneCut.removeBelow(0.02, in: mesh))?.faces.count == 2)
        check("a cut above everything is refused", (try? PlaneCut.removeBelow(1, in: mesh)) == nil)
        check("a cut at nothing is refused", (try? PlaneCut.removeBelow(0, in: mesh)) == nil)
        let counts = PlaneCut.preview(mesh, steps: 8).map(\.faces.count)
        check("the preview shows plate, legs, top", counts.first == 1 && counts.contains(2) && counts.last == 1)

        // An L is not convex: its flat face must not cover the notch.
        let l = cells([[0, 0, 0], [1, 0, 0], [0, 1, 0]], size: 0.01)
        check("an L-shaped cut keeps its shape",
              abs(((try? PlaneCut.removeBelow(0.005, in: l))?.mesh.signedVolume() ?? 0) - 1.5e-6) < 1e-11)
        // A hollow box: the cut would be a ring, which is not handled.
        var hollow = SyntheticMeshes.closedBox(sx: 4, sy: 4, sz: 4)
        var inside = SyntheticMeshes.closedBox(sx: 2, sy: 2, sz: 2)
        inside.flipAllFaces()
        hollow.triangles += inside.triangles.map {
            IndexTriangle($0.a + hollow.vertices.count, $0.b + hollow.vertices.count, $0.c + hollow.vertices.count) }
        hollow.vertices += inside.vertices
        check("a hollow never gets a wrong lid", (try? PlaneCut.removeBelow(2, in: hollow))
            .map { MeshTopology.edgeCounts($0.mesh).nonManifold == 0 } ?? true)
    }

    static func camera(azimuth: Double, height: Double, distance: Double) -> CameraPose {
        // Y-up; looks at the origin along its own -Z.
        let z = Vec3(cos(height) * sin(azimuth), sin(height), cos(height) * cos(azimuth))
        let side = Vec3(0, 1, 0).cross(z)
        let x = side * (1 / side.length)
        return CameraPose(position: z * distance, axes: [x, z.cross(x), z])
    }

    static func ring(_ prefix: String, _ count: Int) -> [String: CameraPose] {
        Dictionary(uniqueKeysWithValues: (0..<count).map {
            (String(format: "\(prefix)-%03d", $0), camera(azimuth: Double($0) * 2 * .pi / Double(count), height: 0.5, distance: 0.4))
        })
    }

    static func outline(_ check: Check) {
        // A 60 x 40 x 20 mm box seen straight on from 1 m: 60 x 20... in Y-up terms x by y.
        let box = SyntheticMeshes.closedBox()
        let lens = Lens(focal: 1000, centreX: 100, centreY: 50, width: 200, height: 100)
        let pose = CameraPose(position: Vec3(0.02, 0, 1), axes: [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)])
        let mask = Silhouette.draw(box, pose: pose, lens: lens, margin: 0)
        let on = mask.indices.filter { mask[$0] != 0 }
        let columns = on.map { $0 % 200 }, rows = on.map { $0 / 200 }
        check("outline left and right", abs((columns.min() ?? 0) - 49) <= 2 && abs((columns.max() ?? 0) - 110) <= 2)
        check("outline top and bottom", abs((rows.min() ?? 0) - 30) <= 2 && abs((rows.max() ?? 0) - 70) <= 2)
        check("outline is filled", on.count >= (columns.max()! - columns.min()! + 1) * (rows.max()! - rows.min()! + 1))
        let wider = Silhouette.draw(box, pose: pose, lens: lens, margin: 3)
        check("the margin widens it", wider.filter { $0 != 0 }.count
              == (columns.max()! - columns.min()! + 7) * (rows.max()! - rows.min()! + 7))
        let behind = CameraPose(position: Vec3(0, 0, -1), axes: pose.axes)
        check("nothing behind the camera", Silhouette.draw(box, pose: behind, lens: lens, margin: 0).allSatisfy { $0 == 0 })
        check("35 mm focal length to pixels", Lens(focal35: 36, width: 4000, height: 3000).focal == 4000)
        check("the outline model loses its lowest rim", TwoSetRebuild.outlineMesh(onStand).triangles.count < onStand.triangles.count)
    }

    static func joining(_ check: Check) {
        let first = ring("a", 28), second = ring("b", 28)
        let all = (Array(first.keys) + Array(second.keys)).sorted()
        check("a left-out circle is found", TwoSetRebuild.movedSet(all: all, placed: Set(first.keys)) == second.keys.sorted())
        check("a few odd pictures are no circle", TwoSetRebuild.movedSet(all: all, placed: Set(all.dropLast(5))) == nil)
        check("all placed: nothing to do", TwoSetRebuild.movedSet(all: all, placed: Set(all)) == nil)

        // The same cameras after a turn, a move and another scale.
        let by = Similarity(scale: 1.7, rows: camera(azimuth: 1, height: 0.7, distance: 1).axes, move: Vec3(3, -2, 5))
        let moved = first.mapValues { CameraPose(position: by.apply($0.position), axes: $0.axes.map(by.turn)) }
        let back = TwoSetRebuild.check(joined: moved, alone: first)
        var worst = 1.0
        if let back {
            worst = abs(back.scale - 1 / 1.7)
            for (name, pose) in first { worst = max(worst, back.apply(moved[name]!.position).distance(to: pose.position)) }
        }
        check("the way back is found", worst < 1e-9)
        check("too few of the set joined is refused", TwoSetRebuild.check(joined: moved.filter { $0.key < "a-015" }, alone: first) == nil)
        var wrong = moved
        for (i, name) in moved.keys.sorted().enumerated() where i % 2 == 0 {
            wrong[name]!.position = wrong[name]!.position * -1
        }
        check("cameras in another arrangement are refused", TwoSetRebuild.check(joined: wrong, alone: first) == nil)

        // A box that stands askew on the table, with a crumb beside it.
        var askew = SyntheticMeshes.closedBox()
        let n = askew.vertices.count
        askew.vertices += [Vec3(0.2, 0.2, 0), Vec3(0.201, 0.2, 0), Vec3(0.2, 0.201, 0)]
        askew.triangles.append(IndexTriangle(n, n + 1, n + 2))
        let c = cos(0.6), s = sin(0.6)
        askew.vertices = askew.vertices.map { Vec3(c * $0.x - s * $0.y, s * $0.x + c * $0.y, $0.z) }
        let aslant = MeshChecker.check(askew, longestMM: 60).longestSideMeasuredMM ?? 0
        askew.squareUp()
        let straight = MeshChecker.check(askew, longestMM: 60).longestSideMeasuredMM ?? 0
        check("a box that stands askew is measured along its side", aslant > 70 && abs(straight - 60) < 0.01)
        var ball = SyntheticMeshes.closedSphere(radius: 1, segments: 120)
        let before = ball.vertices
        ball.squareUp()
        check("a round thing is not turned", ball.vertices == before)

        let up = Vec3(0, 0, 1), down = Vec3(0, 0.1, -1)
        check("half of one circle upside down is seen", TwoSetRebuild.misplaced((0..<28).map { $0 % 2 == 0 ? up : down }))
        check("a few odd pictures are no reason to refuse", !TwoSetRebuild.misplaced((0..<28).map { $0 == 9 || $0 == 20 ? down : up }))
        check("no gravity: nothing to say", !TwoSetRebuild.misplaced([]))
        let good = MeshChecker.check(SyntheticMeshes.closedBox(), longestMM: 60)
        var explained = good, refused = good
        explained.apply(trouble: "not joined", certain: false)
        refused.apply(trouble: "alike", certain: true)
        check("a reason alone does not fail a good model", good.status == .pass && explained.status == .pass && explained.reasons == good.reasons)
        var tape = good, open = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60)
        tape.apply(trouble: "alike - \(TwoSetRebuild.addMarks)", certain: true)
        check("the phone says what to do", good.advice == .passed && tape.advice == .addMarks && open.advice == .holes)
        open.apply(trouble: "not joined", certain: false)
        check("a failed model starts with why", open.reasons.first == "not joined" && open.reasons.count > 1)
        check("pictures in the wrong place always fail", refused.status == .fail && refused.reasons == ["alike"])
    }

    /// The printed scan sheet: 1 unit of this made world is 250 mm.
    static func sheet(_ check: Check) {
        let lens = Lens(focal: 900, centreX: 400, centreY: 300, width: 800, height: 600)
        // The paper lies in the ground plane (z up), its middle at zero.
        func onPaper(_ v: Vec3, lift: Double = 0) -> Vec3 { Vec3((v.x - 105) / 250, (v.y + 147) / 250, lift / 250) }
        func pose(_ azimuth: Double, _ height: Double) -> CameraPose {
            let a = azimuth * .pi / 180, e = height * .pi / 180
            let z = Vec3(cos(e) * cos(a), cos(e) * sin(a), sin(e)), x = Vec3(-sin(a), cos(a), 0)
            return CameraPose(position: z * 2.0, axes: [x, z.cross(x), z])
        }
        func seen(_ v: Vec3, _ pose: CameraPose) -> ScanSheet.Point {
            let d = v - pose.position, depth = -d.dot(pose.axes[2])
            return .init(lens.centreX + d.dot(pose.axes[0]) / depth * lens.focal,
                         lens.centreY - d.dot(pose.axes[1]) / depth * lens.focal)
        }
        func pictures(page: Int, lift: (Vec3) -> Double = { _ in 0 }) -> [ScanSheet.Picture] {
            (0..<10).map { i in
                let pose = pose(Double(i) * 36, 40)
                let marks = (0..<14).map { m in
                    let id = m + (page == 1 ? 0 : 20)
                    return ScanSheet.Mark(id: id, corners: (0..<4).map {
                        let place = ScanSheet.place(id: id, corner: $0)
                        return seen(onPaper(place, lift: lift(place)), pose)
                    })
                }
                return .init(pose: pose, lens: lens, marks: marks)
            }
        }
        let flat = ScanSheet.measure(pictures(page: 1), page: 1)
        check("sheet: the scale is exact on a flat sheet", flat.map { abs($0.mmPerUnit - 250) < 0.01 && $0.corners == 56 } ?? false)
        check("sheet: page 2 is not page 1", ScanSheet.measure(pictures(page: 2), page: 1) == nil
              && ScanSheet.measure(pictures(page: 2), page: 2) != nil)
        // The two short ends curl up by 5 mm.
        let curled = ScanSheet.measure(pictures(page: 1) { 5 * pow(($0.y + 147) / 109, 2) }, page: 1)
        check("sheet: curled up 5 mm it still measures within 1%", curled.map { abs($0.mmPerUnit / 250 - 1) < 0.01 } ?? false)
        // Half of the pictures were taken after the sheet slid by 30 mm.
        var moved = pictures(page: 1)
        for i in 5..<10 {
            moved[i].marks = moved[i].marks.map { m in
                ScanSheet.Mark(id: m.id, corners: (0..<4).map {
                    seen(onPaper(ScanSheet.place(id: m.id, corner: $0) + Vec3(30, 0, 0)), moved[i].pose)
                })
            }
        }
        check("sheet: a sheet that moved is refused or still right",
              ScanSheet.measure(moved, page: 1).map { abs($0.mmPerUnit / 250 - 1) < 0.01 } ?? true)
        check("sheet: three pictures are not enough", ScanSheet.measure(Array(pictures(page: 1).prefix(3)), page: 1) == nil)

        // One drawn picture: find and read the marks.
        let view = pose(200, 50)
        var grey = [UInt8](repeating: 0, count: 800 * 600)
        for row in 0..<600 {
            for column in 0..<800 {
                let across = (Double(column) + 0.5 - 400) / 900, up = (300 - Double(row) - 0.5) / 900
                let ray = view.axes[0] * across + view.axes[1] * up - view.axes[2]
                let hit = view.position + ray * (-view.position.z / ray.z)
                let x = hit.x * 250 + 105, y = 147 - hit.y * 250
                var value: UInt8 = x < 0 || x > 210 || y < 0 || y > 297 ? 120 : 235
                for (i, c) in ScanSheet.centres.enumerated() where abs(x - c.x) < 12 && abs(y - c.y) < 12 {
                    let u = Int((x - c.x + 12) / 4), v = Int((y - c.y + 12) / 4)
                    let edge = u == 0 || v == 0 || u >= 5 || v >= 5
                    let bit = 15 - ((v - 1) * 4 + u - 1)
                    value = !edge && (Int(ScanSheet.codes[i]!) >> bit) % 2 == 1 ? 235 : 25
                }
                grey[row * 800 + column] = value
            }
        }
        let marks = grey.withUnsafeBufferPointer { ScanSheet.marks(grey: $0, width: 800, height: 600) }
        var worst = 0.0
        for m in marks {
            for k in 0..<4 {
                let real = seen(onPaper(ScanSheet.place(id: m.id, corner: k)), view)
                worst = max(worst, abs(real.x - m.corners[k].x), abs(real.y - m.corners[k].y))
            }
        }
        check("sheet: all 14 marks are found in a picture (\(marks.count))", Set(marks.map(\.id)) == Set(0..<14))
        check("sheet: their corners are right within a pixel (worst \(worst))", worst < 1)

        // The report: the typed size stays, the sheet only comments.
        var report = MeshChecker.check(cells([[0, 0, 0]], size: 0.3), longestMM: 80, options: .init())
        report.compare(sheet: .init(mmPerUnit: 250, corners: 56, errorMM: 0.1), checkLineMM: 97, mmPerUnit: 1000, fromPhone: true)
        check("sheet: the measured check line corrects a 97% print",
              report.sheet.map { abs($0.longestMM - 0.3 * 250 * 0.97) < 1e-6 && $0.disagreesWithPhone } ?? false)
        check("sheet: far from the typed size is said aloud", report.sizeDoubt?.typedMM == 80)
        var near = MeshChecker.check(cells([[0, 0, 0]], size: 0.3), longestMM: 77, options: .init())
        check("sheet: no sheet, no doubt", near.sizeDoubt == nil)
        near.compare(sheet: .init(mmPerUnit: 250, corners: 56, errorMM: 0.1), checkLineMM: 100, mmPerUnit: 1000, fromPhone: true)
        check("sheet: a model 1 mm thin is no reason to worry", near.sizeDoubt == nil)
        check("sheet: the typed size decides", report.dimensionsMM.map { abs($0.x - 80) < 1e-6 } ?? false)
        let ups = [Vec3(0, 1, 0), Vec3(0.05, 1, 0), nil, Vec3(1, 0, 0), Vec3(0, 1, 0.05), Vec3(-1, 0, 0)]
        check("positions are told apart by gravity", Upright.positions(ups) == [0, 0, nil, 1, 0, 2])
    }

    /// Which picture shows the object in which position.
    static func circles(_ check: Check) {
        let up = Vec3(0, 1, 0), side = Vec3(1, 0, 0), bad = Vec3(0, 0, 1)
        func ups(_ v: Vec3, _ n: Int = 20) -> [Vec3] { Array(repeating: v, count: n) }
        check("circles: laid down, up is another direction", !TwoSetRebuild.joinedByBackground([ups(up), ups(side), ups(side * -1)]))
        check("circles: both sides with one up = joined by the sheet",
              TwoSetRebuild.joinedByBackground([ups(up), ups(side), ups(side)]))
        check("circles: a circle that is half in the wrong place is seen",
              TwoSetRebuild.joinedByBackground([ups(up, 12) + ups(bad, 8), ups(side), ups(side * -1)]))
        let list = CircleList(circles: [1, 5, 6])
        let names = ["scan-001-a.heic", "scan-001-b.heic", "scan-001-c.heic", "scan-002-a.heic"]
        check("circles: old pictures stay out of a complete new scan",
              CircleList.leftOver(circleOf: ["n1": 1, "n2": 5, "n3": 6], pictures: ["o1", "n1", "n2", "n3"]) == ["o1"])
        check("circles: an incomplete new scan keeps every picture",
              CircleList.leftOver(circleOf: ["n1": 1, "n2": 5], pictures: ["o1", "n1", "n2"]).isEmpty
              && CircleList.leftOver(circleOf: [:], pictures: ["o1"]).isEmpty)
        check("circles: a list is only about its own session", list.names(listFile: "scan-001-circles.json", pictures: names)
              == ["scan-001-a.heic": 0, "scan-001-b.heic": 1, "scan-001-c.heic": 2])
        check("circles: a late picture belongs to the last circle",
              list.names(listFile: "scan-001-circles.json", pictures: names + ["scan-001-d.heic"])["scan-001-d.heic"] == 2)
        check("circles: a list that does not match says nothing",
              list.names(listFile: "scan-001-circles.json", pictures: (10..<20).map { "scan-001-\($0).heic" }).isEmpty)
        check("circles: positions", [1, 2, 4, 5, 6, 3].map(CircleList.position) == [0, 0, 0, 1, 2, 3])

        // The list travels with the pictures.
        let fm = FileManager.default
        let project = fm.temporaryDirectory.appendingPathComponent("circles-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: project) }
        let folders = CaptureFolders(projectURL: project)
        guard let session = try? folders.makeSession() else { check("circles: a session folder", false); return }
        try? Data([1]).write(to: session.imagesURL.appendingPathComponent("IMG_1.heic"))
        try? JSONEncoder().encode(CircleList(circles: [5])).write(to: session.folderURL.appendingPathComponent(CircleList.fileName))
        _ = try? folders.importPictures(from: session)
        let moved = (try? Data(contentsOf: folders.imagesURL.appendingPathComponent("scan-001-circles.json")))
            .flatMap { try? JSONDecoder().decode(CircleList.self, from: $0) }
        check("circles: the list is imported with the pictures", moved?.circles == [5] && folders.pictureCount == 1)
    }

    static func upright(_ check: Check) {
        let up = Vec3(0.6, 0.8, 0)
        let turned = Upright.turn(up)(up)
        check("up is turned to up", turned.distance(to: Vec3(0, 1, 0)) < 1e-12)
        let v = Upright.turn(up)(Vec3(1, 2, 3))
        check("turning keeps lengths", abs(v.length - Vec3(1, 2, 3).length) < 1e-12)
        check("upside down is turned back", Upright.turn(Vec3(0, -1, 0))(Vec3(0, -1, 0)) == Vec3(0, 1, 0))
        let standing = Array(repeating: up, count: 28), lying = Array(repeating: Vec3(0, 0, 1), count: 40)
        let found = Upright.first(standing + lying)
        check("the first position wins, not the bigger one", (found?.up.distance(to: up) ?? 1) < 1e-9 && found?.others == 40)
        check("one bad first picture does not matter",
              (Upright.first([Vec3(0, 0, 1)] + standing)?.up.distance(to: up) ?? 1) < 1e-9)
        check("no gravity, no answer", Upright.first([]) == nil)
        // A real picture: portrait phone, gravity as stored (x, y, z) in g.
        // The picture's left is up, so the camera's own up is about -x.
        let level = CameraPose(position: .zero, axes: [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)])
        let seen = Upright.up(gravity: Vec3(0, -1, 0), pose: level)
        check("gravity in a portrait picture", seen == Vec3(-1, 0, 0))
    }
}
