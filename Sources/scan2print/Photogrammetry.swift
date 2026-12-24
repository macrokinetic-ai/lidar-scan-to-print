// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import RealityKit
import simd
import CoreVideo
import ModelIO
import ScanToPrintCore

/// Wraps Apple's PhotogrammetrySession (RealityKit) - the "rebuild" half of
/// the Mac helper. Job file Part B.1 asked whether this runs with Command
/// Line Tools only (no Xcode): it does. `PhotogrammetrySession.isSupported`
/// is true and a session runs to completion with `swift build` alone on an
/// Apple-silicon Mac; `scan2print check-photogrammetry` prints the proof.
enum Photogrammetry {

    enum Detail: String, CaseIterable {
        case preview, reduced, medium, full, raw

        @available(macOS 12.0, *)
        var requestDetail: PhotogrammetrySession.Request.Detail {
            switch self {
            case .preview: return .preview
            case .reduced: return .reduced
            case .medium: return .medium
            case .full: return .full
            case .raw: return .raw
            }
        }
    }

    enum Failure: Error, CustomStringConvertible {
        case unsupported
        case noImages(String)
        case sessionFailed(String)
        case noOutput(String)

        var description: String {
            switch self {
            case .unsupported:
                return "PhotogrammetrySession is not supported on this Mac " +
                       "(needs Apple silicon or a supported AMD GPU, macOS 12+)."
            case .noImages(let dir): return "no images found in \(dir)"
            case .sessionFailed(let why): return "PhotogrammetrySession failed: \(why)"
            case .noOutput(let path): return "PhotogrammetrySession finished but wrote nothing to \(path)"
            }
        }
    }

    static var isSupported: Bool {
        if #available(macOS 12.0, *) { return PhotogrammetrySession.isSupported }
        return false
    }

    /// Hidden files are skipped: a drive that is not a Mac's own format
    /// keeps a "._name.HEIC" beside every picture.
    static func pictures(in directory: String) -> [URL] {
        let exts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "dng"]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.filter { !$0.hasPrefix(".") && exts.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted().map { URL(fileURLWithPath: directory).appendingPathComponent($0) }
    }

    static func imageCount(in directory: String) -> Int { pictures(in: directory).count }

    struct Solved {
        var poses: [String: CameraPose]
        var gravity: [String: Vec3]     // as stored in the pictures that have it
    }

    /// The engine leaves about 350 MB per rebuild in the temporary folder and
    /// never removes it (seen on macOS 26; no setting moves it).
    private static var engineTemp: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("com.apple.coreoc.Photogrammetry")
    }

    private static func engineFolders() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: engineTemp.path)) ?? [])
    }

    /// One rebuild at a time on this Mac. Side by side, nobody can tell whose
    /// folder is whose, so all of them stayed: 18 GB in one evening. The
    /// system lets go of the lock also when the program is stopped.
    private static func waitForTurn() -> Int32 {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("scan2print-rebuild.lock").path
        let file = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { return file }
        if flock(file, LOCK_EX | LOCK_NB) != 0 {
            print("another rebuild is running on this Mac; waiting for it to finish")
            while flock(file, LOCK_EX) != 0 && errno == EINTR {}
        }
        return file
    }

    private static func removeEngineFolder(notIn before: Set<String>) {
        guard let name = EngineTemp.ours(before: before, after: engineFolders()) else { return }
        try? FileManager.default.removeItem(at: engineTemp.appendingPathComponent(name))
    }

    /// The object's outline for one picture: a model of it, and where the
    /// picture was taken from in that model's frame.
    struct Outline {
        var mesh: Mesh
        var pose: CameraPose
    }

    @available(macOS 15.0, *)
    private static func sample(_ url: URL, id: Int, outlines: [String: Outline]?, names: ResultBox) -> PhotogrammetrySample? {
        let name = url.lastPathComponent
        guard let read = try? PhotogrammetrySample(contentsOf: url) else {
            FileHandle.standardError.write(Data("  cannot read \(name)\n".utf8))
            return nil
        }
        if let g = read.gravity { names.setGravity(Vec3(g.x, g.y, g.z), name: name) }
        guard let outlines else {
            names.setName(name, id: read.id)
            return read
        }
        guard let outline = outlines[name], let lens = lens(of: read) else { return nil }
        // Only the picture and its lens: the phone's own position and
        // gravity are for the room, and the object was moved in the room.
        var out = PhotogrammetrySample(id: id, image: read.image)
        out.metadata = read.metadata
        out.objectMask = maskBuffer(Silhouette.draw(outline.mesh, pose: outline.pose, lens: lens,
                                                    margin: max(2, lens.width / 1000)),
                                    width: lens.width, height: lens.height)
        names.setName(name, id: id)
        return out
    }

    @available(macOS 15.0, *)
    static func lens(of sample: PhotogrammetrySample) -> Lens? {
        let w = CVPixelBufferGetWidth(sample.image), h = CVPixelBufferGetHeight(sample.image)
        if let k = sample.camera?.intrinsics, k.columns.0.x > 0 {
            return Lens(focal: Double(k.columns.0.x), centreX: Double(k.columns.2.x),
                        centreY: Double(k.columns.2.y), width: w, height: h)
        }
        let exif = sample.metadata["{Exif}"] as? [String: Any]
        func number(_ key: String) -> Double? { (exif?[key] as? NSNumber)?.doubleValue }
        // Exact, but only right while the picture has its first size.
        if let mm = number("FocalLength"), let perCM = number("FocalPlaneXResolution"), mm > 0, perCM > 0,
           number("FocalPlaneResolutionUnit") == 3, number("PixelXDimension") == Double(w) {
            return Lens(focal: mm / 10 * perCM, centreX: Double(w) / 2, centreY: Double(h) / 2, width: w, height: h)
        }
        guard let focal35 = (exif?["FocalLenIn35mmFilm"] as? NSNumber)?.doubleValue, focal35 > 0 else { return nil }
        return Lens(focal35: focal35, width: w, height: h)
    }

    private static func maskBuffer(_ mask: [UInt8], width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let step = CVPixelBufferGetBytesPerRow(buffer)
        mask.withUnsafeBytes { from in
            for row in 0..<height { memcpy(base + row * step, from.baseAddress! + row * width, width) }
        }
        return buffer
    }

    /// Rebuild `pictures` into a USDZ/OBJ at `outputURL`. Blocks until
    /// the session finishes (this is a command line tool; there is no run
    /// loop to keep alive), printing progress to stdout.
    ///
    /// Also requests the SOLVED camera poses (macOS 14+) and returns them
    /// by file name, still in the session's own Y-up world - the coverage
    /// check needs to know where the cameras really were, because Apple's
    /// engine closes unseen sides by itself (job 2, point 4). An empty
    /// array means poses were not available; `scan2print build` then falls
    /// back to a synthetic set's manifest.json.
    @available(macOS 12.0, *)
    @discardableResult
    static func reconstruct(pictures: [URL], outlines: [String: Outline]? = nil,
                            outputURL: URL, detail: Detail,
                            progress: @escaping (Double) -> Void) throws -> Solved {
        guard PhotogrammetrySession.isSupported else { throw Failure.unsupported }
        guard !pictures.isEmpty else { throw Failure.noImages(outputURL.path) }

        var configuration = PhotogrammetrySession.Configuration()
        configuration.sampleOrdering = .unordered
        configuration.featureSensitivity = .normal
        // The box the person set on the phone cuts off flat whatever is outside
        // it: the first real scan lost the top of the head that way.
        if #available(macOS 15.0, *) { configuration.ignoreBoundingBox = true }
        let turn = waitForTurn()
        defer { if turn >= 0 { close(turn) } }
        let before = engineFolders()
        defer { removeEngineFolder(notIn: before) }

        let box = ResultBox()
        // Read lazily: over a hundred 12-megapixel pictures do not fit in
        // memory at once.
        let session: PhotogrammetrySession
        if #available(macOS 15.0, *) {
            let samples = pictures.indices.lazy.compactMap { i -> PhotogrammetrySample? in
                sample(pictures[i], id: i, outlines: outlines, names: box)
            }
            session = try PhotogrammetrySession(input: samples, configuration: configuration)
        } else {
            // An older Mac: the whole folder at once, no second step.
            guard outlines == nil else { throw Failure.unsupported }
            session = try PhotogrammetrySession(input: pictures[0].deletingLastPathComponent(), configuration: configuration)
        }
        var requests: [PhotogrammetrySession.Request] = [
            .modelFile(url: outputURL, detail: detail.requestDetail),
        ]
        if #available(macOS 14.0, *) {
            requests.append(.poses)
        }

        let done = DispatchSemaphore(value: 0)

        Task.detached {
            do {
                for try await output in session.outputs {
                    switch output {
                    case .requestProgress(_, let fraction):
                        progress(fraction)
                    case .requestComplete(_, let result):
                        if #available(macOS 14.0, *), case .poses(let poses) = result {
                            box.setPoses(poses.posesBySample.mapValues {
                                let q = $0.rotation.vector
                                return CameraPose(position: Vec3(Double($0.translation.x), Double($0.translation.y),
                                                                 Double($0.translation.z)),
                                                  x: Double(q.x), y: Double(q.y), z: Double(q.z), w: Double(q.w))
                            })
                        }
                    case .requestError(let request, let error):
                        // A failed poses request must not sink the build.
                        if case .poses = request {
                            FileHandle.standardError.write(Data("  poses request failed: \(error)\n".utf8))
                        } else {
                            box.setFailure(error)
                        }
                    case .processingComplete:
                        done.signal()
                    case .processingCancelled:
                        box.setFailure(Failure.sessionFailed("cancelled"))
                        done.signal()
                    case .invalidSample(let id, let reason):
                        FileHandle.standardError.write(Data("  skipped sample \(id): \(reason)\n".utf8))
                    case .inputComplete, .automaticDownsampling, .skippedSample, .requestProgressInfo, .stitchingIncomplete:
                        break
                    @unknown default:
                        break
                    }
                }
            } catch {
                box.setFailure(error)
                done.signal()
            }
        }

        try session.process(requests: requests)
        done.wait()

        if let failure = box.failure { throw Failure.sessionFailed("\(failure)") }
        guard FileManager.default.fileExists(atPath: outputURL.path) else {
            throw Failure.noOutput(outputURL.path)
        }
        return Solved(poses: box.posesByName, gravity: box.gravityByName)
    }

    /// Thread-safe mailbox between the outputs task and the caller.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _failure: Error?
        private var poses: [Int: CameraPose] = [:]
        private var names: [Int: String] = [:]
        private var gravity: [String: Vec3] = [:]
        func setGravity(_ g: Vec3, name: String) { lock.lock(); gravity[name] = g; lock.unlock() }
        var gravityByName: [String: Vec3] { lock.lock(); defer { lock.unlock() }; return gravity }
        func setFailure(_ error: Error) { lock.lock(); _failure = _failure ?? error; lock.unlock() }
        func setPoses(_ p: [Int: CameraPose]) { lock.lock(); poses = p; lock.unlock() }
        func setName(_ name: String, id: Int) { lock.lock(); names[id] = name; lock.unlock() }
        var failure: Error? { lock.lock(); defer { lock.unlock() }; return _failure }
        var posesByName: [String: CameraPose] {
            lock.lock(); defer { lock.unlock() }
            return Dictionary(poses.compactMap { id, pose in (names[id] ?? "\(id)", pose) }, uniquingKeysWith: { a, _ in a })
        }
    }

    /// PhotogrammetrySession on this macOS only writes USDZ (requesting a
    /// .obj modelFile fails with invalidOutput), so the pipeline requests
    /// .usdz and converts to OBJ here with ModelIO - still Command Line
    /// Tools only, no Xcode.
    static func convertUSDZToOBJ(usdz: URL, obj: URL) throws {
        let asset = MDLAsset(url: usdz)
        guard MDLAsset.canExportFileExtension("obj") else {
            throw Failure.sessionFailed("ModelIO cannot export OBJ on this system")
        }
        try asset.export(to: obj)
        guard FileManager.default.fileExists(atPath: obj.path) else {
            throw Failure.noOutput(obj.path)
        }
    }
}
