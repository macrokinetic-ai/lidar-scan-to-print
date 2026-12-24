// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
//
// Runs every ScanToPrintCore rule against synthetic good/bad meshes, with no
// Xcode, no XCTest, no Blender: `swift run selftest`. Mirrors
// Tests/ScanToPrintCoreTests/*.swift one-for-one (same cases, same
// expectations) so the two suites cannot quietly drift apart; the XCTest
// copies are the ones Xcode's Test navigator runs once Xcode is set up.
import Foundation
import ScanToPrintCore
import ScanToPrintCoreTestSupport
import ScanToPrintConnectors
import ScanToPrintTransfer

print("scan2print selftest (Command Line Tools, no Xcode needed)")
print(String(repeating: "=", count: 64))

if CommandLine.arguments.contains("--replay") {
    for circle in ReplayScenarios.replay() { print(circle.line) }
    exit(0)
}

runCase("closed box passes") { t in
    let report = MeshChecker.check(SyntheticMeshes.closedBox(), longestMM: 60.0)
    t.checkEqual(report.status, .pass, "status")
    t.checkEqual(report.boundaryEdges, 0, "boundary edges")
    t.checkEqual(report.nonManifoldEdges, 0, "non-manifold edges")
    if let d = report.dimensionsMM {
        t.checkClose(d.x, 60.0, accuracy: 0.001, "size x")
        t.checkClose(d.y, 40.0, accuracy: 0.001, "size y")
        t.checkClose(d.z, 20.0, accuracy: 0.001, "size z")
    } else {
        t.check(false, "dimensionsMM was nil")
    }
    t.checkClose(report.volumeMM3 ?? -1, 60.0 * 40.0 * 20.0, accuracy: 1.0, "volume")
}

runCase("closed sphere (stand-in for the Pony) passes") { t in
    let report = MeshChecker.check(SyntheticMeshes.closedSphere(radius: 0.0375), longestMM: 75.0)
    t.checkEqual(report.status, .pass, "status: \(report.reasons.joined(separator: "; "))")
    t.checkEqual(report.boundaryEdges, 0, "boundary edges")
    t.checkEqual(report.nonManifoldEdges, 0, "non-manifold edges")
}

runCase("missing bottom fails and names the bottom") { t in
    let report = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60.0)
    t.checkEqual(report.status, .fail, "status")
    t.check(report.boundaryEdges > 0, "boundary edges > 0")
    t.check(report.boundarySides.contains("the bottom"), "boundarySides contains 'the bottom', got \(report.boundarySides)")
    t.check(report.reasons.contains { $0.contains("the bottom") }, "a reason names 'the bottom'")
}

runCase("missing side (not bottom) fails and names that side") { t in
    var box = SyntheticMeshes.closedBox()
    let maxX = box.vertices.map(\.x).max()!
    box.triangles.removeAll { tri in
        [tri.a, tri.b, tri.c].allSatisfy { abs(box.vertices[$0].x - maxX) < 1e-9 }
    }
    let report = MeshChecker.check(box, longestMM: 60.0)
    t.checkEqual(report.status, .fail, "status")
    t.check(report.boundarySides.contains("the right side"), "boundarySides contains 'the right side', got \(report.boundarySides)")
}

runCase("non-manifold edge is detected") { t in
    let report = MeshChecker.check(SyntheticMeshes.boxWithNonManifoldEdge(), longestMM: 60.0)
    t.checkEqual(report.status, .fail, "status")
    t.check(report.nonManifoldEdges > 0, "non-manifold edges > 0")
}

runCase("point cloud is rejected") { t in
    let report = MeshChecker.check(SyntheticMeshes.pointCloud(), longestMM: 75.0)
    t.checkEqual(report.status, .error, "status")
    t.check(report.reasons.first?.contains("point cloud") ?? false, "reason mentions 'point cloud'")
}

runCase("close-bottom caps the hole and marks it amber") { t in
    var options = MeshChecker.Options()
    options.closeBottom = true
    let report = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60.0, options: options)
    t.checkEqual(report.status, .pass, "status: \(report.reasons.joined(separator: "; "))")
    t.checkEqual(report.closedPlaces.count, 1, "closed places count")
    t.checkEqual(report.closedPlaces.first?.side, "the bottom", "closed place side")
    t.check((report.closedPlaces.first?.addedFaceCount ?? 0) > 0, "closed place added faces")
}

runCase("close-bottom never closes a hole that is not the bottom") { t in
    var box = SyntheticMeshes.closedBox()
    let maxX = box.vertices.map(\.x).max()!
    box.triangles.removeAll { tri in
        [tri.a, tri.b, tri.c].allSatisfy { abs(box.vertices[$0].x - maxX) < 1e-9 }
    }
    var options = MeshChecker.Options()
    options.closeBottom = true
    let report = MeshChecker.check(box, longestMM: 60.0, options: options)
    t.checkEqual(report.status, .fail, "status (must still fail: this hole is on the right side, not the bottom)")
    t.checkEqual(report.closedPlaces.count, 0, "nothing silently closed")
}

runCase("reports the difference between the LiDAR size and the typed size") { t in
    let box = SyntheticMeshes.closedBox(sx: 0.074, sy: 0.04, sz: 0.02) // raw mesh says 74 mm
    let report = MeshChecker.check(box, longestMM: 75.0) // person typed 75 mm
    t.checkClose(report.longestSideMeasuredMM ?? -1, 74.0, accuracy: 0.01, "measured longest side")
    t.checkClose(report.sizeDifferenceMM ?? -1, 1.0, accuracy: 0.01, "size difference")
}

runCase("STL round-trip: binary STL bounding box matches the mesh") { t in
    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".stl")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var box = SyntheticMeshes.closedBox(sx: 60, sy: 40, sz: 20)
        box = MeshTopology.makeWindingConsistent(box)
        try STLIO.write(box, to: tmp.path)
        let (count, size) = try STLIO.readBoundingBox(path: tmp.path)
        t.checkEqual(count, box.triangles.count, "triangle count")
        t.checkClose(size.x, 60.0, accuracy: 1e-4, "stl size x")
        t.checkClose(size.y, 40.0, accuracy: 1e-4, "stl size y")
        t.checkClose(size.z, 20.0, accuracy: 1e-4, "stl size z")
    } catch {
        t.check(false, "threw \(error)")
    }
}

runCase("OBJ round-trip") { t in
    do {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let box = SyntheticMeshes.closedBox()
        try OBJIO.write(box, to: tmp.path)
        let loaded = try OBJIO.load(path: tmp.path)
        t.checkEqual(loaded.vertices.count, box.vertices.count, "vertex count")
        t.checkEqual(loaded.triangles.count, box.triangles.count, "triangle count")
    } catch {
        t.check(false, "threw \(error)")
    }
}

// "Enough to print" layer (Part C / app answer screen) ----------------------

runCase("enough-to-print: a clean capture with a clean mesh is enough") { t in
    let stats = EnoughToPrint.CaptureStats(passesCompleted: 3, usableImageCount: 80,
                                           blurredShare: 0.05, lowLightShare: 0.02,
                                           bottomCaptured: true)
    let mesh = MeshChecker.check(SyntheticMeshes.closedBox(), longestMM: 60.0)
    let answer = EnoughToPrint.decide(capture: stats, mesh: mesh)
    t.check(answer.enough, "enough: failed checks \(answer.failedChecks.map(\.reason))")
}

runCase("enough-to-print: too few pictures fails with the number and a reason") { t in
    let stats = EnoughToPrint.CaptureStats(passesCompleted: 3, usableImageCount: 12,
                                           blurredShare: 0.05, lowLightShare: 0.02,
                                           bottomCaptured: true)
    let answer = EnoughToPrint.decide(capture: stats, mesh: nil)
    t.check(!answer.enough, "not enough")
    let failed = answer.failedChecks
    t.checkEqual(failed.count, 1, "exactly one failed check")
    t.check(failed.first?.name == "usable pictures", "the right check failed: \(failed.map(\.name))")
    t.check(failed.first?.reason.contains("12") ?? false, "reason carries the number")
}

runCase("enough-to-print: blurred capture fails the blur check") { t in
    let stats = EnoughToPrint.CaptureStats(passesCompleted: 3, usableImageCount: 80,
                                           blurredShare: 0.6, lowLightShare: 0.02,
                                           bottomCaptured: true)
    let answer = EnoughToPrint.decide(capture: stats, mesh: nil)
    t.check(!answer.enough, "not enough")
    t.check(answer.failedChecks.contains { $0.name == "blur" && $0.reason.contains("slower") },
            "blur check failed with 'move slower' advice")
}

runCase("enough-to-print: open bottom in the mesh names the bottom") { t in
    let stats = EnoughToPrint.CaptureStats(passesCompleted: 3, usableImageCount: 80,
                                           blurredShare: 0.05, lowLightShare: 0.02,
                                           bottomCaptured: false)
    let mesh = MeshChecker.check(SyntheticMeshes.boxMissingBottom(), longestMM: 60.0)
    let answer = EnoughToPrint.decide(capture: stats, mesh: mesh)
    t.check(!answer.enough, "not enough")
    t.check(answer.missingSides.contains("the bottom"), "missingSides names the bottom: \(answer.missingSides)")
    t.check(answer.failedChecks.contains { $0.name == "bottom" }, "capture bottom check failed too")
}

runCase("enough-to-print: bottom skipped on purpose is allowed, but said") { t in
    let stats = EnoughToPrint.CaptureStats(passesCompleted: 3, usableImageCount: 80,
                                           blurredShare: 0.05, lowLightShare: 0.02,
                                           bottomCaptured: false, bottomSkippedOnPurpose: true)
    let answer = EnoughToPrint.decide(capture: stats, mesh: nil)
    t.check(answer.checks.first { $0.name == "bottom" }?.passed ?? false, "bottom check passes")
    t.check(answer.checks.first { $0.name == "bottom" }?.reason.contains("stay open") ?? false,
            "the reason says the bottom stays open")
}

// Coverage from camera positions (job 2, point 4) ---------------------------

func planSamples(dropWedge: ClosedRange<Double>? = nil, dropLow: Bool = false,
                 lowRings: Bool = true) -> [CoverageCheck.CameraSample] {
    var samples: [CoverageCheck.CameraSample] = []
    var rings: [(Double, Int)] = [(15, 28), (40, 28), (65, 20)]
    if lowRings { rings += [(-20, 24), (-45, 18)] }
    for (elevation, count) in rings {
        for i in 0..<count {
            let az = 360.0 * Double(i) / Double(count)
            if let wedge = dropWedge, wedge.contains(az) { continue }
            if dropLow && elevation < 0 { continue }
            samples.append(.init(azimuthDeg: az, elevationDeg: elevation))
        }
    }
    if !dropLow {
        for i in 0..<6 { samples.append(.init(azimuthDeg: 60.0 * Double(i), elevationDeg: -75)) }
    }
    return samples
}

runCase("coverage: the full low-ring plan passes") { t in
    let report = CoverageCheck.evaluate(planSamples())
    t.check(report.passed, "failures: \(report.failures)")
    t.check(report.lowAngleCount >= CoverageCheck.minLowAngleCount, "low count \(report.lowAngleCount)")
}

runCase("coverage: a 90-degree wedge never photographed fails, naming the side") { t in
    let report = CoverageCheck.evaluate(planSamples(dropWedge: 90...180))
    t.check(!report.passed, "must fail")
    t.check(report.failures.contains { $0.contains("one side was never photographed") },
            "names the missing side: \(report.failures)")
    t.check(report.walkGapDeg > 60, "walk gap \(report.walkGapDeg)")
}

runCase("coverage: nothing from below fails, pointing at the flip pass") { t in
    let report = CoverageCheck.evaluate(planSamples(dropLow: true, lowRings: false))
    t.check(!report.passed, "must fail")
    t.checkEqual(report.lowAngleCount, 0, "low count")
    t.check(report.failures.contains { $0.contains("pictures from below") }, "reason: \(report.failures)")
}

runCase("coverage: the OLD 6-shot bottom cluster is no longer enough") { t in
    // Job 1's good set: 6 pictures at -75 and nothing between -75 and +15
    // measurably bulged the bottom edge ~2 mm, so this must now fail.
    let report = CoverageCheck.evaluate(planSamples(lowRings: false))
    t.check(!report.passed, "must fail")
    t.check(report.failures.contains { $0.contains("only 6 pictures from below") },
            "reason carries the number: \(report.failures)")
}

runCase("enough-to-print: too few low-angle pictures fails that check") { t in
    let stats = EnoughToPrint.CaptureStats(passesCompleted: 3, usableImageCount: 80,
                                           blurredShare: 0.05, lowLightShare: 0.02,
                                           bottomCaptured: true, lowAngleImageCount: 6)
    let answer = EnoughToPrint.decide(capture: stats, mesh: nil)
    t.check(!answer.enough, "not enough")
    t.check(answer.failedChecks.contains { $0.name == "low-angle pictures" && $0.reason.contains("6") },
            "the low-angle check failed with the number: \(answer.failedChecks.map(\.reason))")
}

// Skins (Part D, testable without Xcode) -------------------------------------

runCase("skins: A, B and C all parse and pass the contrast test") { t in
    let skinsDir = URL(fileURLWithPath: #filePath) // Sources/selftest/main.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Skins")
    for file in ["A-cream-green.json", "B-white-orange.json", "C-charcoal-brass.json"] {
        do {
            let skin = try Skin.load(from: skinsDir.appendingPathComponent(file))
            let failures = skin.validationFailures()
            t.check(failures.isEmpty, "\(file): \(failures)")
        } catch {
            t.check(false, "\(file) failed to load: \(error)")
        }
    }
}

runCase("skins: low contrast and missing values are refused") { t in
    var bad = Skin(name: "Bad", colors: .init(background: "#FFFFFF", surface: "#FFFFFF",
                                              text: "#CCCCCC", accent: "#EEEEEE",
                                              accentText: "#FFFFFF"),
                   fontName: "system", cornerRadius: 12,
                   light: .init(directionDegrees: 0, warmth: 0.5), objectMaterial: "matte")
    t.check(!bad.validationFailures().isEmpty, "grey-on-white skin is refused")
    bad.colors.text = "not-a-colour"
    t.check(bad.validationFailures().contains { $0.contains("not-a-colour") }, "bad hex is named")
    let ratio = Skin.contrastRatio("#000000", "#FFFFFF")
    t.checkClose(ratio ?? 0, 21.0, accuracy: 0.1, "black on white is 21:1")
}

// Connector tests (Part E) -------------------------------------------------

func runAsyncCase(_ name: String, _ body: (MiniTest) async -> Void) async {
    let t = MiniTest(name)
    await body(t)
    allFailures[name] = t.failures
    allPassCounts[name] = t.passCount
    if t.failures.isEmpty {
        print("ok   \(name)  (\(t.passCount) checks)")
    } else {
        print("FAIL \(name)")
        for f in t.failures { print("       - \(f)") }
    }
}

func writeSample3MF() throws -> URL {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".3mf")
    var box = SyntheticMeshes.closedBox(sx: 60, sy: 40, sz: 20)
    box = MeshTopology.makeWindingConsistent(box)
    try ThreeMFIO.write(box, to: tmp.path)
    return tmp
}

await runAsyncCase("3MF writer produces a zip that /usr/bin/unzip accepts") { t in
    do {
        let file = try writeSample3MF()
        defer { try? FileManager.default.removeItem(at: file) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-t", file.path] // test archive integrity
        let pipe = Pipe()
        unzip.standardOutput = pipe; unzip.standardError = pipe
        try unzip.run(); unzip.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        t.checkEqual(unzip.terminationStatus, 0, "unzip -t exit status (output: \(output.prefix(300)))")
        t.check(output.contains("3D/3dmodel.model"), "archive lists 3D/3dmodel.model")
    } catch {
        t.check(false, "threw \(error)")
    }
}

await runAsyncCase("connector test kit: fake printer passes, and send() never prints") { t in
    do {
        let fake = FakePrinterConnector()
        let sample = try writeSample3MF()
        defer { try? FileManager.default.removeItem(at: sample) }
        let failures = await ConnectorTestKit.run(fake, sampleFile: sample)
        t.check(failures.isEmpty, "test kit failures: \(failures)")
        let printing = await fake.anythingPrinting
        t.check(!printing, "nothing printed without start()")

        // The full loop: send -> start (the human tap) -> status to the end.
        guard let printer = await fake.find().first else {
            t.check(false, "fake printer not found"); return
        }
        let job = try await fake.send(sample, to: printer)
        let afterSend = await fake.status(job)
        t.checkEqual(afterSend, .sent, "status after send")
        try await fake.start(job)
        var sawFinished = false
        for _ in 0..<5 {
            if case .finished = await fake.status(job) { sawFinished = true; break }
        }
        t.check(sawFinished, "job finishes after start")
    } catch {
        t.check(false, "threw \(error)")
    }
}

await runAsyncCase("connector test kit: example connector passes") { t in
    do {
        let spool = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-spool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: spool) }
        let example = ExampleConnector(spoolDirectory: spool)
        let sample = try writeSample3MF()
        defer { try? FileManager.default.removeItem(at: sample) }
        let failures = await ConnectorTestKit.run(example, sampleFile: sample)
        t.check(failures.isEmpty, "test kit failures: \(failures)")
    } catch {
        t.check(false, "threw \(error)")
    }
}

await runAsyncCase("Bambu route 1: 3MF only, never starts a print, URL form is right") { t in
    // Pretend the app is installed, without touching /Applications: route 1
    // must refuse non-3MF files and must throw manualStart from start().
    let connector = BambuStudioConnector(installedAppPath: { "/pretend/BambuStudio.app" })
    let printers = await connector.find()
    t.checkEqual(printers.count, 1, "find() offers the app as the route")

    do {
        let notA3MF = FileManager.default.temporaryDirectory.appendingPathComponent("x.stl")
        try "not a 3mf".write(to: notA3MF, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: notA3MF) }
        _ = try await connector.send(notA3MF, to: printers[0])
        t.check(false, "send() accepted a non-3MF file")
    } catch let error as ConnectorError {
        if case .wrongFileType = error { t.check(true, "") } else {
            t.check(false, "wrong error for non-3MF: \(error)")
        }
    } catch {
        t.check(false, "unexpected error type: \(error)")
    }

    do {
        try await connector.start(PrintJob(id: "j", printerID: "p", fileName: "f.3mf"))
        t.check(false, "start() must throw manualStart on route 1")
    } catch let error as ConnectorError {
        if case .manualStart = error { t.check(true, "") } else {
            t.check(false, "wrong error from start(): \(error)")
        }
    } catch {
        t.check(false, "unexpected error type: \(error)")
    }

    let url = BambuStudioConnector.url(for: URL(fileURLWithPath: "/tmp/a model.3mf"))
    t.check(url?.scheme == "bambustudioopen", "bambustudioopen:// scheme")
    t.check(BambuStudioConnector.url(for: URL(fileURLWithPath: "/tmp/a.stl")) == nil,
            "url(for:) refuses non-3MF (Bambu's rule: 3MF only)")
}

await runAsyncCase("Bambu route 2 (not tested against the real app): URL form and file rules") { t in
    let connector = BambuConnectConnector(installedAppPath: { "/pretend/Bambu Connect.app" })
    // Route 2 must refuse an UNSLICED 3mf - it takes .gcode.3mf only.
    do {
        let unsliced = FileManager.default.temporaryDirectory.appendingPathComponent("y.3mf")
        try "x".write(to: unsliced, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: unsliced) }
        let printers = await connector.find()
        _ = try await connector.send(unsliced, to: printers[0])
        t.check(false, "send() accepted an unsliced 3mf on route 2")
    } catch let error as ConnectorError {
        if case .wrongFileType = error { t.check(true, "") } else {
            t.check(false, "wrong error: \(error)")
        }
    } catch {
        t.check(false, "unexpected error type: \(error)")
    }

    let url = BambuConnectConnector.url(for: URL(fileURLWithPath: "/tmp/part.gcode.3mf"))
    t.check(url?.scheme == "bambu-connect", "bambu-connect:// scheme")
    t.check(url?.host == "import-file", "import-file host")
    t.check(url?.query?.contains("version=1.0.0") == true, "version=1.0.0 present")
    t.check(BambuConnectConnector.url(for: URL(fileURLWithPath: "/tmp/part.3mf")) == nil,
            "url(for:) refuses an unsliced 3mf")
}

// Capture folders and pass order (what the camera view relies on) ----------

runCase("capture: every session has its own folders, no picture is lost") { t in
    do {
        for result in try CaptureScenarios.folders() { t.check(result.passed, result.name) }
    } catch { t.check(false, "threw \(error)") }
}

runCase("capture: pass order for new and continued scans") { t in
    for result in CaptureScenarios.passes() { t.check(result.passed, result.name) }
}

runCase("capture: progress of one circle") { t in
    for result in CaptureScenarios.circle() { t.check(result.passed, result.name) }
}

runCase("capture: the one thing to do now") { t in
    for result in CaptureScenarios.hints() { t.check(result.passed, result.name) }
}

runCase("capture: a real scan again, with the hints of now") { t in
    for result in CaptureScenarios.realHints() { t.check(result.passed, result.name) }
}

runCase("capture: hints do not flicker") { t in
    for result in CaptureScenarios.steadyHints() { t.check(result.passed, result.name) }
}

runCase("capture: really dark, or only a shadow") { t in
    for result in CaptureScenarios.light() { t.check(result.passed, result.name) }
}

runCase("Mac: a rebuild cleans up only after itself") { t in
    for result in CaptureScenarios.engineTemp() { t.check(result.passed, result.name) }
}

runCase("capture: scan log") { t in
    do {
        for result in try CaptureScenarios.log() { t.check(result.passed, result.name) }
    } catch { t.check(false, "threw \(error)") }
}

runCase("text: Traditional Chinese for every check and every phrase") { t in
    for result in TextScenarios.all() { t.check(result.passed, result.name) }
}

runCase("capture: progress from the positions in the pictures") { t in
    for result in CaptureScenarios.realPlaces() { t.check(result.passed, result.name) }
}

runCase("mac: stand cut, outlines, joining two positions, up, scan sheet") { t in
    for result in RebuildScenarios.all() { t.check(result.passed, result.name) }
}

#if DEBUG
print("SKIP mac: joining circles by shape (needs a release build: swift run -c release selftest)")
#else
runCase("mac: joining circles by shape, and refusing what does not fit") { t in
    for result in ShapeJoinScenarios.all() { t.check(result.passed, result.name) }
}
#endif

runCase("enough-to-print: a bottom skipped on purpose needs 2 passes, nothing else is eased") { t in
    for result in CaptureScenarios.skippedBottom() { t.check(result.passed, result.name) }
}

runCase("mac: a bottom skipped on purpose passes, says so, and is never closed in silence") { t in
    for result in CaptureScenarios.skippedBottomOnMac() { t.check(result.passed, result.name) }
}

// Transfer: pairing + upload, loopback on this Mac (Part D route 1 hop) ----

await runAsyncCase("transfer: pair with the right code, upload, wrong code refused") { t in
    do {
        let tmpBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("selftest-transfer-\(UUID().uuidString)")
        let uploads = tmpBase.appendingPathComponent("uploads")
        let store = tmpBase.appendingPathComponent("paired.json")
        defer { try? FileManager.default.removeItem(at: tmpBase) }

        let server = try TransferServer(uploadsDirectory: uploads, storeURL: store,
                                        advertise: false,
                                        requirePairedToStart: false, pairingCode: "123456")
        server.onEvent = { _ in }
        server.start()
        Thread.sleep(forTimeInterval: 0.4)
        let port = server.actualPort
        t.check(port != 0, "server bound a port")

        // Wrong code is refused.
        let badClient = TransferClient(host: "127.0.0.1", port: port)
        badClient.start()
        do {
            _ = try badClient.pair(code: "000000", timeout: 10)
            t.check(false, "pairing with the wrong code succeeded")
        } catch { t.check(true, "") }
        badClient.cancel()

        // The window stays open (one pairing per window, and the failed try
        // must not have burned it) - pair properly now.
        let client = TransferClient(host: "127.0.0.1", port: port)
        client.start()
        let token = try client.pair(code: "123456", timeout: 10)
        t.check(!token.isEmpty, "got a token")

        // Upload a small file with the token.
        let sample = tmpBase.appendingPathComponent("sample.txt")
        try "hello scan2print".write(to: sample, atomically: true, encoding: .utf8)
        try client.upload(token: token, projectName: "proj-1", file: sample, timeout: 20)
        let uploaded = uploads.appendingPathComponent("proj-1/sample.txt")
        let roundTrip = try? String(contentsOf: uploaded, encoding: .utf8)
        t.checkEqual(roundTrip ?? "", "hello scan2print", "uploaded bytes match")

        // The "cannot turn it over" choice reaches the build; default is no.
        var choices: [Bool] = []
        server.buildHandler = { _, _, _, bottomSkipped in
            choices.append(bottomSkipped)
            return (true, "PASS", nil)
        }
        for skipped in [false, true] {
            _ = try client.requestBuild(token: token, projectName: "proj-1", longestMM: 60, detail: "full",
                                        bottomSkippedOnPurpose: skipped, timeout: 10)
        }
        t.checkEqual(choices, [false, true], "bottom choice at the build")
        // A model that failed on the Mac comes back with its report; a build
        // that never ran is an error.
        server.buildHandler = { _, _, _, _ in (false, "FAIL", "{}") }
        let failed = try client.requestBuild(token: token, projectName: "proj-1", longestMM: 60, detail: "full", timeout: 10)
        t.checkEqual(failed, "{}", "the report of a failed model")
        server.buildHandler = { _, _, _, _ in (false, "no images", nil) }
        t.check((try? client.requestBuild(token: token, projectName: "proj-1", longestMM: 60, detail: "full", timeout: 10)) == nil,
                "a build that did not run was not an error")
        // What an app from before this field sends still decodes.
        let oldRequest = #"{"buildRequest":{"token":"t","projectName":"p","longestMM":60,"detail":"full"}}"#
        let decoded = try JSONDecoder().decode(TransferMessage.self, from: Data(oldRequest.utf8))
        t.checkEqual(decoded, .buildRequest(token: "t", projectName: "p", longestMM: 60, detail: "full"),
                     "a request without the field")

        // A made-up token is refused.
        let intruder = TransferClient(host: "127.0.0.1", port: port)
        intruder.start()
        do {
            try intruder.upload(token: "forged-token", projectName: "proj-1", file: sample, timeout: 10)
            t.check(false, "upload with a forged token succeeded")
        } catch { t.check(true, "") }
        intruder.cancel()
        client.cancel()
        server.stop()

        // Tokens persisted - a new server (no pairing window) accepts them.
        let tokens = TransferServer.loadPairedTokens(from: store)
        t.check(tokens.contains(token), "token persisted for `scan2print serve`")
    } catch {
        t.check(false, "threw \(error)")
    }
}

await runAsyncCase("transfer: serve refuses to start before anything paired") { t in
    let tmpBase = FileManager.default.temporaryDirectory
        .appendingPathComponent("selftest-noserve-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tmpBase) }
    do {
        _ = try TransferServer(uploadsDirectory: tmpBase.appendingPathComponent("uploads"),
                               storeURL: tmpBase.appendingPathComponent("paired.json"),
                               advertise: false)
        t.check(false, "server started with no paired devices and no pairing window")
    } catch {
        t.check("\(error.localizedDescription)".contains("pair"), "refusal names pairing: \(error.localizedDescription)")
    }
}

selfTestSummaryAndExit()
