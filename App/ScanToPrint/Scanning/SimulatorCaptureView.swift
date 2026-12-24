// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// The Simulator has no camera and no LiDAR, and Object Capture does not
/// run there (job file, 12:25 change: "use the made picture sets there").
/// This screen loads one of the MADE (synthetic) Blender sets from Part A
/// into the project, so every later screen - answer, size, print - can be
/// exercised in the Simulator. It is labelled synthetic everywhere; it
/// never pretends to be a real scan.
///
/// Getting the sets into the Simulator: drag the set folder onto the
/// Simulator window, or `xcrun simctl addmedia` for photos; easiest is
/// `make sim-sets` (copies them into the app's Documents via simctl).
struct SimulatorCaptureView: View {
    @Environment(AppModel.self) private var model
    let project: ScanProject
    let onFinished: () -> Void

    @State private var availableSets: [URL] = []
    @State private var copying = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Label("Simulator: no camera, no LiDAR. Object Capture does not run here. " +
                      "Pick a MADE (synthetic) picture set instead - it proves the pipeline, " +
                      "never a real scan's accuracy.",
                      systemImage: "exclamationmark.triangle")
                    .font(model.skin.font(.caption))
            }
            Section("Synthetic test sets found") {
                if availableSets.isEmpty {
                    Text("None found. Copy a set folder (pony-good, box-good, ...) into this " +
                         "app's Documents/TestSets/ - see App/README.md.")
                }
                ForEach(availableSets, id: \.absoluteString) { setURL in
                    Button {
                        load(setURL)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(setURL.lastPathComponent)
                            Text(manifestWarning(setURL) ?? "")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(LoadedSkin.openEdgeRed) } }
        }
        .navigationTitle("Load a test set")
        .overlay { if copying { ProgressView("Copying...") } }
        .onAppear { findSets() }
    }

    private var testSetsRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TestSets")
    }

    private func findSets() {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: testSetsRoot, includingPropertiesForKeys: nil)) ?? []
        availableSets = folders.filter { folder in
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            return isDirectory.boolValue
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func manifestWarning(_ setURL: URL) -> String? {
        guard let data = try? Data(contentsOf: setURL.appendingPathComponent("manifest.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let count = (json["camera_count"] as? Int).map { "\($0) images" } ?? ""
        return "synthetic - \(count)"
    }

    private func load(_ setURL: URL) {
        copying = true
        let loadingProject = project  // capture on the main actor, use off it
        Task.detached {
            do {
                let fm = FileManager.default
                try? fm.removeItem(at: loadingProject.imagesURL)
                try fm.createDirectory(at: loadingProject.imagesURL, withIntermediateDirectories: true)
                for name in try fm.contentsOfDirectory(atPath: setURL.path)
                where (name as NSString).pathExtension.lowercased() == "png"
                    || name == "manifest.json" {
                    try fm.copyItem(at: setURL.appendingPathComponent(name),
                                    to: loadingProject.imagesURL.appendingPathComponent(name))
                }
                await MainActor.run {
                    project.isSyntheticTestData = true
                    // A full synthetic set stands in for all 3 passes; the
                    // bad sets fail from the manifest's own camera angles
                    // (coverage), not from a name-based special case.
                    let setName = setURL.lastPathComponent
                    project.completedCircles = [.around, .oneSide, .otherSide]
                    project.bottomSkippedOnPurpose = false
                    project.captureStats = CaptureStatsBuilder.stats(for: project)
                    project.coverage = CaptureStatsBuilder.manifestCoverage(for: project)
                    if setName.contains("no-bottom") || setName.contains("missing-side") {
                        project.captureStats?.bottomCaptured =
                            (project.coverage?.lowAngleCount ?? 0) > 0
                    }
                    project.lastAnswer = EnoughToPrint.decide(capture: project.captureStats!,
                                                              coverage: project.coverage,
                                                              mesh: nil)
                    project.save()
                    copying = false
                    onFinished()
                }
            } catch {
                await MainActor.run {
                    self.error = "could not copy the set: \(error.localizedDescription)"
                    copying = false
                }
            }
        }
    }
}
