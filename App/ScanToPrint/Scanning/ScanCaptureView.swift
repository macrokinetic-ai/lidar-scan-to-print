// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore
#if canImport(RealityKit)
import RealityKit
#endif

/// The guided scan: three passes (around at eye level, around from higher,
/// turned over for the bottom), one big instruction at a time, from
/// ObjectCaptureSession's real feedback - never from a feeling.
///
/// Known fault (BRIEF.md): Object Capture fails on iPhone 17 Pro with
/// iOS 26.x (Apple forum, FB open). We catch session failure and say so
/// instead of crashing.
struct ScanCaptureView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: ScanProject

    var body: some View {
        #if targetEnvironment(simulator)
        // No camera, no LiDAR, and Object Capture does not run in the
        // Simulator: offer the MADE (synthetic) picture sets instead.
        SimulatorCaptureView(project: project)
        #else
        if #available(iOS 17.0, *), ObjectCaptureSession.isSupported {
            RealCaptureView(project: project)
        } else {
            ContentUnavailableView(
                "This device cannot scan",
                systemImage: "camera.metering.unknown",
                description: Text("Scanning needs a LiDAR iPhone or iPad (12 Pro or later, iOS 17+). " +
                                  "You can still open projects scanned on another device."))
        }
        #endif
    }
}

#if !targetEnvironment(simulator)
@available(iOS 17.0, *)
private struct RealCaptureView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: ScanProject

    @State private var session: ObjectCaptureSession?
    @State private var passNumber = 1
    @State private var failedReason: String?
    @State private var showFlipPrompt = false

    var body: some View {
        ZStack {
            if let failedReason {
                ContentUnavailableView("Scan failed", systemImage: "exclamationmark.triangle",
                                       description: Text(failedReason))
            } else if let session {
                ObjectCaptureView(session: session)
                    .ignoresSafeArea()
                overlay(for: session)
            } else {
                ProgressView("Starting the camera...")
            }
        }
        .task { startSession() }
        .onDisappear { session?.cancel() }
    }

    private func startSession() {
        let newSession = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = project.snapshotsURL
        configuration.isOverCaptureEnabled = true
        do {
            try FileManager.default.createDirectory(at: project.snapshotsURL,
                                                    withIntermediateDirectories: true)
            newSession.start(imagesDirectory: project.imagesURL, configuration: configuration)
            session = newSession
        } catch {
            // The iPhone 17 Pro / iOS 26 fault lands here too: say it, don't crash.
            failedReason = "Object Capture could not start: \(error.localizedDescription). " +
                "On iPhone 17 Pro with iOS 26 this is a known Apple fault (their fix is pending); " +
                "scanning works on iPhone 13 Pro and iPad Pro."
        }
    }

    @ViewBuilder
    private func overlay(for session: ObjectCaptureSession) -> some View {
        VStack {
            Text(GuidanceText.instruction(state: session.state,
                                          feedback: session.feedback,
                                          passNumber: passNumber))
                .font(model.skin.font(.title))
                .multilineTextAlignment(.center)
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
                .padding(.top, 24)
            Spacer()
            controls(for: session)
                .padding(.bottom, 32)
        }
        .onChange(of: session.userCompletedScanPass) { _, completed in
            if completed { passFinished(session) }
        }
        .onChange(of: session.state) { _, state in
            switch state {
            case .failed(let error):
                failedReason = "Object Capture failed: \(error.localizedDescription). " +
                    "Nothing already captured is lost; you can rescan or send this project to the Mac."
            case .completed:
                finishCapture()
            default:
                break
            }
        }
        .confirmationDialog(passNumber == 3
                            ? "Pass 2 done. The under side needs a FULL ring - job 2 measured a 2 mm bulge from only 6 pictures below."
                            : "Pass \(passNumber - 1) done", isPresented: $showFlipPrompt, titleVisibility: .visible) {
            if passNumber == 3 {
                Button("Turn it over, then go ALL THE WAY around again") { session.beginNewScanPassAfterFlip() }
                Button("Cannot turn it over - leave the bottom open") {
                    project.bottomSkippedOnPurpose = true
                    project.save()
                    session.finish()
                }
            } else {
                Button("Next pass (higher angle)") { session.beginNewScanPass() }
            }
            Button("Finish now", role: .destructive) { session.finish() }
        }
    }

    @ViewBuilder
    private func controls(for session: ObjectCaptureSession) -> some View {
        switch session.state {
        case .ready:
            BigButton("Point at the object, then tap") { _ = session.startDetecting() }
        case .detecting:
            BigButton("Start the scan") { session.startCapturing() }
        default:
            EmptyView()
        }
    }

    private func passFinished(_ session: ObjectCaptureSession) {
        project.passesCompleted = passNumber
        project.save()
        if passNumber >= 3 {
            session.finish()
        } else {
            passNumber += 1
            showFlipPrompt = true
        }
    }

    private func finishCapture() {
        project.captureStats = CaptureStatsBuilder.stats(for: project)
        project.coverage = CaptureStatsBuilder.manifestCoverage(for: project)
        project.lastAnswer = EnoughToPrint.decide(capture: project.captureStats!,
                                                  coverage: project.coverage, mesh: nil)
        project.save()
        dismiss()
    }
}
#endif

struct BigButton: View {
    @Environment(AppModel.self) private var model
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(model.skin.font(.headline))
                .frame(maxWidth: 420)
                .padding()
                .background(model.skin.accentColor,
                            in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
                .foregroundStyle(model.skin.accentTextColor)
        }
        .padding(.horizontal)
    }
}
