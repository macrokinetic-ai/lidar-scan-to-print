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
    /// This session's own folders; nil once its pictures are in the project.
    @State private var sessionFolders: CaptureFolders.Session?
    @State private var pass = ScanPass.around
    /// Set from the end of a ring until the person chooses what comes next.
    @State private var nextPass: ScanPass?
    @State private var showNextStep = false
    @State private var failedReason: String?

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
        .onDisappear { leave() }
    }

    private func startSession() {
        guard session == nil, failedReason == nil else { return }
        do {
            // Apple refuses a folder that already holds anything, for the
            // pictures and for the checkpoint: new ones for every session.
            let folders = try project.captureFolders.makeSession()
            var configuration = ObjectCaptureSession.Configuration()
            configuration.checkpointDirectory = folders.checkpointURL
            configuration.isOverCaptureEnabled = true
            pass = .first(passesCompleted: project.passesCompleted,
                          bottomSkippedOnPurpose: project.bottomSkippedOnPurpose)
            nextPass = nil
            let newSession = ObjectCaptureSession()
            newSession.start(imagesDirectory: folders.imagesURL, configuration: configuration)
            sessionFolders = folders
            session = newSession
        } catch {
            failedReason = "Could not make a folder for the pictures: \(error.localizedDescription)"
        }
    }

    @ViewBuilder
    private func overlay(for session: ObjectCaptureSession) -> some View {
        VStack {
            Text(GuidanceText.instruction(state: session.state,
                                          feedback: session.feedback,
                                          pass: pass,
                                          choosingNextStep: nextPass != nil))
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
            case .failed(let error): captureFailed(error)
            case .completed: finishCapture()
            default: break
            }
        }
        .onChange(of: showNextStep) { _, shown in
            // Closed without a choice (Cancel, a tap outside): go on
            // capturing. The short wait lets a chosen button act first, so
            // a turned-over object is never captured as the old pass.
            guard !shown else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !showNextStep, nextPass != nil, session.isPaused { session.resume() }
            }
        }
        .confirmationDialog(nextStepTitle, isPresented: $showNextStep, titleVisibility: .visible) {
            if nextPass == .flipped {
                Button("It is turned over - go ALL THE WAY around again") { begin(.flipped, session) }
                Button("Cannot turn it over - leave the bottom open") {
                    project.bottomSkippedOnPurpose = true
                    project.save()
                    finishAndKeep(session)
                }
            } else {
                Button("Next pass (higher angle)") { begin(.higher, session) }
            }
            Button("Finish now, keep the pictures") { finishAndKeep(session) }
        }
    }

    private var nextStepTitle: String {
        let done = pass == .extra ? "Ring done." : "Pass \(pass.rawValue) done."
        guard nextPass == .flipped else { return done }
        return done + " Turn the object over now, then tap. The under side needs a FULL ring - " +
            "job 2 measured a 2 mm bulge from only 6 pictures below."
    }

    @ViewBuilder
    private func controls(for session: ObjectCaptureSession) -> some View {
        VStack(spacing: 12) {
            switch session.state {
            case .ready:
                BigButton("Point at the object, then tap") { _ = session.startDetecting() }
                // After a flip the session is back here with pictures in it.
                if session.numberOfShotsTaken > 0 { finishButton(session) }
            case .detecting:
                BigButton("Start the scan") { session.startCapturing() }
                if session.numberOfShotsTaken > 0 { finishButton(session) }
            case .capturing:
                if nextPass != nil {
                    BigButton("Choose the next step") { askNextStep(session) }
                }
                finishButton(session)
            default:
                EmptyView()
            }
        }
    }

    /// The quiet second action; the big button stays the only main one.
    private func finishButton(_ session: ObjectCaptureSession) -> some View {
        Button { finishAndKeep(session) } label: {
            Text("Finish now, keep the pictures")
                .font(model.skin.font(.caption))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
        }
        .buttonStyle(.plain)
    }

    private func passFinished(_ session: ObjectCaptureSession) {
        project.passesCompleted = pass.passesCompleted(before: project.passesCompleted)
        if pass == .flipped { project.bottomSkippedOnPurpose = false }
        project.save()
        nextPass = pass.next(passesCompleted: project.passesCompleted)
        if nextPass == nil {
            session.finish()
        } else {
            askNextStep(session)
        }
    }

    private func askNextStep(_ session: ObjectCaptureSession) {
        session.pause()
        showNextStep = true
    }

    private func begin(_ newPass: ScanPass, _ session: ObjectCaptureSession) {
        pass = newPass
        nextPass = nil
        // Begin while still paused, as Apple describes for the flip.
        if newPass == .flipped {
            session.beginNewScanPassAfterFlip()
        } else {
            session.beginNewScanPass()
        }
        session.resume()
    }

    private func finishAndKeep(_ session: ObjectCaptureSession) {
        nextPass = nil
        if session.isPaused { session.resume() }
        if session.state == .capturing {
            session.finish()    // then .completed, then finishCapture()
        } else {
            dismiss()           // finish() is ignored here; leave() keeps them
        }
    }

    private func finishCapture() {
        guard let folders = sessionFolders else { return }
        sessionFolders = nil
        do {
            try Self.keepPictures(of: folders, in: project)
            dismiss()
        } catch {
            failedReason = "The scan is finished, but some pictures could not be moved into the project: " +
                "\(error.localizedDescription). They are kept, and are tried again when the app next starts."
        }
    }

    private func captureFailed(_ error: Error) {
        guard let folders = sessionFolders else { return }
        sessionFolders = nil
        let before = project.imageCount
        try? Self.keepPictures(of: folders, in: project)
        let kept = project.imageCount - before
        failedReason = "Object Capture failed: \(error.localizedDescription). " + (kept > 0
            ? "The \(kept) pictures of this scan are kept; go back and continue the scan."
            : "Earlier pictures are kept. On iPhone 17 Pro with iOS 26 this is a known Apple fault; " +
              "scanning works on iPhone 13 Pro and iPad Pro.")
    }

    /// The screen closed. Stop the session if it still runs, wait until it
    /// has let go of its files, then keep what it took.
    private func leave() {
        guard let session, let folders = sessionFolders else { return }
        self.session = nil
        sessionFolders = nil
        let project = project
        Task { @MainActor in
            let updates = session.stateUpdates
            // Already saving: let it finish instead of cancelling it.
            if session.state != .finishing { session.cancel() }
            if !Self.hasEnded(session.state) {
                for await state in updates where Self.hasEnded(state) { break }
            }
            try? Self.keepPictures(of: folders, in: project)
        }
    }

    private static func hasEnded(_ state: ObjectCaptureSession.CaptureState) -> Bool {
        switch state {
        case .completed, .failed: return true
        default: return false
        }
    }

    /// Bring the session's pictures into the project and measure again. The
    /// new measurement is saved even if a file could not be moved.
    @MainActor
    private static func keepPictures(of folders: CaptureFolders.Session, in project: ScanProject) throws {
        defer {
            if project.imageCount > 0 {
                let stats = CaptureStatsBuilder.stats(for: project)
                project.captureStats = stats
                project.coverage = CaptureStatsBuilder.manifestCoverage(for: project)
                project.lastAnswer = EnoughToPrint.decide(capture: stats, coverage: project.coverage, mesh: nil)
                project.save()
            }
        }
        try project.captureFolders.importPictures(from: folders)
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
