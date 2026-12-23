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
    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                Text("Measure the LONGEST side of the real thing with a ruler or caliper, in millimetres.")
                    .font(model.skin.font())
                TextField("Longest side (mm)", text: $text)
                    .keyboardType(.decimalPad)
                    .focused($focused)
                    .font(model.skin.font(.title))
                    .onSubmit(saveValue)
            } footer: {
                Text("The printed size comes from this number, never from the sensor alone. " +
                     "A museum test got 0.2-0.5 mm error scaling this way, against 1.5-1.9 mm without.")
            }

            if let entered = project.enteredLongestMM {
                Section("Against the scan") {
                    LabeledContent("You measured", value: String(format: "%.1f mm", entered))
                    if let scanned = project.scannedLongestMM {
                        LabeledContent("The scan thinks", value: String(format: "%.1f mm", scanned))
                        LabeledContent("Difference", value: String(format: "%+.1f mm", scanned - entered))
                    } else {
                        Text("Build the quick model (Answer screen) to see what the scan thinks.")
                            .font(model.skin.font(.caption))
                    }
                }
            }
        }
        .navigationTitle("Size")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: saveValue).disabled(Double(text) == nil)
            }
        }
        .onAppear {
            if let value = project.enteredLongestMM { text = String(format: "%.2f", value) }
            focused = true
        }
    }

    private func saveValue() {
        guard let value = Double(text), value > 0 else { return }
        project.enteredLongestMM = value
        project.save()
        focused = false
    }
}
