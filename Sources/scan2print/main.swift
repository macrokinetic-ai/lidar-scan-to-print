// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
//
// scan2print - the Mac helper (job file Part B).
//
//   scan2print check-photogrammetry
//       Says whether PhotogrammetrySession runs on this Mac (it does with
//       Command Line Tools alone; no Xcode needed) - Part B.1.
//
//   scan2print build <project folder> --longest-mm 75 --detail full [--open]
//       <project folder>/images/*.png|jpg|heic -> rebuild (Photogrammetry-
//       Session) -> clean -> scale by the longest side -> mesh check ->
//       <project folder>/output/model.stl + model.3mf + report.json +
//       report.txt. --open then opens the 3MF in Bambu Studio (route 1).
//       It NEVER sends anything to the printer.
//
//       Pictures of the object in another position (laid down or turned
//       over) are found and joined by themselves (Rebuild.swift).
//
//   scan2print join <output folder of a build> <joined.obj>
//       Join the positions of an earlier rebuild by their shape again.
//
//   scan2print cuts <mesh>
//       What a level cut would go through at each height, to choose
//       --cut-below-mm for an object scanned on a stand.
//
//   scan2print check <mesh.obj|mesh.stl> --longest-mm 75 [-o outdir]
//       The same clean/scale/check/write, starting from an existing mesh
//       instead of photos (useful for testing, and for meshes from other
//       scanners).
//
// Close-bottom / close-holes are OFF unless asked (--close-bottom,
// --close-holes); everything they close is listed in the report as amber.
import Foundation
import ScanToPrintCore
import ScanToPrintConnectors
import ScanToPrintTransfer

func usage() -> Never {
    print("""
    usage:
      scan2print check-photogrammetry
      scan2print build <project-folder> --longest-mm MM [--detail preview|reduced|medium|full|raw]
                 [--open] [--close-bottom] [--close-holes] [--bottom-skipped]
                 [--raw-units-per-mm N] [--cut-below-mm H] [--check-line-mm L]
      scan2print join <output folder of a build> <joined.obj>
      scan2print cuts <mesh.obj|mesh.stl> [--raw-units-per-mm N]
      scan2print check <mesh.obj|mesh.stl> --longest-mm MM [-o OUTPUT-FOLDER]
                 [--close-bottom] [--close-holes] [--bottom-skipped] [--raw-units-per-mm N]
                 [--cut-below-mm H]

    --longest-mm MM       the real longest side of the object, measured with a
                          ruler or caliper, in millimetres (this is what the
                          output is scaled by - always measure, never guess)
    --raw-units-per-mm N  how many of the input mesh's units make 1 mm, for the
                          "scan's own size" line only (default 1000: metres,
                          which is what PhotogrammetrySession outputs; use 1
                          for a mesh already in mm)
    --bottom-skipped      the object could not be turned over, so the bottom was
                          left out on purpose: missing pictures from below do not
                          fail the build, and the report says the bottom was not
                          scanned. Every other check stays as strict.
    --cut-below-mm H      the object was scanned on a stand: remove everything
                          lower than H mm above the lowest point, and close the
                          cut flat. H is in the scan's own size. Look at
                          `scan2print cuts <output>/rebuilt.obj` first: legs above
                          a stand show as several separate faces. The report lists
                          the flat places as made by the app, not measured.
    --check-line-mm L     the scan sheet's 100 mm line, measured with a ruler, if
                          the printer did not print it at exactly 100 mm. The
                          sheet is only compared with --longest-mm in the report;
                          the size you give always decides.
    --open                after a PASS, open the 3MF in Bambu Studio (route 1).
                          Never sends to the printer; you press Print there.
    """)
    exit(2)
}

struct CommonOptions {
    var longestMM: Double?
    var closeBottom = false
    var closeHoles = false
    var bottomSkipped = false
    var rawUnitsPerMM = 1000.0
    var cutBelowMM: Double?
    var checkLineMM = 100.0
    var detail = Photogrammetry.Detail.full
    var open = false
    var outputDir: String?
    var positional: [String] = []
}

func parseOptions(_ args: [String]) -> CommonOptions {
    var options = CommonOptions()
    var i = 0
    func value(_ flag: String) -> String {
        i += 1
        guard i < args.count else { print("missing value for \(flag)"); usage() }
        return args[i]
    }
    while i < args.count {
        let a = args[i]
        switch a {
        case "--longest-mm": options.longestMM = Double(value(a))
        case "--raw-units-per-mm": options.rawUnitsPerMM = Double(value(a)) ?? 1000.0
        case "--cut-below-mm":
            guard let height = Double(value(a)), height > 0 else { print("--cut-below-mm needs a height above 0"); usage() }
            options.cutBelowMM = height
        case "--check-line-mm":
            guard let length = Double(value(a)), (50...150).contains(length) else {
                print("--check-line-mm is the measured length of the sheet's 100 mm line"); usage()
            }
            options.checkLineMM = length
        case "--detail":
            let raw = value(a)
            guard let d = Photogrammetry.Detail(rawValue: raw) else {
                print("unknown --detail \(raw); use preview|reduced|medium|full|raw"); usage()
            }
            options.detail = d
        case "--close-bottom": options.closeBottom = true
        case "--close-holes": options.closeHoles = true
        case "--bottom-skipped": options.bottomSkipped = true
        case "--open": options.open = true
        case "-o", "--output": options.outputDir = value(a)
        case "-h", "--help": usage()
        default:
            if a.hasPrefix("-") { print("unknown option \(a)"); usage() }
            options.positional.append(a)
        }
        i += 1
    }
    return options
}

func loadMesh(_ path: String) throws -> Mesh {
    switch (path as NSString).pathExtension.lowercased() {
    case "obj": return try OBJIO.load(path: path)
    case "stl": return try STLIO.load(path: path)
    default: print("unsupported input (use .obj or .stl): \(path)"); exit(2)
    }
}

/// Coverage from a synthetic set's manifest.json (true angles, written by
/// Tools/blender/render_test_sets.py) - the fallback when the session gave
/// no solved poses. Real scans have no manifest; they use solved poses.
func manifestCoverage(imagesDir: String, bottomSkipped: Bool) -> CoverageCheck.Report? {
    for candidate in [imagesDir + "/manifest.json",
                      (imagesDir as NSString).deletingLastPathComponent + "/manifest.json"] {
        guard let data = FileManager.default.contents(atPath: candidate),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let shots = json["shots"] as? [[String: Any]], !shots.isEmpty else { continue }
        let samples = shots.compactMap { shot -> CoverageCheck.CameraSample? in
            guard let elevation = shot["elevation_deg"] as? Double,
                  let azimuth = shot["azimuth_deg"] as? Double else { return nil }
            return CoverageCheck.CameraSample(azimuthDeg: azimuth, elevationDeg: elevation)
        }
        guard !samples.isEmpty else { continue }
        return CoverageCheck.evaluate(samples, bottomSkippedOnPurpose: bottomSkipped)
    }
    return nil
}

/// Pictures -> model -> checks -> files. `build` and `serve` both use this.
@available(macOS 12.0, *)
func rebuildAndCheck(imagesDir: String, longestMM: Double, options: CommonOptions, outputDir: String,
                     show: @escaping (String) -> Void) throws -> Int32 {
    let built = try Rebuild.run(imagesDirectory: imagesDir, outputDirectory: outputDir, detail: options.detail,
                                cutBelowMM: options.cutBelowMM, mmPerUnit: options.rawUnitsPerMM, show: show)
    var options = options
    if built.withoutStand { options.cutBelowMM = nil }
    var coverage: CoverageCheck.Report?
    if !built.cameras.isEmpty, let bb = built.mesh.boundingBox() {
        coverage = CoverageCheck.check(positions: built.cameras, centre: (bb.min + bb.max) * 0.5,
                                       bottomSkippedOnPurpose: options.bottomSkipped)
        show("coverage: \(built.cameras.count) solved cameras, \(coverage!.lowAngleCount) from below")
    } else if let fallback = manifestCoverage(imagesDir: imagesDir, bottomSkipped: options.bottomSkipped) {
        coverage = fallback
        show("coverage: no solved poses; using the synthetic set's manifest.json angles")
    } else {
        show("coverage: no camera poses and no manifest.json - coverage not checked")
    }
    return checkAndWrite(mesh: built.mesh, longestMM: longestMM, options: options,
                         outputDir: outputDir, coverage: coverage, notes: built.notes,
                         sheet: built.sheet.first, fromPhone: built.fromPhone, trouble: built.trouble, squareUp: true)
}

/// Runs the shared check on a loaded mesh and writes STL + 3MF + report.json
/// + report.txt into `outputDir`. Returns the process exit code
/// (0 PASS, 1 FAIL, 2 error), same meaning as scan_to_print.py.
func checkAndWrite(mesh: Mesh, longestMM: Double, options: CommonOptions, outputDir: String,
                   coverage: CoverageCheck.Report? = nil, notes: [String] = [],
                   sheet: ScanSheet.Reading? = nil, fromPhone: Bool = false,
                   trouble: (text: String, certain: Bool)? = nil, squareUp: Bool = false) -> Int32 {
    var checkOptions = MeshChecker.Options()
    checkOptions.rawUnitsPerMM = options.rawUnitsPerMM
    checkOptions.closeBottom = options.closeBottom
    checkOptions.closeHoles = options.closeHoles

    var mesh = mesh
    var standCut: ScanCheckReport.StandCut?
    if let height = options.cutBelowMM {
        do {
            (mesh, _) = MeshCleanup.mergeDuplicateVertices(mesh, distance: checkOptions.mergeDistance)
            let cut = try PlaneCut.removeBelow(height / options.rawUnitsPerMM, in: mesh)
            mesh = cut.mesh
            standCut = .init(heightMM: height, flatFaces: cut.faces.count)
        } catch {
            print("--cut-below-mm \(height): \(error)")
            return 2
        }
    }
    if squareUp { mesh.squareUp() }     // after the cut: the stand is no side of it
    var report = MeshChecker.check(mesh, longestMM: longestMM, options: checkOptions)
    // Fails the report when a side was never seen: no STL from guessed geometry.
    report.apply(coverage: coverage, bottomSkippedOnPurpose: options.bottomSkipped)
    if let trouble { report.apply(trouble: trouble.text, certain: trouble.certain) }

    if let sheet {
        report.compare(sheet: sheet, checkLineMM: options.checkLineMM, mmPerUnit: options.rawUnitsPerMM, fromPhone: fromPhone)
    }
    report.standCut = standCut
    report.notes = notes.isEmpty ? nil : notes

    let fm = FileManager.default
    try? fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
    let stlPath = outputDir + "/model.stl"
    let threeMFPath = outputDir + "/model.3mf"

    // FAIL or ERROR never leaves stale outputs behind.
    try? fm.removeItem(atPath: stlPath)
    try? fm.removeItem(atPath: threeMFPath)

    if report.status == .pass {
        // Re-run the pipeline steps to get the final mesh for writing.
        // (MeshChecker returns a report, not the mesh; rebuild it the same way.)
        var final = mesh
        (final, _) = MeshCleanup.mergeDuplicateVertices(final, distance: checkOptions.mergeDistance)
        (final, _) = MeshCleanup.removeLooseVertices(final)
        let applied = MeshCleanup.applyPartRule(final, rule: checkOptions.partRule)
        final = applied.0
        if let rawLongest = final.longestBoundingBoxDimension(), rawLongest > 0 {
            final.scale(by: longestMM / rawLongest)
        }
        final = MeshTopology.makeWindingConsistent(final)
        if checkOptions.closeBottom {
            let (closed, _) = CloseBottomHoles.closeBottom(final)
            final = closed
        }
        if checkOptions.closeHoles {
            let (closed, _) = CloseBottomHoles.closeHoles(final)
            final = closed
        }
        if !report.closedPlaces.isEmpty {
            final = MeshTopology.makeWindingConsistent(final)
        }
        if final.signedVolume() < 0 { final.flipAllFaces() }

        do {
            try STLIO.write(final, to: stlPath)
            try ThreeMFIO.write(final, to: threeMFPath)
            report.outputSTLPath = stlPath
            report.outputOBJPath = nil
        } catch {
            print("writing outputs failed: \(error)")
            report.status = .error
            report.reasons.append("writing outputs failed: \(error)")
        }
    }

    do {
        try report.writeJSON(to: outputDir + "/report.json")
        try report.formatted().write(toFile: outputDir + "/report.txt", atomically: true, encoding: .utf8)
    } catch {
        print("writing the report failed: \(error)")
    }

    print(report.formatted())

    if report.status == .pass, options.open {
        let connector = BambuStudioConnector()
        let url = URL(fileURLWithPath: threeMFPath)
        Task {
            let printers = await connector.find()
            guard let printer = printers.first else {
                print("--open: Bambu Studio is not installed; skipped")
                exit(0)
            }
            do {
                _ = try await connector.send(url, to: printer)
                print("--open: opened \(threeMFPath) in Bambu Studio.")
                print("--open: nothing was sent to any printer. Look at the plate and press Print there yourself.")
            } catch {
                print("--open failed: \(error)")
            }
            exit(0)
        }
        RunLoop.main.run() // wait for the async open
    }

    switch report.status {
    case .pass: return 0
    case .fail: return 1
    case .error: return 2
    }
}

// ---------------------------------------------------------------------------

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { usage() }

switch command {
case "check-photogrammetry":
    print("PhotogrammetrySession supported on this Mac: \(Photogrammetry.isSupported ? "YES" : "NO")")
    if Photogrammetry.isSupported {
        print("(Runs with Command Line Tools alone - no Xcode needed for the Mac half.)")
        exit(0)
    } else {
        print("Object Capture needs an Apple-silicon Mac (or supported AMD GPU), macOS 12+.")
        exit(1)
    }

case "build":
    let options = parseOptions(Array(arguments.dropFirst()))
    guard let project = options.positional.first else { print("missing <project-folder>"); usage() }
    guard let longestMM = options.longestMM else { print("--longest-mm is required"); usage() }

    let imagesDir = FileManager.default.fileExists(atPath: project + "/images")
        ? project + "/images" : project
    let imageCount = Photogrammetry.imageCount(in: imagesDir)
    guard imageCount > 0 else {
        print("no images found in \(imagesDir) (expected <project>/images/*.png|jpg|heic)")
        exit(2)
    }
    let outputDir = options.outputDir ?? (project + "/output")
    try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
    do {
        guard #available(macOS 12.0, *) else { print("macOS 12+ required"); exit(2) }
        exit(try rebuildAndCheck(imagesDir: imagesDir, longestMM: longestMM, options: options,
                                 outputDir: outputDir, show: { print($0) }))
    } catch {
        print("rebuild failed: \(error)")
        exit(2)
    }

case "cuts":
    let options = parseOptions(Array(arguments.dropFirst()))
    guard let meshPath = options.positional.first else { print("missing <mesh file>"); usage() }
    do {
        let mesh = MeshCleanup.applyPartRule(
            MeshCleanup.mergeDuplicateVertices(try loadMesh(meshPath), distance: MeshChecker.Options().mergeDistance).0,
            rule: .keepLargestOnly).0
        print("height (mm above the lowest point, scan's own size): flat faces a cut there would leave")
        for (height, faces) in PlaneCut.preview(mesh) {
            let sizes = faces.map { String(format: "%.0fx%.0f", $0.x * options.rawUnitsPerMM, $0.y * options.rawUnitsPerMM) }
            print(String(format: "%7.1f: ", height * options.rawUnitsPerMM) + "\(faces.count)  (\(sizes.joined(separator: ", ")) mm)")
        }
        exit(0)
    } catch {
        print("\(error)")
        exit(2)
    }

case "join":
    // Join the positions of an earlier rebuild by their shape, without a new rebuild.
    let options = parseOptions(Array(arguments.dropFirst()))
    guard options.positional.count == 2 else { print("usage: scan2print join <output folder of a build> <joined.obj>"); exit(2) }
    do {
        var parts: [ShapeJoin.Part] = []
        while let table = try? String(contentsOfFile: options.positional[0] + "/rebuilt-position-\(parts.count + 1)-cameras.csv", encoding: .utf8) {
            parts.append(.init(mesh: try OBJIO.load(path: options.positional[0] + "/rebuilt-position-\(parts.count + 1).obj"),
                               poses: Array(CameraPose.table(table).values)))
        }
        let out = try ShapeJoin.join(parts)
        print(String(format: "%d positions joined by shape: apart %.2f%% (90%%: %.2f%%) of the longest side, not seen well %.1f%%",
                     parts.count, out.apart.middle * 100, out.apart.most * 100, out.unseen * 100))
        try OBJIO.write(out.mesh, to: options.positional[1])
        exit(0)
    } catch { print("not joined: \(error)"); exit(1) }

case "sheet":
    // Measure again with the scan sheet, without a new rebuild.
    let options = parseOptions(Array(arguments.dropFirst()))
    guard options.positional.count == 2 else { print("usage: scan2print sheet <pictures> <rebuilt-cameras.csv>"); exit(2) }
    guard #available(macOS 15.0, *) else { print("macOS 15+ required"); exit(2) }
    let poses = CameraPose.table((try? String(contentsOfFile: options.positional[1], encoding: .utf8)) ?? "")
    let readings = SheetReader.read(pictures: Photogrammetry.pictures(in: options.positional[0]), poses: poses, gravity: [:])
    for r in readings {
        print(String(format: "1 unit = %.3f mm (%d corners, fit %.2f mm)", r.mmPerUnit * options.checkLineMM / 100, r.corners, r.errorMM))
    }
    if readings.isEmpty { print("no scan sheet found") }
    exit(readings.isEmpty ? 1 : 0)

case "check":
    let options = parseOptions(Array(arguments.dropFirst()))
    guard let meshPath = options.positional.first else { print("missing <mesh file>"); usage() }
    guard let longestMM = options.longestMM else { print("--longest-mm is required"); usage() }
    let outputDir = options.outputDir
        ?? (meshPath as NSString).deletingLastPathComponent + "/output"
    do {
        let mesh = try loadMesh(meshPath)
        exit(checkAndWrite(mesh: mesh, longestMM: longestMM, options: options, outputDir: outputDir))
    } catch {
        print("\(error)")
        exit(2)
    }

case "pair":
    // Opens a pairing window: shows a 6-digit code, waits for ONE phone to
    // pair, then closes the window and exits. No open port without pairing:
    // only `pair` and `serve` ever listen, and `serve` needs a paired device.
    let code = String(format: "%06d", Int.random(in: 0...999999))
    let uploads = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("scan2print-projects")
    do {
        let server = try TransferServer(uploadsDirectory: uploads,
                                        requirePairedToStart: false, pairingCode: code)
        let done = DispatchSemaphore(value: 0)
        server.onEvent = { event in
            print(event)
            if event.contains("paired a new device") { done.signal() }
        }
        server.start()
        Thread.sleep(forTimeInterval: 0.3) // give the listener a beat to bind
        print("""
        Pairing window open (one device, then it closes).
        On the iPhone, in the app: ... (top right) > Mac helper > this Mac, then type this code:

            \(code)

        Listening on port \(server.actualPort) (Bonjour: _scan2print._tcp).
        Press Ctrl-C to cancel.
        """)
        if done.wait(timeout: .now() + 300) == .timedOut {
            print("nobody paired within 5 minutes; window closed.")
            server.stop()
            exit(1)
        }
        server.stop()
        print("paired. You can now run `scan2print serve`.")
        exit(0)
    } catch {
        print("\(error.localizedDescription)")
        exit(2)
    }

case "serve":
    // Receives projects from paired phones and rebuilds them
    // on arrival. Refuses to start when nothing has ever paired.
    let options = parseOptions(Array(arguments.dropFirst()))
    let uploads = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("scan2print-projects")
    do {
        let server = try TransferServer(uploadsDirectory: uploads)
        server.onEvent = { print($0) }
        server.buildHandler = { projectDir, longestMM, detail, bottomSkipped in
            var buildOptions = options
            buildOptions.longestMM = longestMM
            buildOptions.bottomSkipped = bottomSkipped // this project's own choice
            buildOptions.detail = Photogrammetry.Detail(rawValue: detail) ?? .full
            // Unzip if the phone sent a zip; otherwise expect images already.
            let zips = (try? FileManager.default.contentsOfDirectory(atPath: projectDir.path))?
                .filter { $0.hasSuffix(".zip") } ?? []
            for zip in zips {
                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                unzip.arguments = ["-o", "-q", projectDir.appendingPathComponent(zip).path,
                                   "-d", projectDir.path]
                try? unzip.run(); unzip.waitUntilExit()
            }
            let outputDir = projectDir.appendingPathComponent("output").path
            // Reuse the same code path as `scan2print build`, minus --open
            // unless this serve run was started with it.
            let imagesDir = FileManager.default.fileExists(atPath: projectDir.path + "/images")
                ? projectDir.path + "/images" : projectDir.path
            guard Photogrammetry.imageCount(in: imagesDir) > 0 else {
                return (false, "no images in \(imagesDir)", nil)
            }
            do {
                if #available(macOS 12.0, *) {
                    try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
                    let code = try rebuildAndCheck(imagesDir: imagesDir, longestMM: longestMM,
                                                   options: buildOptions, outputDir: outputDir, show: { _ in })
                    let reportJSON = try? String(contentsOfFile: outputDir + "/report.json", encoding: .utf8)
                    return (code == 0, code == 0 ? "PASS" : "FAIL/ERROR (exit \(code))", reportJSON)
                }
                return (false, "macOS 12+ required", nil)
            } catch {
                return (false, "\(error)", nil)
            }
        }
        server.start()
        Thread.sleep(forTimeInterval: 0.3)
        print("serving paired devices on port \(server.actualPort) (Bonjour: _scan2print._tcp).")
        print("projects arrive in \(uploads.path). Ctrl-C to stop.")
        RunLoop.main.run()
    } catch {
        print("\(error.localizedDescription)")
        exit(2)
    }

default:
    print("unknown command: \(command)")
    usage()
}
