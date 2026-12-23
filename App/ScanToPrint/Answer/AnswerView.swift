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

    @State private var building = false
    @State private var buildError: String?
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
                    Label("Synthetic test pictures - proves the pipeline, not a real scan",
                          systemImage: "testtube.2")
                        .font(model.skin.font(.caption))
                        .padding(8)
                        .background(model.skin.surfaceColor,
                                    in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
                }

                if let answer {
                    verdict(answer)
                    checkList(answer)
                    if !answer.enough, !answer.missingSides.isEmpty {
                        rescanHint(answer)
                    }
                } else {
                    Text("Scan first - the answer comes from the scan, not from a guess.")
                        .font(model.skin.font())
                }

                quickModelSection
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
                Text(answer.enough ? "Enough to print" : "Not yet")
                    .font(model.skin.font(.largeTitle))
                    .foregroundStyle(model.skin.textColor)
            }
            if project.captureStats?.bottomSkippedOnPurpose == true {
                Text("The bottom was not scanned")
                    .multilineTextAlignment(.center)
                    .font(model.skin.font(.headline))
                    .foregroundStyle(model.skin.textColor)
            }
            if meshReport == nil {
                Text("(from the capture alone - the quick model refines this)")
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
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(check.passed ? model.skin.accentColor : LoadedSkin.openEdgeRed)
                    VStack(alignment: .leading) {
                        Text(check.name).font(model.skin.font(.headline))
                        Text(check.reason).font(model.skin.font(.caption))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let report = meshReport, !report.closedPlaces.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(LoadedSkin.closedByToolAmber)
                    Text("Closed by the app (amber): " +
                         report.closedPlaces.map { "\($0.side) (\($0.addedFaceCount) faces)" }
                             .joined(separator: ", "))
                        .font(model.skin.font(.caption))
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(model.skin.surfaceColor,
                    in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
    }

    @ViewBuilder
    private func rescanHint(_ answer: EnoughToPrint.Answer) -> some View {
        VStack(spacing: 12) {
            Text("Missing: \(answer.missingSides.joined(separator: ", ")). " +
                 "Scan that side again - everything already captured is kept.")
                .font(model.skin.font())
                .multilineTextAlignment(.center)
            NavigationLink {
                ScanCaptureView(project: project)
            } label: {
                Text("Continue the scan")
                    .font(model.skin.font(.headline))
                    .frame(maxWidth: 420)
                    .padding()
                    .background(model.skin.accentColor,
                                in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
                    .foregroundStyle(model.skin.accentTextColor)
            }
        }
    }

    /// ONE main button per screen (the design's rule): when the scan still
    /// misses a side, "Continue the scan" is the main button and the quick
    /// model is a quiet text action; otherwise the quick model is the main
    /// button.
    private var rescanIsTheMainAction: Bool {
        if let answer, !answer.enough, !answer.missingSides.isEmpty { return true }
        return false
    }

    @ViewBuilder
    private var quickModelSection: some View {
        VStack(spacing: 12) {
            if building {
                ProgressView("Building the quick model on this device...")
            } else if meshReport == nil {
                if rescanIsTheMainAction {
                    Button("Build the quick model anyway") { buildQuickModel() }
                        .font(model.skin.font(.caption))
                        .foregroundStyle(model.skin.accentColor)
                } else {
                    BigButton("Build the quick model (checks the mesh)") { buildQuickModel() }
                }
                if !QuickModelBuilder.isSupported {
                    Text(QuickModelBuilder.QuickModelError.notSupported.description)
                        .font(model.skin.font(.caption))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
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
            buildError = "Type the longest side first (Size) - the model is scaled by it."
            return
        }
        building = true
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
                buildError = "\(error)"
            }
            building = false
        }
    }
}
