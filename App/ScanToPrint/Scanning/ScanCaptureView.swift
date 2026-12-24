// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore
#if canImport(RealityKit)
import RealityKit
#endif

/// The scan itself: circle 1, circle 2 from higher, turn over, circle 3.
/// ScanDriver runs it; ScanHUD shows one thing to do at a time.
///
/// Known fault (BRIEF.md): Object Capture fails on iPhone 17 Pro with
/// iOS 26.x (Apple forum, FB open). We catch session failure and say so
/// instead of crashing.
struct ScanCaptureView: View {
    let project: ScanProject
    /// The pictures are kept (or being kept) and this screen can go.
    let onFinished: () -> Void

    var body: some View {
        #if targetEnvironment(simulator)
        // No camera, no LiDAR, and Object Capture does not run in the
        // Simulator: offer the MADE (synthetic) picture sets instead.
        SimulatorCaptureView(project: project, onFinished: onFinished)
        #else
        if #available(iOS 17.0, *), ObjectCaptureSession.isSupported {
            RealCaptureView(project: project, onFinished: onFinished)
        } else {
            ContentUnavailableView(
                t("This device cannot scan"),
                systemImage: "camera.metering.unknown",
                description: Text(t("Scanning needs an iPhone Pro or iPad Pro with LiDAR (12 Pro or later). You can still open scans made on another device.")))
        }
        #endif
    }
}

#if !targetEnvironment(simulator)
@available(iOS 17.0, *)
private struct RealCaptureView: View {
    let onFinished: () -> Void
    @State private var driver: ScanDriver

    init(project: ScanProject, onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
        _driver = State(initialValue: ScanDriver(project: project))
    }

    var body: some View {
        ZStack {
            if let failure = driver.failure {
                ContentUnavailableView(t("The scan stopped"), systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else if let session = driver.session {
                ObjectCaptureView(session: session).ignoresSafeArea()
                ScanHUD(state: driver.hud, actions: driver.actions)
            } else {
                ProgressView(t("Getting ready..."))
            }
        }
        .task { driver.start(onFinished: onFinished) }
        .onDisappear { driver.leave() }
    }
}
#endif

/// The look of the one main button of a screen.
struct BigLabel: View {
    @Environment(AppModel.self) private var model
    let title: String
    var body: some View {
        Text(title)
            .font(model.skin.font(.headline))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .padding()
            .background(model.skin.accentColor,
                        in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
            .foregroundStyle(model.skin.accentTextColor)
            .padding(.horizontal)
    }
}

struct BigButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(action: action) { BigLabel(title: title) }.buttonStyle(.plain)
    }
}
