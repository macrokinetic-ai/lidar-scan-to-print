// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
#if DEBUG && !targetEnvironment(simulator)
import SwiftUI
import RealityKit
import ScanToPrintCore

/// `-tour torch-test`: can the phone's light be on while Apple's scan
/// session owns the camera? Uses a temporary folder, no project, and
/// prints one line per half second. Needs a person only for the capturing
/// part (something to point at).
@available(iOS 17.0, *)
struct TorchTest: View {
    @State private var session: ObjectCaptureSession?
    @State private var lines: [String] = []

    var body: some View {
        ZStack {
            if let session { ObjectCaptureView(session: session).ignoresSafeArea() }
            VStack { Spacer(); Text(verbatim: lines.suffix(6).joined(separator: "\n")).font(.caption.monospaced())
                .padding().background(.regularMaterial) }
        }
        .task { await run() }
    }

    private func say(_ text: String) { lines.append(text); print("TORCH-TEST " + text) }

    private func run() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("torch-\(UUID().uuidString)")
        let folders = CaptureFolders(projectURL: folder)
        guard let place = try? folders.makeSession() else { say("no folder"); return }
        defer { Torch.set(false) ? () : (); try? FileManager.default.removeItem(at: folder) }
        let session = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = place.checkpointURL
        session.start(imagesDirectory: place.imagesURL, configuration: configuration)
        self.session = session
        say("torch exists \(Torch.exists)")
        var asked = false, detecting = false
        for step in 0..<120 {
            try? await Task.sleep(for: .milliseconds(500))
            if session.state == .ready, !asked, step > 4 { asked = true; say("switch on: \(Torch.set(true))") }
            if session.state == .ready, asked, step > 16, !detecting {
                detecting = session.startDetecting()
                if detecting { say("detecting") }
            }
            if session.state == .detecting, step > 24 { session.startCapturing() }
            say("\(step) \(session.state) torch \(Torch.isOn) shots \(session.numberOfShotsTaken) tracking \(session.cameraTracking) \(session.feedback)")
            if session.numberOfShotsTaken >= 8 { break }
            if case .failed = session.state { break }
        }
        session.cancel()
        say("end")
    }
}
#endif
