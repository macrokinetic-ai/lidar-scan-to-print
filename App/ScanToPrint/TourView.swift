// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// DEBUG-only screenshot tour: `-tour <screen> [-skin A|B|C] [-tourSet pony-good]`
/// opens one screen directly with a seeded project, so simctl can walk
/// every screen x skin x device for the job-2 design comparison. Never
/// part of a release build; it fakes nothing a user could mistake for a
/// real scan (seeded projects carry the synthetic banner).
#if DEBUG
struct TourView: View {
    @Environment(AppModel.self) private var model
    let screen: String
    let setName: String?

    @State private var project: ScanProject?
    @State private var seeding = true

    var body: some View {
        Group {
            if seeding {
                ProgressView("Seeding the tour project...")
            } else if screen == "list" || project == nil {
                ProjectListView() // brings its own NavigationStack
            } else if let project {
                NavigationStack { destination(project) }
            }
        }
        .tint(model.skin.accentColor)
        .task { seed() }
    }

    @ViewBuilder
    private func destination(_ project: ScanProject) -> some View {
        switch screen {
        case "detail": ProjectDetailView(project: project)
        case "scan": ScanCaptureView(project: project)
        case "size": SizeEntryView(project: project)
        case "answer", "answer-skipped": AnswerView(project: project)
        case "print": PrintView(project: project)
        case "skins": SkinPickerView()
        case "pair": MacPairingView()
        default: ProjectDetailView(project: project)
        }
    }

    private func seed() {
        if screen == "list" { seeding = false; return }
        if screen == "skins" || screen == "pair" {
            // No project needed; an empty one just anchors the NavigationStack.
            project = ScanProject(name: "Tour")
            seeding = false
            return
        }
        Task.detached {
            let seeded = ScanProject(name: setName ?? "Tour scan")
            if let setName {
                let setURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("TestSets").appendingPathComponent(setName)
                let fm = FileManager.default
                try? fm.createDirectory(at: seeded.imagesURL, withIntermediateDirectories: true)
                for name in (try? fm.contentsOfDirectory(atPath: setURL.path)) ?? []
                where (name as NSString).pathExtension.lowercased() == "png" || name == "manifest.json" {
                    try? fm.copyItem(at: setURL.appendingPathComponent(name),
                                     to: seeded.imagesURL.appendingPathComponent(name))
                }
                seeded.isSyntheticTestData = true
                seeded.passesCompleted = 3
                seeded.enteredLongestMM = 82.1
                seeded.captureStats = CaptureStatsBuilder.stats(for: seeded)
                seeded.coverage = CaptureStatsBuilder.manifestCoverage(for: seeded)
                if (seeded.coverage?.lowAngleCount ?? 0) == 0 {
                    seeded.captureStats?.bottomCaptured = false
                }
                if screen == "answer-skipped" { // "Cannot turn it over"
                    seeded.passesCompleted = 2
                    seeded.bottomSkippedOnPurpose = true
                    seeded.captureStats = CaptureStatsBuilder.stats(for: seeded)
                }
                seeded.lastAnswer = EnoughToPrint.decide(capture: seeded.captureStats!,
                                                         coverage: seeded.coverage, mesh: nil)
                seeded.save()
            }
            await MainActor.run {
                project = seeded
                seeding = false
            }
        }
    }
}

#endif
