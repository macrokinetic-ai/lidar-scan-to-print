// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import RealityKit
import ModelIO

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
    @available(macOS 12.0, *)
    static func reconstruct(imagesDirectory: String, outputURL: URL, detail: Detail,
                            progress: @escaping (Double) -> Void) throws {
        guard PhotogrammetrySession.isSupported else { throw Failure.unsupported }
        let count = imageCount(in: imagesDirectory)
        guard count > 0 else { throw Failure.noImages(imagesDirectory) }

        var configuration = PhotogrammetrySession.Configuration()
        configuration.sampleOrdering = .unordered
        configuration.featureSensitivity = .normal

        let session = try PhotogrammetrySession(input: URL(fileURLWithPath: imagesDirectory),
                                                configuration: configuration)
        let request = PhotogrammetrySession.Request.modelFile(url: outputURL, detail: detail.requestDetail)

        let done = DispatchSemaphore(value: 0)
        var failure: Error?

        Task.detached {
            do {
                for try await output in session.outputs {
                    switch output {
                    case .requestProgress(_, let fraction):
                        progress(fraction)
                    case .requestComplete(_, _):
                        break
                    case .requestError(_, let error):
                        failure = error
                    case .processingComplete:
                        done.signal()
                    case .processingCancelled:
                        failure = Failure.sessionFailed("cancelled")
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
                failure = error
                done.signal()
            }
        }

        try session.process(requests: [request])
        done.wait()

        if let failure { throw Failure.sessionFailed("\(failure)") }
        guard FileManager.default.fileExists(atPath: outputURL.path) else {
            throw Failure.noOutput(outputURL.path)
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
