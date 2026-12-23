// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import RealityKit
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

    static func imageCount(in directory: String) -> Int {
        let fm = FileManager.default
        let exts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "dng"]
        let names = (try? fm.contentsOfDirectory(atPath: directory)) ?? []
        return names.filter { exts.contains(($0 as NSString).pathExtension.lowercased()) }.count
    }

    /// Rebuild `imagesDirectory` into a USDZ/OBJ at `outputURL`. Blocks until
    /// the session finishes (this is a command line tool; there is no run
    /// loop to keep alive), printing progress to stdout.
    ///
    /// Also requests the SOLVED camera poses (macOS 14+) and returns their
    /// positions, still in the session's own Y-up world - the coverage
    /// check needs to know where the cameras really were, because Apple's
    /// engine closes unseen sides by itself (job 2, point 4). An empty
    /// array means poses were not available; `scan2print build` then falls
    /// back to a synthetic set's manifest.json.
    @available(macOS 12.0, *)
    @discardableResult
    static func reconstruct(imagesDirectory: String, outputURL: URL, detail: Detail,
                            progress: @escaping (Double) -> Void) throws -> [Vec3] {
        guard PhotogrammetrySession.isSupported else { throw Failure.unsupported }
        let count = imageCount(in: imagesDirectory)
        guard count > 0 else { throw Failure.noImages(imagesDirectory) }

        var configuration = PhotogrammetrySession.Configuration()
        configuration.sampleOrdering = .unordered
        configuration.featureSensitivity = .normal

        let session = try PhotogrammetrySession(input: URL(fileURLWithPath: imagesDirectory),
                                                configuration: configuration)
        var requests: [PhotogrammetrySession.Request] = [
            .modelFile(url: outputURL, detail: detail.requestDetail),
        ]
        if #available(macOS 14.0, *) {
            requests.append(.poses)
        }

        let done = DispatchSemaphore(value: 0)
        let box = ResultBox()

        Task.detached {
            do {
                for try await output in session.outputs {
                    switch output {
                    case .requestProgress(_, let fraction):
                        progress(fraction)
                    case .requestComplete(_, let result):
                        if #available(macOS 14.0, *), case .poses(let poses) = result {
                            box.setPositions(poses.posesBySample.values.map {
                                Vec3(Double($0.translation.x), Double($0.translation.y), Double($0.translation.z))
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
        return box.positions
    }

    /// Thread-safe mailbox between the outputs task and the caller.
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _failure: Error?
        private var _positions: [Vec3] = []
        func setFailure(_ error: Error) { lock.lock(); _failure = _failure ?? error; lock.unlock() }
        func setPositions(_ p: [Vec3]) { lock.lock(); _positions = p; lock.unlock() }
        var failure: Error? { lock.lock(); defer { lock.unlock() }; return _failure }
        var positions: [Vec3] { lock.lock(); defer { lock.unlock() }; return _positions }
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
