// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// Pictures -> one model, also when the object was laid down or turned over
/// between circles. See TwoSetRebuild for the method and the reasons.
@available(macOS 12.0, *)
enum Rebuild {
    struct Output {
        var mesh: Mesh                  // Z-up, upright as in the first circle
        var cameras: [Vec3]             // same frame
        var notes: [String]             // for the report, in plain words
        /// The stand was already left out, so there is nothing to cut.
        var withoutStand = false
        /// What the printed scan sheet says, best reading first.
        var sheet: [ScanSheet.Reading] = []
        /// The pictures come from a phone, so the scan's own size is real.
        var fromPhone = false
        /// Why the pictures did not fit together, and what to do about it.
        var trouble: (text: String, certain: Bool)?
    }

    private struct Part {
        var mesh: Mesh                  // Y-up, as the engine gives it
        var poses: [String: CameraPose]
        var gravity: [String: Vec3]
    }

    /// `cutBelowMM`: also leave a stand out of the outlines, so the stand
    /// does not have to match when the object is off it.
    static func run(imagesDirectory: String, outputDirectory: String, detail: Photogrammetry.Detail,
                    cutBelowMM: Double?, mmPerUnit: Double, show: @escaping (String) -> Void) throws -> Output {
        var pictures = Photogrammetry.pictures(in: imagesDirectory)
        var circleOf: [String: Int] = [:]
        for (list, names) in lists(for: pictures) { for (name, i) in names { circleOf[name] = list.circles[i] } }
        let old = CircleList.leftOver(circleOf: circleOf, pictures: pictures.map(\.lastPathComponent))
        pictures.removeAll { old.contains($0.lastPathComponent) }
        let leftOut = old.isEmpty ? [] : ["\(old.count) pictures of an older scan in this project were not used: the newer scan has every circle"]
        leftOut.forEach(show)
        var out = try run(pictures: pictures, outputDirectory: outputDirectory, detail: detail,
                          cutBelowMM: cutBelowMM, mmPerUnit: mmPerUnit, show: show)
        out.notes += leftOut
        return out
    }

    private static func run(pictures: [URL], outputDirectory: String, detail: Photogrammetry.Detail,
                            cutBelowMM: Double?, mmPerUnit: Double, show: @escaping (String) -> Void) throws -> Output {
        let madeGravity = madeGravity(of: pictures)
        func rebuild(_ name: String, _ files: [URL], outlines: [String: Photogrammetry.Outline]? = nil,
                     detail: Photogrammetry.Detail = detail) throws -> Part {
            let usdz = URL(fileURLWithPath: outputDirectory + "/\(name).usdz")
            let obj = URL(fileURLWithPath: outputDirectory + "/\(name).obj")
            try? FileManager.default.removeItem(at: usdz)
            try? FileManager.default.removeItem(at: obj)
            var shown = -1
            let solved = try Photogrammetry.reconstruct(pictures: files, outlines: outlines,
                                                       outputURL: usdz, detail: detail) { fraction in
                let percent = Int(fraction * 100)
                if percent / 10 != shown / 10 { shown = percent; show("  \(percent)%") }
            }
            try Photogrammetry.convertUSDZToOBJ(usdz: usdz, obj: obj)
            // Where each picture was taken from, to look into a bad result.
            let rows = solved.poses.sorted { $0.key < $1.key }.map { name, pose in
                ([pose.position] + pose.axes).flatMap { [$0.x, $0.y, $0.z] }.reduce(name) { $0 + ",\($1)" }
            }
            try? (["file,x,y,z,xx,xy,xz,yx,yy,yz,zx,zy,zz"] + rows).joined(separator: "\n")
                .write(toFile: outputDirectory + "/\(name)-cameras.csv", atomically: true, encoding: .utf8)
            return Part(mesh: try OBJIO.load(path: obj.path), poses: solved.poses, gravity: solved.gravity.merging(madeGravity) { real, _ in real })
        }
        func upright(_ part: Part, notes: [String]) -> Output {
            var mesh = part.mesh, cameras = part.poses.values.map(\.position), notes = notes
            let ups = part.poses.keys.sorted().compactMap { name in
                part.gravity[name].map { Upright.up(gravity: $0, pose: part.poses[name]!) }
            }
            if let found = Upright.first(ups) {
                let turn = Upright.turn(found.up)
                mesh.vertices = mesh.vertices.map(turn)
                cameras = cameras.map(turn)
                if found.others >= TwoSetRebuild.smallestSet {
                    notes.append("\(found.others) pictures show the object in another position; \"up\" is from the first one")
                }
            } else if !part.poses.isEmpty {
                notes.append("the pictures do not say which way is up; check that the model stands straight, or its size is wrong")
            }
            mesh.convertYUpToZUp()
            var out = Output(mesh: mesh, cameras: cameras.map(Mesh.yUpToZUp), notes: notes)
            out.fromPhone = !part.gravity.isEmpty && madeGravity.isEmpty
            if #available(macOS 15.0, *), !part.poses.isEmpty {
                show("looking for the scan sheet in the pictures...")
                out.sheet = SheetReader.read(pictures: pictures, poses: part.poses, gravity: part.gravity)
            }
            return out
        }

        func ups(_ part: Part, _ files: [URL]) -> [Vec3] {
            files.map(\.lastPathComponent).compactMap { name in
                guard let pose = part.poses[name], let g = part.gravity[name] else { return nil }
                return Upright.up(gravity: g, pose: pose)
            }
        }
        func alikeSides(_ part: Part, _ files: [URL]) -> (text: String, certain: Bool)? {
            TwoSetRebuild.misplaced(ups(part, files))
                ? ("the object looks alike from several sides, so pictures were put in the wrong place - \(TwoSetRebuild.addMarks)", true) : nil
        }

        show("rebuilding \(pictures.count) pictures at detail '\(detail.rawValue)' (PhotogrammetrySession)...")
        let first = try rebuild("rebuilt", pictures)
        let names = pictures.map(\.lastPathComponent)
        // No solved poses, or an older Mac: nothing can be done about sets.
        guard !first.poses.isEmpty, #available(macOS 15.0, *) else { return upright(first, notes: []) }
        // One group of pictures per position of the object. The app says
        // which; without its list, the pictures left out are the moved ones.
        var groups: [[URL]] = [], alone: [Part?] = []
        let known = positions(of: pictures)
        if known.count > 1 {
            let allPlaced = known.allSatisfy { files in
                Double(files.filter { first.poses[$0.lastPathComponent] != nil }.count) >= TwoSetRebuild.placedShare * Double(files.count)
            }
            if allPlaced, !TwoSetRebuild.joinedByBackground(known.map { ups(first, $0) }) {
                let left = names.count - first.poses.count
                return upright(first, notes: ["\(known.count) positions of the object were joined"]
                    + (left == 0 ? [] : ["\(left) of \(names.count) pictures could not be placed and were not used"]))
            }
            show(allPlaced ? "the pictures were joined by the table, not by the object" : "not every position could be joined")
            groups = known
            alone = known.map { _ in nil }
        } else if let moved = TwoSetRebuild.movedSet(all: names, placed: Set(first.poses.keys)) {
            let movedSet = Set(moved)
            groups = [pictures.filter { !movedSet.contains($0.lastPathComponent) }, pictures.filter { movedSet.contains($0.lastPathComponent) }]
            alone = [first, nil]
        } else {
            let left = names.count - first.poses.count
            var out = upright(first, notes: left == 0 ? [] : ["\(left) of \(names.count) pictures could not be placed and were not used"])
            if known.count == 1 { out.trouble = alikeSides(first, pictures) }
            return out
        }

        // From here on, any trouble falls back to the first position, and
        // the report says so. The checks then judge that model alone.
        func fallBack(_ why: String) throws -> Output {
            show("  \(why)")
            let model = try alone.count == 2 && known.count < 2 ? first : rebuild("rebuilt", groups[0])
            var out = upright(model, notes: ["\(names.count - groups[0].count) pictures of the object in its other position were NOT used: \(why). " +
                                          "The model is from the first \(model.poses.count) pictures only"])
            out.trouble = (known.count > 1 ? alikeSides(model, groups[0]) : nil)
                ?? ("the circles could not be joined: too few marks on the object that all circles can see - \(TwoSetRebuild.addMarks)", false)
            return out
        }
        var parts: [Part] = []
        for (index, files) in groups.enumerated() {
            if let done = alone[index] { parts.append(done); continue }
            show("rebuilding position \(index + 1) of \(groups.count) alone (\(files.count) pictures)...")
            // Only for its outline, so a coarse one is enough.
            do { parts.append(try rebuild("rebuilt-position-\(index + 1)", files, detail: .reduced)) }
            catch { return try fallBack("position \(index + 1) could not be rebuilt alone (\(error))") }
            guard parts[index].poses.count >= TwoSetRebuild.smallestSet else {
                return try fallBack("only \(parts[index].poses.count) pictures of position \(index + 1) fit together")
            }
        }

        // Shiny or one-colour objects have no pattern to join by, but they do
        // have a shape. A result that does not hold together is refused.
        func byShape(_ why: String) throws -> Output {
            guard cutBelowMM == nil else { return try fallBack(why) }
            show("  \(why)")
            show("fitting the positions onto each other by their shape...")
            let standing = zip(parts, groups).map { part, files -> ShapeJoin.Part in
                let turn = Upright.first(ups(part, files)).map { Upright.turn($0.up) } ?? { $0 }
                let poses = part.poses.sorted { $0.key < $1.key }.map { CameraPose(position: turn($0.value.position), axes: $0.value.axes.map(turn)) }
                return ShapeJoin.Part(mesh: Mesh(vertices: part.mesh.vertices.map(turn), triangles: part.mesh.triangles), poses: poses)
            }
            let result: ShapeJoin.Output
            do { result = try ShapeJoin.join(standing) } catch { return try fallBack("\(why); by shape: \(error)") }
            var all = Part(mesh: result.mesh, poses: [:], gravity: [:])
            for (index, part) in parts.enumerated() {
                all.gravity.merge(part.gravity) { a, _ in a }
                for (name, pose) in zip(part.poses.keys.sorted(), standing[index].poses) {
                    let fit = result.fits[index]
                    all.poses[name] = CameraPose(position: fit.apply(pose.position), axes: pose.axes.map(fit.turn))
                }
            }
            return upright(all, notes: ["\(groups.count) positions of the object were joined by their shape, because the pictures could not be joined by the pattern on it: " +
                                        "\(all.poses.count) of \(names.count) pictures used",
                                        String(format: "where two circles saw the same place they lie %.1f%% of the longest side apart (nine tenths of it: under %.1f%%)",
                                               result.apart.middle * 100, result.apart.most * 100)])
        }

        show("hiding the background and rebuilding all together...")
        var outlines: [String: Photogrammetry.Outline] = [:]
        for (index, part) in parts.enumerated() {
            var mesh = part.mesh
            mesh.convertYUpToZUp()
            if index == 0, let cutBelowMM {
                (mesh, _) = MeshCleanup.mergeDuplicateVertices(mesh, distance: MeshChecker.Options().mergeDistance)
                do { mesh = try PlaneCut.removeBelow(cutBelowMM / mmPerUnit, in: mesh).mesh }
                catch { return try fallBack("the stand could not be cut off their outline: \(error)") }
            }
            let outline = TwoSetRebuild.outlineMesh(mesh)
            for (name, pose) in part.poses {
                outlines[name] = .init(mesh: outline, pose: CameraPose(position: Mesh.yUpToZUp(pose.position),
                                                                       axes: pose.axes.map(Mesh.yUpToZUp)))
            }
        }
        let joined: Part
        do { joined = try rebuild("rebuilt-joined", pictures.filter { outlines[$0.lastPathComponent] != nil }, outlines: outlines) }
        catch { return try byShape("the joined rebuild failed (\(error))") }
        let fits = parts.map { TwoSetRebuild.check(joined: joined.poses, alone: $0.poses) }
        guard let back = fits[0], !fits.contains(where: { $0 == nil }) else {
            return try byShape("the positions could not be matched on the object")
        }

        // Back into the first position's frame and size.
        var part = Part(mesh: joined.mesh, poses: [:], gravity: joined.gravity)
        part.mesh.vertices = part.mesh.vertices.map(back.apply)
        for (name, pose) in joined.poses {
            part.poses[name] = CameraPose(position: back.apply(pose.position), axes: pose.axes.map(back.turn))
        }
        var out = upright(part, notes: ["\(groups.count) positions of the object were joined after hiding the background: " +
                                        "\(joined.poses.count) of \(names.count) pictures used"])
        if cutBelowMM != nil {
            out.withoutStand = true
            out.notes.append("the stand was hidden in the pictures, so no cut was needed")
        }
        return out
    }

    /// Every list the app wrote next to the pictures.
    private static func lists(for pictures: [URL]) -> [(list: CircleList, names: [String: Int])] {
        guard let folder = pictures.first?.deletingLastPathComponent() else { return [] }
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(CircleList.fileName) && !$0.hasPrefix(".") }.sorted()
        return files.compactMap { file in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(file)),
                  let list = try? JSONDecoder().decode(CircleList.self, from: data) else { return nil }
            return (list, list.names(listFile: file, pictures: pictures.map(\.lastPathComponent)))
        }
    }

    /// The pictures of each position, standing first. Empty when the lists
    /// do not cover every picture (older scans), or a position has too few.
    private static func positions(of pictures: [URL]) -> [[URL]] {
        var position: [String: Int] = [:]
        for (list, names) in lists(for: pictures) {
            for (name, i) in names { position[name] = CircleList.position(of: list.circles[i]) }
        }
        guard position.count == pictures.count else { return [] }
        let groups = Dictionary(grouping: pictures) { position[$0.lastPathComponent]! }
        return groups.sorted { $0.key < $1.key }.map(\.value).filter { $0.count >= TwoSetRebuild.smallestSet }
    }

    private static func madeGravity(of pictures: [URL]) -> [String: Vec3] {
        var all: [String: Vec3] = [:]
        for (list, names) in lists(for: pictures) {
            guard let gravity = list.gravity, gravity.count == list.circles.count else { continue }
            for (name, i) in names where gravity[i].count == 3 { all[name] = Vec3(gravity[i][0], gravity[i][1], gravity[i][2]) }
        }
        return all
    }
}
