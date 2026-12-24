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
            if screen == "torch-test" {
                #if !targetEnvironment(simulator)
                TorchTest()
                #endif
            } else if seeding {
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
        case "scan": ScanCaptureView(project: project, onFinished: {})
        case "guide": GuideView {}
        case "size-step": SizeEntryView(project: project) {}
        case "language": LanguageView()
        case "flow": ScanFlowView(project: project)
        case _ where screen.hasPrefix("hud-"): tourHUD
        case "size": SizeEntryView(project: project)
        case "answer", "answer-skipped", "answer-unfinished": AnswerView(project: project)
        case "print": PrintView(project: project)
        case "print-refused": PrintView(project: project, report: refused)
        case "print-doubt": PrintView(project: project, report: doubtful)
        case "skins": SkinPickerView()
        case "pair": MacPairingView()
        default: ProjectDetailView(project: project)
        }
    }

    /// The scan screen's own layer, with made-up values, on grey.
    private var tourHUD: some View {
        var state = ScanHUDState()
        state.pictures = 23
        state.percent = 62
        state.here = 14
        for index in 0..<15 { state.covered[index] = true }
        switch screen {
        case "hud-place": state.phase = .place; state.pictures = 0
        case "hud-box": state.phase = .box
        case "hud-box-waits": state.phase = .box; state.boxWaits = true
        case "hud-paused": state.phase = .paused
        case "hud-turn": state.phase = .turnOver; state.turnTo = .oneSide
        case "hud-turn2": state.phase = .turnOver; state.turnTo = .otherSide; state.pass = .oneSide
        case "hud-place2": state.phase = .place; state.pass = .oneSide
        case "hud-higher": state.phase = .circling; state.pass = .higher; state.plan = [.around, .higher]
        case "hud-stuck": state.phase = .circling; state.hint = .moreLight; state.pass = .oneSide
            state.note = t("The phone does not allow its light in a scan. Use a lamp.")
        case "hud-hold": state.phase = .circling; state.hint = .holdStill; state.pass = .otherSide
        default: state.phase = .circling; state.hint = .goRight; state.here = 12
        }
        return ZStack { Color.gray.ignoresSafeArea(); ScanHUD(state: state, actions: ScanHUDActions()) }
    }

    private func seed() {
        if screen == "torch-test" { return }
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
                seeded.completedCircles = [.around, .oneSide, .otherSide]
                seeded.enteredLongestMM = 82.1
                seeded.captureStats = CaptureStatsBuilder.stats(for: seeded)
                seeded.coverage = CaptureStatsBuilder.manifestCoverage(for: seeded)
                if (seeded.coverage?.lowAngleCount ?? 0) == 0 {
                    seeded.captureStats?.bottomCaptured = false
                }
                if screen == "answer-skipped" { // "Cannot turn it over"
                    seeded.completedCircles = [.around, .higher]
                    seeded.bottomSkippedOnPurpose = true
                    seeded.captureStats = CaptureStatsBuilder.stats(for: seeded)
                }
                if screen == "answer-unfinished" { // like the first real scan
                    seeded.isSyntheticTestData = false
                    seeded.completedCircles = []
                    seeded.circlePercents = [1: 83, 5: 41]
                    seeded.coverage = nil
                    seeded.captureStats = CaptureStatsBuilder.stats(for: seeded)
                    seeded.captureStats?.lowAngleImageCount = nil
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

    /// What the Mac answers when the pictures did not fit together.
    private var doubtful: ScanCheckReport {
        var report = refused
        report.status = .pass
        report.longestSideMeasuredMM = 230.7
        report.compare(sheet: .init(mmPerUnit: 312.7, corners: 56, errorMM: 0.2), checkLineMM: 100, mmPerUnit: 1000, fromPhone: false)
        return report
    }

    private var refused: ScanCheckReport {
        var report = MeshChecker.check(Mesh(vertices: [], triangles: []), longestMM: 80)
        report.status = .fail
        report.apply(trouble: "the circles could not be joined - \(TwoSetRebuild.addMarks)", certain: true)
        return report
    }
}
#endif
