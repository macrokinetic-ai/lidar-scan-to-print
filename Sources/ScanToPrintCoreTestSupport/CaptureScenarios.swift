// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// The capture-folder and pass-order checks, shared by `selftest` and the
/// XCTest target. Each returned line is one check: what it is, and if it held.
public enum CaptureScenarios {
    public typealias Result = (name: String, passed: Bool)

    public static func folders() throws -> [Result] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let folders = CaptureFolders(projectURL: root)
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func write(_ text: String, _ name: String, to folder: URL) throws {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        func read(_ name: String) -> String? {
            try? String(contentsOf: folders.imagesURL.appendingPathComponent(name), encoding: .utf8)
        }
        func list(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

        // A project from before this change: its picture has Apple's own name.
        try fm.createDirectory(at: folders.imagesURL, withIntermediateDirectories: true)
        try write("old", "IMG_0001.HEIC", to: folders.imagesURL)

        let first = try folders.makeSession()
        check("a new session's folders exist and are empty",
              fm.fileExists(atPath: first.imagesURL.path) && fm.fileExists(atPath: first.checkpointURL.path)
              && list(first.imagesURL).isEmpty && list(first.checkpointURL).isEmpty)
        try write("one", "IMG_0001.HEIC", to: first.imagesURL)
        try write("depth", "IMG_0001_depth.TIF", to: first.imagesURL)
        try write("gravity", "IMG_0001_gravity.TXT", to: first.imagesURL)
        try write("", "IMG_0002.HEIC", to: first.imagesURL)
        try write("x", ".IMG_0003.HEIC", to: first.imagesURL)
        try write("apple", "session.data", to: first.checkpointURL)
        check("a running session's pictures are not counted yet", folders.pictureCount == 1)
        check("only the finished picture is counted as moved", try folders.importPictures(from: first) == 1)
        check("companion files keep their picture's name",
              read("scan-001-IMG_0001_depth.TIF") == "depth" && read("scan-001-IMG_0001_gravity.TXT") == "gravity")
        check("Images holds the pictures and companions, nothing else",
              list(folders.imagesURL) == ["IMG_0001.HEIC", "scan-001-IMG_0001.HEIC",
                                          "scan-001-IMG_0001_depth.TIF", "scan-001-IMG_0001_gravity.TXT"])
        check("an empty file stays where it was", list(first.imagesURL).contains("IMG_0002.HEIC"))

        // Continue: the same Apple file names again.
        let second = try folders.makeSession()
        check("a continued scan gets other, empty folders",
              second != first && list(second.imagesURL).isEmpty && list(second.checkpointURL).isEmpty)
        try write("two", "IMG_0001.HEIC", to: second.imagesURL)
        // This session is interrupted; the next start finds its picture.
        check("an interrupted session's picture is recovered", try folders.importLeftovers() == 1)
        check("importing again moves nothing", try folders.importLeftovers() == 0)
        check("no earlier picture was overwritten",
              read("IMG_0001.HEIC") == "old" && read("scan-001-IMG_0001.HEIC") == "one"
              && read("scan-002-IMG_0001.HEIC") == "two" && folders.pictureCount == 3)

        // If a name is somehow taken: keep both, report it, move the rest.
        try write("late", "IMG_0001.HEIC", to: second.imagesURL)
        try write("next", "IMG_0002.HEIC", to: second.imagesURL)
        var threw = false
        do { try folders.importPictures(from: second) } catch { threw = true }
        check("a taken name is reported and never replaced",
              threw && read("scan-002-IMG_0001.HEIC") == "two" && list(second.imagesURL) == ["IMG_0001.HEIC"])
        check("the other pictures still arrive", read("scan-002-IMG_0002.HEIC") == "next")

        // Even with the session folders gone, a used number is not reused.
        try fm.removeItem(at: folders.sessionsURL)
        check("a prefix used in Images is not used again", try folders.makeSession().name == "scan-003")
        return results
    }

    /// "Cannot turn it over": two passes are enough, everything else is not eased.
    public static func skippedBottom() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func stats(_ passes: Int, skipped: Bool, pictures: Int = 80, blurred: Double = 0.05,
                   dark: Double = 0.02) -> EnoughToPrint.CaptureStats {
            .init(passesCompleted: passes, usableImageCount: pictures, blurredShare: blurred,
                  lowLightShare: dark, bottomCaptured: !skipped && passes >= 3,
                  bottomSkippedOnPurpose: skipped, lowAngleImageCount: skipped ? 0 : nil)
        }
        func ring(_ wedge: Double) -> CoverageCheck.Report {
            CoverageCheck.evaluate(stride(from: 0.0, to: wedge, by: 10).flatMap { azimuth in
                [15.0, 40.0].map { .init(azimuthDeg: azimuth, elevationDeg: $0) }
            })
        }
        let closed = MeshChecker.check(SyntheticMeshes.closedBox(), longestMM: 60)
        let open = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60)

        let skipped = EnoughToPrint.decide(capture: stats(2, skipped: true), coverage: ring(360), mesh: closed)
        check("skipped bottom, 2 passes, nothing from below: enough", skipped.enough)
        check("the answer still says the bottom was not scanned",
              skipped.checks.contains { $0.name == "bottom" && $0.reason.contains("not scanned") })
        check("skipped bottom, 1 pass: not enough",
              !EnoughToPrint.decide(capture: stats(1, skipped: true), mesh: closed).enough)
        check("not skipped, 2 passes: not enough, asks for 3",
              EnoughToPrint.decide(capture: stats(2, skipped: false), mesh: closed).failedChecks
                .contains { $0.name == "scan passes" && $0.threshold == 3 })
        check("not skipped, 3 passes: enough",
              EnoughToPrint.decide(capture: stats(3, skipped: false), mesh: closed).enough)
        check("not skipped, nothing from below: not enough",
              !EnoughToPrint.decide(capture: stats(3, skipped: false), coverage: ring(360), mesh: closed).enough)
        // Skipping the bottom eases nothing else.
        check("skipped: too few pictures still fails", !EnoughToPrint.decide(capture: stats(2, skipped: true, pictures: 12), mesh: nil).enough)
        check("skipped: blur still fails", !EnoughToPrint.decide(capture: stats(2, skipped: true, blurred: 0.6), mesh: nil).enough)
        check("skipped: darkness still fails", !EnoughToPrint.decide(capture: stats(2, skipped: true, dark: 0.6), mesh: nil).enough)
        check("skipped: a side never seen still fails", !EnoughToPrint.decide(capture: stats(2, skipped: true), coverage: ring(250), mesh: closed).enough)
        check("skipped: an open mesh still fails", !EnoughToPrint.decide(capture: stats(2, skipped: true), mesh: open).enough)
        return results
    }

    /// The same choice on the Mac: what `scan2print build` reports.
    public static func skippedBottomOnMac() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func report(_ mesh: Mesh, seen: Double = 360, skipped: Bool, closeBottom: Bool = false) -> ScanCheckReport {
            let cameras = stride(from: 0.0, to: seen, by: 10).map {
                CoverageCheck.CameraSample(azimuthDeg: $0, elevationDeg: 15)
            }
            var options = MeshChecker.Options()
            options.closeBottom = closeBottom
            var report = MeshChecker.check(mesh, longestMM: 60, options: options)
            report.apply(coverage: CoverageCheck.evaluate(cameras, bottomSkippedOnPurpose: skipped),
                         bottomSkippedOnPurpose: skipped)
            return report
        }
        let closed = SyntheticMeshes.closedBox(), open = SyntheticMeshes.boxMissingBottom()

        let asToday = report(closed, skipped: false)
        check("without the choice, nothing from below still fails",
              asToday.status == .fail && asToday.reasons.contains { $0.contains("pictures from below") })
        let skipped = report(closed, skipped: true)
        check("with the choice it passes", skipped.status == .pass)
        check("the report says not scanned, and made up by the app",
              skipped.reasons.contains { $0.contains("NOT scanned") && $0.contains("made up by the app, not measured") })
        check("the report never claims the under side was seen",
              !skipped.formatted().contains("the under side were really seen"))
        check("a side never seen still fails", report(closed, seen: 250, skipped: true).status == .fail)
        let hole = report(open, skipped: true)
        check("an open bottom is not closed by itself: it fails and names --close-bottom",
              hole.status == .fail && hole.closedPlaces.isEmpty
              && hole.reasons.contains { $0.contains("--close-bottom") })
        let capped = report(open, skipped: true, closeBottom: true)
        check("--close-bottom closes it, listed as closed by the tool and as made up",
              capped.status == .pass && capped.closedPlaces.map(\.side) == ["the bottom"]
              && capped.formatted().contains("closed by tool")
              && capped.reasons.contains { $0.contains("made up by the app") })
        return results
    }

    public static func passes() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func first(_ done: Set<ScanPass>, skipped: Bool = false) -> ScanPass {
            .first(done: done, bottomSkippedOnPurpose: skipped)
        }
        func next(_ pass: ScanPass, _ done: Set<ScanPass>, skipped: Bool = false) -> ScanPass? {
            pass.next(done: done, bottomSkippedOnPurpose: skipped)
        }
        check("a new scan starts at circle 1", first([]) == .around)
        check("a continued scan starts at the missing circle",
              first([.around]) == .oneSide && first([.around, .oneSide]) == .otherSide)
        check("a circle left unfinished in the middle is asked for first",
              first([.oneSide, .otherSide]) == .around && first([.around, .otherSide]) == .oneSide)
        check("a complete scan gets one extra circle", first([.around, .oneSide, .otherSide]) == .extra)
        check("an object that cannot lie down gets a higher circle, then an extra one",
              first([.around], skipped: true) == .higher && first([.around, .higher], skipped: true) == .extra)
        check("a full scan is standing, one side, other side, finish",
              next(.around, [.around]) == .oneSide && next(.oneSide, [.around, .oneSide]) == .otherSide
              && next(.otherSide, [.around, .oneSide, .otherSide]) == nil)
        check("moving on from an unfinished circle still goes forward",
              next(.around, []) == .oneSide && next(.oneSide, []) == .otherSide && next(.otherSide, []) == nil)
        check("a circle already done is not asked for again",
              next(.around, [.around, .oneSide]) == .otherSide && next(.around, [.around, .oneSide, .otherSide]) == nil)
        check("cannot lie down: standing, higher, finish", next(.around, [.around], skipped: true) == .higher
              && next(.higher, [.around, .higher], skipped: true) == nil)
        check("one side but not the other: that is the whole scan",
              ScanPass.plan(done: [.around, .oneSide], bottomSkippedOnPurpose: true) == [.around, .oneSide]
              && first([.around, .oneSide], skipped: true) == .extra)
        check("an extra circle in a complete scan finishes", next(.extra, [.around, .oneSide, .otherSide]) == nil)
        check("only both sides, or upside down, show the bottom", ScanPass.sawBottom([.oneSide, .otherSide])
              && ScanPass.sawBottom([.flipped]) && !ScanPass.sawBottom([.around, .higher, .oneSide]))
        check("an old finished scan stays finished", first([.around, .higher, .flipped]) == .extra
              && next(.extra, [.around, .higher, .flipped]) == nil)
        check("an old scan with two standing circles goes on lying down", first([.around, .higher]) == .oneSide)
        check("old projects keep their count", ScanPass.fromOldCount(0).isEmpty
              && ScanPass.fromOldCount(2) == [.around, .higher] && ScanPass.fromOldCount(3).count == 3)
        return results
    }

    /// The first real scan (Benny's Test001, 24 Dec 2026), session 2: where
    /// the 35 pictures were taken, solved on the Mac. Angles only.
    static let realScan: [(azimuth: Double, elevation: Double)] = Array(zip(
        [94, 83, 71, 59, 47, 35, 23, 12, 4, 5, 6, 32, 95, 113, 109, 340, 322, 324, 320, 320, 308, 294, 281,
         268, 256, 241, 227, 202, 179, 160, 147, 135, 131, 104, 112],
        [25, 27, 30, 32, 32, 31, 30, 37, 49, 59, 70, 80, 80, 71, 61, 76, 67, 56, 46, 36, 34, 33, 34,
         32, 35, 38, 39, 43, 39, 34, 32, 29, 14, 30, 38])).map { (Double($0.0), Double($0.1)) }

    public static func circle() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func ring(_ step: Double, height: Double = 30, from: Double = 0, to: Double = 360) -> CircleProgress {
            var p = CircleProgress(pass: .around)
            for a in stride(from: from, to: to, by: step) { p.addPicture(azimuthDeg: a, elevationDeg: height) }
            return p
        }
        check("nothing photographed = 0%", CircleProgress(pass: .around).percent == 0)
        check("a picture every 15 degrees = 100%", ring(15).percent == 100 && ring(15).isComplete)
        check("half a circle is about half", (50...58).contains(ring(15, to: 180).percent))
        check("the same spot again adds nothing", ring(0.05, to: 1).percent == ring(2, to: 1).percent)
        check("a wrong height does not count", ring(15, height: 5).percent == 0 && ring(15, height: -20).percent == 0)
        check("angles below 0 and over 360 are the same circle",
              ring(15, from: -360, to: 0).isComplete && ring(15, from: 720, to: 1080).isComplete)

        // A finished circle must satisfy the print check's own bar (60).
        var worst = 0.0
        var seed: UInt64 = 7
        for _ in 0..<200 {
            var p = CircleProgress(pass: .around), taken: [CoverageCheck.CameraSample] = []
            while !p.isComplete {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let a = Double(seed >> 33).truncatingRemainder(dividingBy: 3600) / 10
                p.addPicture(azimuthDeg: a, elevationDeg: 30)
                taken.append(.init(azimuthDeg: a, elevationDeg: 30))
            }
            worst = max(worst, CoverageCheck.evaluate(taken).walkGapDeg)
        }
        check("a finished circle never has a gap over 45 degrees (worst \(Int(worst)))", worst <= 45.01)

        let half = ring(15, to: 180)   // covered 0...180, missing the rest
        check("standing at a missing part = no turn", half.turnToNearestMissing(fromAzimuthDeg: 270) == 0)
        check("the way to the nearest missing part: right", (half.turnToNearestMissing(fromAzimuthDeg: 160) ?? 0) > 0)
        check("the way to the nearest missing part: left", (half.turnToNearestMissing(fromAzimuthDeg: 20) ?? 0) < 0)
        check("nothing missing = no way to point", ring(15).turnToNearestMissing(fromAzimuthDeg: 5) == nil)

        var higher = CircleProgress(pass: .higher, firstCircleHeight: 38)
        check("circle 2 must be higher than circle 1", !higher.addPicture(azimuthDeg: 0, elevationDeg: 40)
              && higher.addPicture(azimuthDeg: 0, elevationDeg: 55))
        check("circle 2 is never out of reach", CircleProgress(pass: .higher, firstCircleHeight: 50).heights.lowerBound <= 55)

        var real = CircleProgress(pass: .around)
        for s in realScan { real.addPicture(azimuthDeg: s.azimuth, elevationDeg: s.elevation) }
        check("the real scan: nearly round, not finished (\(real.percent)%)", (75...99).contains(real.percent))
        return results
    }

    /// A rebuild removes its own temporary folder and never another one.
    public static func engineTemp() -> [Result] {
        let old = "FA8864D6-A9A2-4079-A402-76082D7DAA80", new = "E112B3D7-8CF1-47BD-8FB7-BCF4FFF8B0D2"
        let other = "4D24CF3C-4497-4CCE-ACB6-3889321BF94E"
        return [
            ("the one new folder is ours", EngineTemp.ours(before: [old], after: [old, new]) == new),
            ("an older folder is left alone", EngineTemp.ours(before: [old], after: [old]) == nil),
            ("two new folders: neither is removed", EngineTemp.ours(before: [old], after: [old, new, other]) == nil),
            ("a folder with another kind of name is left alone",
             EngineTemp.ours(before: [], after: ["Checkpoints"]) == nil),
        ]
    }

    /// A walk whose object is NOT where the phone points: the motion sensor
    /// is wrong then, the positions in the pictures are right.
    public static func realPlaces() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        func angle(_ a: Double, _ b: Double) -> Double { abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180) }
        let object = Vec3(0.3, -0.4, -0.2), compass = 77.0
        func picture(_ azimuth: Double, wobble: Double, read: Bool = true) -> PicturePlaces.Picture {
            let a = azimuth * .pi / 180, e = 30.0 * .pi / 180
            let out = Vec3(cos(e) * cos(a), sin(e), -cos(e) * sin(a))
            let b = a + wobble * .pi / 180
            let look = Vec3(cos(e) * cos(b), sin(e), -cos(e) * sin(b)) * -1
            return .init(looked: (azimuth + wobble + compass, 30), position: read ? object + out * 0.35 : nil,
                         direction: read ? look : nil)
        }
        let angles = stride(from: 0.0, to: 300, by: 12).map { $0 }
        let walk = angles.enumerated().map { picture($1, wobble: $0 % 2 == 0 ? 9 : -9) }
        let places = PicturePlaces.places(walk)
        let worst = zip(places, angles).map { max(angle($0.azimuthDeg, $1 + compass), abs($0.elevationDeg - 30)) }.max() ?? 99
        check("real places are right where the sensor is 9 degrees off (worst \(worst))", worst < 2)
        check("too few pictures: the sensor counts", PicturePlaces.places(Array(walk.prefix(3))).map(\.azimuthDeg)
              == walk.prefix(3).map { $0.looked!.azimuthDeg })
        check("no positions in the files: the sensor counts",
              PicturePlaces.places(angles.map { picture($0, wobble: 0, read: false) }).count == angles.count)
        var one = walk; one[5].position = nil
        check("a picture not read yet keeps its sensor place", PicturePlaces.places(one).count == walk.count)
        check("standing still says nothing about the middle",
              PicturePlaces.centre((0..<9).map { _ in (position: Vec3(0, 0, 1), direction: Vec3(0, 0, -1)) }) == nil)
        // A header from the first real scan.
        let header = PicturePlaces.read(position: [0.224396, -0.01432, -0.053545], rotation: [
            0.55902, 0.434504, -0.706189, 0.016395, -0.857324, -0.514516, -0.828992, 0.276046, -0.486385])
        check("a real header: the phone looks down and at the object",
              header.map { $0.direction.distance(to: Vec3(-0.706189, -0.514516, -0.486385)) < 1e-9 } ?? false)
        check("a broken header is not used", PicturePlaces.read(position: [0, 0, 0], rotation: [1, 2, 3]) == nil)
        var p = CircleProgress(pass: .around)
        p.addPicture(azimuthDeg: 100, elevationDeg: 30)
        p.replace(with: [(200, 30)])
        check("the estimate is replaced, not added to", !p.isCovered(azimuthDeg: 100) && p.isCovered(azimuthDeg: 200))
        return results
    }

    public static func hints() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        var p = CircleProgress(pass: .around)
        for a in stride(from: 0.0, to: 180, by: 15) { p.addPicture(azimuthDeg: a, elevationDeg: 30) }
        func hint(_ s: ScanHint.Signals = .init(), az: Double? = 270, el: Double? = 30, stuck: Double = 0, noPicture: Double = 0) -> ScanHint {
            .now(signals: s, progress: p, azimuthDeg: az, elevationDeg: el, secondsSinceProgress: stuck, secondsSincePicture: noPicture)
        }
        check("all good = keep going", hint() == .keepGoing)
        check("out of view wins over everything", hint(.init(tooFast: true, tooDark: true, notInView: true)) == .pointAtObject)
        check("too fast / close / far / dark", hint(.init(tooFast: true)) == .slower && hint(.init(tooClose: true), noPicture: 6) == .further
              && hint(.init(tooFar: true), noPicture: 6) == .closer && hint(.init(tooDark: true)) == .moreLight)
        check("the distance is no problem while pictures come", hint(.init(tooClose: true), noPicture: 3) == .keepGoing)
        check("height and direction come before the distance", hint(.init(tooClose: true), el: 65, noPicture: 9) == .lower
              && hint(.init(tooClose: true), az: 160, noPicture: 9) == .goRight)
        check("\"not detected\" alone hides nothing", hint(.init(notDetected: true)) == .keepGoing && hint(.init(notDetected: true), el: 65) == .lower)
        check("not detected and looking up = point at it", hint(.init(notDetected: true), el: -5) == .pointAtObject)
        check("too high and too low", hint(el: 65) == .lower && hint(el: -5) == .higher)
        check("lying down: lower is allowed", CircleProgress(pass: .oneSide).heights.contains(8) && !p.heights.contains(8))
        check("the way stays the same until the other is much shorter",
              p.turnToNearestMissing(fromAzimuthDeg: 110, before: -1).map { $0 < 0 } ?? false
              && p.turnToNearestMissing(fromAzimuthDeg: 160, before: -1).map { $0 > 0 } ?? false)
        // Both side circles at one height: does the under side pass the check?
        func below(_ height: Double) -> Bool {
            let e = height * .pi / 180
            let places = [1.0, -1].flatMap { side in (0..<24).map { i -> Vec3 in
                let a = Double(i) * .pi / 12
                return Vec3(side * sin(e), cos(e) * sin(a), -cos(e) * cos(a))
            } }
            let low = CoverageCheck.samples(positions: places, centre: .zero).filter { $0.elevationDeg <= CoverageCheck.lowBandMaxElevation }
            let around = low.map { ($0.azimuthDeg + 360).truncatingRemainder(dividingBy: 360) }.sorted()
            let gaps = zip(around, around.dropFirst() + [around[0] + 360]).map { $1 - $0 }
            return low.count >= CoverageCheck.minLowAngleCount && gaps.max()! <= CoverageCheck.maxLowGapDeg
        }
        check("lying down: as high as allowed still shows the bottom", below(CircleProgress(pass: .oneSide).heights.upperBound) && !below(60))
        check("this side is done: point the way", hint(az: 160) == .goRight && hint(az: 20) == .goLeft)
        check("stuck at a missing part = hold still", hint(stuck: 9) == .holdStill)
        check("no motion data: no made-up direction", hint(az: nil, el: nil, stuck: 9) == .keepGoing)

        func shoot(_ s: ScanHint.Signals = .init(), az: Double? = 270, el: Double? = 30, since: Double = 2) -> Bool {
            ScanHint.shouldTakePicture(signals: s, progress: p, azimuthDeg: az, elevationDeg: el, secondsSincePicture: since)
        }
        check("own shutter at a missing part", shoot())
        check("own shutter although close or not detected", shoot(.init(tooClose: true)) && shoot(.init(notDetected: true)))
        check("no own shutter: done part, bad picture, wrong height, too soon, no motion data",
              !shoot(az: 90) && !shoot(.init(tooFast: true)) && !shoot(el: 80) && !shoot(since: 1) && !shoot(az: nil))
        return results
    }

    /// The same walk as in the second real scan. With the rules it was made
    /// with, "point back at the object" stood there for all of circles 1 and
    /// 3, and circle 2 left the phone too high for 55 s without a word.
    public static func realHints() -> [Result] {
        let circles = ReplayScenarios.replay()
        guard circles.count == 3 else { return [("replay: three circles", false)] }
        return [("replay: no false \"point back at the object\"", circles.allSatisfy { $0.shown[.pointAtObject, default: 0] < 6 }),
                ("replay: too high is said soon", circles.allSatisfy { $0.tooHighUntold < 0.4 * $0.tooHigh + 3 }),
                ("replay: \"step back\" is rare", circles.allSatisfy { $0.shown[.further, default: 0] < 0.15 * $0.seconds })]
    }

    /// Plays a recorded sequence (0.15 s per step, as the app looks) through
    /// the filter; returns each change on the screen and when it came.
    static func play(_ parts: [(ScanHint, Double)]) -> [(hint: ScanHint, at: Double)] {
        var filter = HintFilter(), changes: [(ScanHint, Double)] = [], now = 0.0, before = ScanHint.keepGoing
        for (hint, seconds) in parts {
            for _ in 0..<Int((seconds / 0.15).rounded()) {
                let shown = filter.update(hint, at: now)
                if shown != before { changes.append((shown, now)); before = shown }
                now += 0.15
            }
        }
        return changes
    }

    public static func steadyHints() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        let flipping = play((0..<20).flatMap { _ in [(ScanHint.closer, 0.45), (.further, 0.45)] })
        check("near/far flipping shows nothing", flipping.isEmpty)
        check("a short dark moment shows nothing", play([(.keepGoing, 3), (.moreLight, 0.6), (.keepGoing, 3)]).isEmpty)
        let dark = play([(.keepGoing, 3), (.moreLight, 1.2), (.keepGoing, 6)])
        check("a lasting cause shows once, then goes", dark.map(\.hint) == [.moreLight, .keepGoing])
        check("and it stays long enough to read", dark.count == 2 && dark[1].at - dark[0].at >= HintFilter.staysFor - 0.01)
        check("the right distance is said after a step", play([(.closer, 3), (.keepGoing, 6)]).map(\.hint)
              == [.closer, .distanceGood, .keepGoing])
        let long = play([(.keepGoing, 5), (.holdStill, 38), (.keepGoing, 5)])
        check("a long wait keeps one message", long.map(\.hint) == [.holdStill, .keepGoing])
        let wild = play((0..<60).map { [(ScanHint.goLeft, 1.0), (.slower, 1.0), (.goRight, 1.0)][$0 % 3] })
        check("never two changes within the reading time",
              zip(wild, wild.dropFirst()).allSatisfy { $1.at - $0.at >= HintFilter.staysFor - 0.01 })
        return results
    }

    /// Brightness of the 46 pictures of the first real scan, session 1, and
    /// when each was taken (seconds). Benny had the room's main light on.
    static let realLight: [(t: Double, brightness: Double)] = Array(zip(
        [12, 22, 28, 31, 36, 41, 43, 48, 51, 55, 58, 61, 80, 82, 84, 86, 89, 91, 96, 101, 104, 115, 119, 130, 132,
         133, 135, 136, 139, 141, 143, 148, 149, 152, 154, 165, 167, 173, 176, 180, 198, 200, 202, 204, 216, 218],
        [3.0, 3.06, 3.09, 3.28, 3.21, 3.1, 2.58, 2.92, 2.85, 3.06, 2.95, 3.05, 3.42, 3.3, 3.24, 3.31, 3.08, 2.93,
         3.13, 3.11, 2.91, 3.12, 3.37, 3.23, 2.73, 2.77, 2.68, 2.43, 2.26, 3.26, 2.61, 3.14, 3.57, 3.35, 3.06,
         2.29, 1.42, 1.78, 2.65, 2.74, 3.29, 3.33, 3.41, 3.28, 3.06, 2.94])).map { (Double($0.0), $0.1) }

    public static func light() -> [Result] {
        var results: [Result] = []
        func check(_ name: String, _ passed: Bool) { results.append((name, passed)) }
        /// Seconds of the play during which it was judged dark.
        func dark(_ pictures: [(t: Double, brightness: Double)], until: Double, low: (Double) -> Bool,
                  tooDark: (Double) -> Bool = { _ in false }) -> Double {
            var judge = LightJudge(), left = pictures[...], total = 0.0
            for now in stride(from: 0.0, to: until, by: 0.15) {
                while let p = left.first, p.t <= now { judge.addPicture(brightness: p.brightness, at: p.t); left.removeFirst() }
                if judge.isDark(low: low(now), tooDark: tooDark(now), at: now) { total += 0.15 }
            }
            return total
        }
        check("the first real scan is never called dark, even if Apple warns all the time",
              dark(realLight, until: 218, low: { _ in true }) == 0)
        let night = stride(from: 0.0, to: 30, by: 2).map { (t: $0, brightness: -1.0) }
        check("a really dark room is called dark after 4 seconds", (25...27).contains(dark(night, until: 30, low: { _ in true })))
        check("a short shadow is not", dark(night, until: 30, low: { $0 > 10 && $0 < 13 }) == 0)
        check("dark pictures without Apple's warning are not", dark(night, until: 30, low: { _ in false }) == 0)
        check("too dark for any picture counts", dark([], until: 20, low: { _ in false }, tooDark: { _ in true }) > 10)
        check("one dark picture is not enough",
              dark([(0, 3), (2, 3), (4, -2), (6, 3), (8, 3)], until: 10, low: { _ in true }) == 0)
        return results
    }

    public static func log() throws -> [Result] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scanlog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        do {
            let log = ScanLog(projectURL: folder, name: "scan-001", now: t0)
            log.add("button", detail: "torch \"on\"\nline 2", at: t0.addingTimeInterval(1.5))
            log.add("picture", numbers: ["percent": 12], at: t0.addingTimeInterval(2))
        }
        _ = ScanLog(projectURL: folder, name: "scan-001", now: t0)
        let events = ScanLog.read(folder.appendingPathComponent("Logs/scan-001.jsonl"))
        let blocked = ScanLog(projectURL: URL(fileURLWithPath: "/dev/null/x"), name: "scan-001", now: t0)
        blocked.add("still fine")
        return [("every event is one line, in order", events.map(\.kind) == ["log started", "button", "picture", "log started"]),
                ("text and numbers come back", events[1].detail == "torch \"on\"\nline 2" && events[1].t == 1.5
                    && events[2].numbers?["percent"] == 12),
                ("a log that cannot be written does not stop the scan", ScanLog.read(blocked.url).isEmpty)]
    }
}
