// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI

/// He types the longest side in mm; the app shows the scan's own size
/// beside it and the difference (BRIEF.md Part 1). The output is ALWAYS
/// scaled by the typed number - measuring with a ruler or caliper is what
/// makes the print come out the right size.
struct SizeEntryView: View {
    @Environment(AppModel.self) private var model
    let project: ScanProject
    /// Set when this is a step on the way to the scan.
    var onNext: (() -> Void)?
    @State private var text: String = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                Text(t("Measure the longest side of the real thing with a ruler, in millimetres."))
                    .font(model.skin.font())
                TextField(t("Longest side (mm)"), text: $text)
                    .keyboardType(.decimalPad)
                    .focused($focused)
                    .font(model.skin.font(.title))
                    .onSubmit(saveValue)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("Think of the smallest box it fits in, standing up, and measure that box's longest side. The print gets exactly this size."))
                    if let number, number < 25 || number > 500 {
                        // Typed in centimetres, or a slipped decimal point.
                        Text(number < 25 ? t("%.1f mm is very small. 1 cm is 10 mm.", number)
                             : t("%.1f mm is very large. Is it really in millimetres?", number))
                            .foregroundStyle(LoadedSkin.openEdgeRed)
                    }
                }
            }

            if onNext == nil, let entered = project.enteredLongestMM {
                Section(t("Compared with the scan")) {
                    LabeledContent(t("You measured"), value: t("%.1f mm", entered))
                    if let scanned = project.scannedLongestMM {
                        LabeledContent(t("The scan says"), value: t("%.1f mm", scanned))
                        LabeledContent(t("Difference"), value: t("%+.1f mm", scanned - entered))
                    } else {
                        Text(t("Build the quick model on the answer screen to see the size of the scan."))
                            .font(model.skin.font(.caption))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let onNext {
                VStack(spacing: 4) {
                    BigButton(t("Next")) { saveValue(); onNext() }.disabled(number == nil)
                    Button(t("Measure later"), action: onNext).frame(minHeight: 44)
                }
                .padding(.top, 8).frame(maxWidth: .infinity).background(.bar)
            }
        }
        .navigationTitle(t("Size"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if onNext == nil { Button(t("Save")) { saveValue(); dismiss() }.disabled(number == nil) }
            }
        }
        .onAppear {
            if let value = project.enteredLongestMM { text = String(format: "%.2f", value) }
            focused = true
        }
    }

    /// Some keyboards type a comma for the decimal point.
    private var number: Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil }
    }

    private func saveValue() {
        guard let value = number else { return }
        project.enteredLongestMM = value
        project.save()
        focused = false
    }
}
