// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// The one path through a scan: guide, size, the circles, the answer. Each
/// step leads to the next; nobody has to find it in a menu.
struct ScanFlowView: View {
    enum Step { case guide, size, scan, answer }

    @Environment(AppModel.self) private var model
    @AppStorage("guideSeen") private var guideSeen = false
    let project: ScanProject
    @State private var step: Step?

    /// The first step this project still needs.
    private var firstStep: Step {
        if !guideSeen { return .guide }
        return project.enteredLongestMM == nil ? .size : .scan
    }

    var body: some View {
        switch step ?? firstStep {
        case .guide:
            GuideView {
                step = project.enteredLongestMM == nil ? .size : .scan
                guideSeen = true
            }
        case .size: SizeEntryView(project: project) { step = .scan }
        case .scan: ScanCaptureView(project: project) { step = .answer }
        case .answer: AnswerView(project: project) { step = .scan }
        }
    }
}

/// How to scan, once before the first scan and later from the menu.
struct GuideView: View {
    @Environment(AppModel.self) private var model
    /// nil = opened from the menu, only to read.
    var onDone: (() -> Void)?

    private var steps: [(image: String, title: String, text: String)] {
        [("cube", t("Put it straight on a table"),
          t("Put the printed scan sheet under it: page 1 now, page 2 when it is upside down. Newspaper also works. Take it off any stand, or the stand becomes part of the model. Matt things scan best; shiny or clear things are hard.")),
         ("lightbulb", t("Light from all sides"),
          t("Switch on the room light, and try not to stand between the lamp and the object. The Light button uses the phone's own light.")),
         ("figure.walk", t("Circle 1: walk all the way around"),
          t("Slowly, about 30 cm away. The screen shows how much of the circle is done, and says where to go.")),
         ("arrow.up.circle", t("Circle 2: the same, from higher up"),
          t("Hold the phone higher and look down at it.")),
         ("arrow.up.arrow.down.circle", t("Circle 3: turn it upside down"),
          t("The phone cannot see the side it stands on. Turn it over and walk around once more. If it cannot be turned, you can skip this.")),
         ("pause.circle", t("You can stop at any time"),
          t("Press Pause. Your pictures are kept, and you can go on later."))]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 10) {
                    ThreeCircles(current: nil, color: model.skin.accentColor, size: 64)
                    Text(t("One object, three circles around it. It takes a few minutes."))
                        .font(model.skin.font(.headline))
                        .foregroundStyle(model.skin.textColor)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                ForEach(steps, id: \.image) { step in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: step.image)
                            .font(.system(size: 26))
                            .foregroundStyle(model.skin.accentColor)
                            .frame(width: 36)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(step.title).font(model.skin.font(.headline))
                                .foregroundStyle(model.skin.textColor)
                            Text(step.text).font(model.skin.font())
                                .foregroundStyle(model.skin.textColor.opacity(0.75))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding()
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if let onDone {
                BigButton(t("Next"), action: onDone).padding(.vertical, 10)
                    .frame(maxWidth: .infinity).background(model.skin.backgroundColor)
            }
        }
        .background(model.skin.backgroundColor)
        .navigationTitle(t("How to scan"))
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .primaryAction) { Button(t("Skip"), action: onDone) }
            }
        }
    }
}

/// The languages the app contains; nothing here names a language.
struct LanguageView: View {
    @Environment(AppModel.self) private var model
    private var language: AppLanguage { .shared }

    var body: some View {
        List {
            Section {
                row(t("Same as the phone"), code: nil)
                ForEach(language.available, id: \.self) { row(AppLanguage.ownName($0), code: $0) }
            } footer: {
                Text(t("The camera question and Apple's own words on the scan screen change when the app is next opened."))
            }
        }
        .navigationTitle(t("Language"))
    }

    private func row(_ name: String, code: String?) -> some View {
        Button { language.choice = code } label: {
            HStack {
                Text(name).foregroundStyle(Color.primary)
                Spacer()
                if language.choice == code { Image(systemName: "checkmark").foregroundStyle(model.skin.accentColor) }
            }
        }
    }
}
