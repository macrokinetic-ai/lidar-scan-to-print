// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// "Enough to print" / "Not yet" - the honest answer screen. Every line is
/// a real check with its number; "Not yet" names the missing side and the
/// scan button goes back into the SAME scan (nothing captured is lost).
struct AnswerView: View {
    @Environment(AppModel.self) private var model
    let project: ScanProject
    /// Set inside the scan flow: go back to the camera, in the same path.
    var onScanAgain: (() -> Void)?

    @State private var building = false
    @State private var buildError: String?
    @State private var askForSize = false
    @State private var meshReport: ScanCheckReport?

    private var answer: EnoughToPrint.Answer? {
        if let stats = project.captureStats {
            return EnoughToPrint.decide(capture: stats, coverage: project.coverage,
                                        mesh: meshReport)
        }
        return project.lastAnswer
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if project.isSyntheticTestData {
                    Label(t("Test pictures made on a computer, not a real scan"),
                          systemImage: "testtube.2")
                        .font(model.skin.font(.caption))
                        .padding(8)
                        .background(model.skin.surfaceColor,
                                    in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
                }

                if let answer {
                    verdict(answer)
                    checkList(answer)
                    if rescanIsTheMainAction { rescanHint(answer) }
                } else {
                    Text(t("Scan first. The answer comes from the scan."))
                        .font(model.skin.font())
                    if let onScanAgain {
                        BigButton(t("Start the scan"), action: onScanAgain)
                    } else {
                        NavigationLink { ScanFlowView(project: project) } label: { BigLabel(title: t("Start the scan")) }
                    }
                }

                if answer != nil { quickModelSection }
            }
            .padding()
            .frame(maxWidth: 700)          // iPad: centred column, not a
            .frame(maxWidth: .infinity)    // screen-wide stretch
        }
        .background(model.skin.backgroundColor)
        .navigationTitle(project.name)
        // A continued scan makes the old quick model's report out of date.
        .onChange(of: project.captureStats?.usableImageCount) { meshReport = nil }
    }

    @ViewBuilder
    private func verdict(_ answer: EnoughToPrint.Answer) -> some View {
        VStack(spacing: 8) {
            // Icon and words on ONE centred line, as the design sheets
            // (design/ui-A,B,C.png) show the verdict.
            HStack(spacing: 14) {
                Image(systemName: answer.enough ? "checkmark.seal.fill" : "xmark.seal.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(answer.enough ? model.skin.accentColor : LoadedSkin.openEdgeRed)
                Text(answer.enough ? t("Enough to print") : t("Not yet"))
                    .font(model.skin.font(.largeTitle))
                    .foregroundStyle(model.skin.textColor)
            }
            if project.captureStats?.bottomSkippedOnPurpose == true {
                Text(t("The bottom was not scanned"))
                    .multilineTextAlignment(.center)
                    .font(model.skin.font(.headline))
                    .foregroundStyle(model.skin.textColor)
                Button(t("It can lie down after all")) {
                    project.bottomSkippedOnPurpose = false
                    project.captureStats = CaptureStatsBuilder.stats(for: project)
                    project.save()
                }
                .font(model.skin.font(.caption))
                .foregroundStyle(model.skin.accentColor)
            }
            if meshReport == nil {
                Text(t("Judged from the pictures. The quick model checks the shape too."))
                    .font(model.skin.font(.caption))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    @ViewBuilder
    private func checkList(_ answer: EnoughToPrint.Answer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(answer.checks, id: \.name) { check in
                let shown = ShownCheck(check, in: answer)
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(check.passed ? model.skin.accentColor : LoadedSkin.openEdgeRed)
                    VStack(alignment: .leading) {
                        Text(shown.name).font(model.skin.font(.headline))
                        Text(shown.reason).font(model.skin.font(.caption))
                            .foregroundStyle(.secondary)
                        if check.name == "scan passes" { circles }
                    }
                }
            }
            if let report = meshReport, !report.closedPlaces.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(LoadedSkin.closedByToolAmber)
                    Text(t("Closed by the app, not scanned: %@", shownSides(report.closedPlaces.map(\.side))))
                        .font(model.skin.font(.caption))
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(model.skin.surfaceColor,
                    in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
    }

    /// Our own estimate per circle; a circle Apple's dial confirmed is done
    /// whatever the estimate says.
    @ViewBuilder
    private var circles: some View {
        if !project.isSyntheticTestData, !project.circlePercents.isEmpty {
            ForEach(project.circlePlan, id: \.rawValue) { pass in
                let percent = project.circlePercents[pass.rawValue] ?? 0
                let name = GuidanceText.position(pass)
                Text(project.completedCircles.contains(pass) ? t("Circle, %@: done", name)
                     : t("Circle, %1$@: about %2$lld%%", name, percent))
                    .font(model.skin.font(.caption))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func rescanHint(_ answer: EnoughToPrint.Answer) -> some View {
        VStack(spacing: 12) {
            Text(onlyTheShapeFailed
                 ? t("The model has holes. That happens at shiny, clear or one-colour places. Stick on small pieces of paper tape with pen marks, and scan again.")
                 : answer.missingSides.isEmpty
                 ? t("Go on with the scan. The pictures you have are kept.")
                 : t("Missing: %@. Scan that part again. The pictures you have are kept.", shownSides(answer.missingSides)))
                .font(model.skin.font())
                .multilineTextAlignment(.center)
            if let onScanAgain {
                BigButton(t("Continue the scan"), action: onScanAgain)
            } else {
                NavigationLink { ScanFlowView(project: project) } label: { BigLabel(title: t("Continue the scan")) }
            }
        }
    }

    /// The quick model has holes although the pictures are enough: more
    /// pictures help, but so may the finer model on the Mac.
    private var onlyTheShapeFailed: Bool {
        guard let answer, let stats = project.captureStats, !answer.enough, meshReport != nil else { return false }
        return EnoughToPrint.decide(capture: stats, coverage: project.coverage, mesh: nil).enough
    }

    /// ONE main button per screen (the design's rule): when it is not enough, "Continue the scan" is the main button and the quick
    /// model is a quiet text action; otherwise the quick model is the main
    /// button.
    private var rescanIsTheMainAction: Bool {
        guard let answer, !answer.enough else { return false }
        return true
    }

    @ViewBuilder
    private var quickModelSection: some View {
        VStack(spacing: 12) {
            if building {
                ProgressView(t("Building the quick model..."))
            } else if meshReport == nil {
                if rescanIsTheMainAction {
                    Button(t("Build the quick model anyway")) { buildQuickModel() }
                        .font(model.skin.font(.caption))
                        .foregroundStyle(model.skin.accentColor)
                } else {
                    BigButton(t("Build the quick model")) { buildQuickModel() }
                }
                if !QuickModelBuilder.isSupported {
                    Text(t("This device cannot build the model itself. Your Mac can: use Print."))
                        .font(model.skin.font(.caption))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            if let answer, answer.enough, meshReport != nil {
                NavigationLink { PrintView(project: project) } label: { BigLabel(title: t("Print")) }
            } else if answer?.enough == true || onlyTheShapeFailed {
                // Never a dead end: the Mac can try with the same pictures.
                NavigationLink(t("Let the Mac build the fine model")) { PrintView(project: project) }
                    .font(model.skin.font(.caption))
                    .foregroundStyle(model.skin.accentColor)
            }
            if askForSize, project.enteredLongestMM == nil {
                Text(t("The real size is missing.")).font(model.skin.font(.caption))
                NavigationLink { SizeEntryView(project: project) } label: { BigLabel(title: t("Type the longest side")) }
            }
            if let buildError {
                Text(buildError)
                    .font(model.skin.font(.caption))
                    .foregroundStyle(LoadedSkin.openEdgeRed)
            }
        }
    }

    private func buildQuickModel() {
        guard let longest = project.enteredLongestMM else {
            askForSize = true
            return
        }
        building = true
        askForSize = false
        buildError = nil
        Task {
            do {
                let report = try await QuickModelBuilder.build(project: project,
                                                               enteredLongestMM: longest)
                meshReport = report
                project.scannedLongestMM = report.longestSideMeasuredMM
                if let stats = project.captureStats {
                    project.lastAnswer = EnoughToPrint.decide(capture: stats,
                                                              coverage: project.coverage,
                                                              mesh: report)
                }
                project.save()
            } catch {
                buildError = t("The quick model did not work. (%@)", "\(error)")
            }
            building = false
        }
    }
}
