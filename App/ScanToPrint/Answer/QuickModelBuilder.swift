// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ModelIO
import ScanToPrintCore
#if canImport(RealityKit)
import RealityKit
#endif

/// The quick on-phone model: PhotogrammetrySession at `.reduced` (the only
/// level phones support - Apple's table, BRIEF.md), then the SAME shared
/// mesh checks the Mac uses. Produces quick.usdz in the project folder and
/// a ScanCheckReport for the answer screen.
enum QuickModelBuilder {

    enum QuickModelError: Error, CustomStringConvertible {
        case notSupported
        case failed(String)
        var description: String {
            switch self {
            case .notSupported:
                return "On-phone rebuilding is not available here (Simulator, or a device " +
                       "without the needed GPU). Send the project to the Mac helper instead."
            case .failed(let why): return why
            }
        }
    }

    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        if #available(iOS 17.0, *) { return PhotogrammetrySession.isSupported }
        return false
        #endif
    }

    /// Rebuild the quick model, run the shared checks, return the report.
    /// `enteredLongestMM` scales the check; the raw LiDAR size lands in
    /// the report's `longestSideMeasuredMM` for the size screen.
    static func build(project: ScanProject, enteredLongestMM: Double) async throws -> ScanCheckReport {
        #if targetEnvironment(simulator)
        throw QuickModelError.notSupported
        #else
        guard #available(iOS 17.0, *), PhotogrammetrySession.isSupported else {
            throw QuickModelError.notSupported
        }
        try? FileManager.default.removeItem(at: project.quickModelURL)

        let session = try PhotogrammetrySession(input: project.imagesURL)
        let request = PhotogrammetrySession.Request.modelFile(url: project.quickModelURL,
                                                              detail: .reduced)
        try session.process(requests: [request])
        var failureText: String?
        for try await output in session.outputs {
            switch output {
            case .processingComplete: break
            case .requestError(_, let error): failureText = "\(error)"
            default: continue
            }
            break
        }
        if let failureText { throw QuickModelError.failed(failureText) }

        // USDZ -> OBJ -> shared Mesh (same route as the Mac helper).
        let tempOBJ = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick-\(project.id).obj")
        defer { try? FileManager.default.removeItem(at: tempOBJ) }
        let asset = MDLAsset(url: project.quickModelURL)
        try asset.export(to: tempOBJ)
        var mesh = try OBJIO.load(path: tempOBJ.path)
        mesh.convertYUpToZUp()      // or the bottom would be called the back
        mesh.squareUp()
        return MeshChecker.check(mesh, longestMM: enteredLongestMM)
        #endif
    }
}
