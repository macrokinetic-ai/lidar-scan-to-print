// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI

/// Home: the project list. Few words, one main button (BRIEF.md "Look").
struct ProjectListView: View {
    @Environment(AppModel.self) private var model
    @State private var showingNew = false
    @State private var newName = ""
    @State private var startedProject: ScanProject?
    @State private var toDelete: ScanProject?

    var body: some View {
        NavigationStack {
            Group {
                if model.projects.isEmpty {
                    ContentUnavailableView {
                        Label(t("No scans yet"), systemImage: "cube.transparent")
                    } description: {
                        Text(t("Scan a thing, see if it is enough to print, then print it."))
                    } actions: {
                        BigButton(t("New scan")) { showingNew = true }
                    }
                } else {
                    List {
                        ForEach(model.projects) { project in
                            NavigationLink {
                                ProjectDetailView(project: project)
                            } label: {
                                row(project)
                            }
                        }
                        .onDelete { indexSet in
                            toDelete = indexSet.first.map { model.projects[$0] }
                        }
                    }
                }
            }
            .navigationTitle(t("Scan to Print"))
            // A new scan goes straight on to its first step.
            .navigationDestination(isPresented: Binding(
                get: { startedProject != nil }, set: { if !$0 { startedProject = nil } })) {
                if let startedProject { ScanFlowView(project: startedProject) }
            }
            .background(model.skin.backgroundColor)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingNew = true } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink(t("Skins")) { SkinPickerView() }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink(t("Mac helper")) { MacPairingView() }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink(t("How to scan")) { GuideView() }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink(t("Language")) { LanguageView() }
                }
            }
            .alert(t("New scan"), isPresented: $showingNew) {
                TextField(t("Name (what is it?)"), text: $newName)
                Button(t("Create")) {
                    let project = ScanProject(name: newName.isEmpty ? t("Scan") : newName)
                    model.addProject(project)
                    newName = ""
                    startedProject = project
                }
                Button(t("Cancel"), role: .cancel) {}
            }
            .alert(t("Delete this scan and all its pictures? This cannot be undone."),
                   isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                   presenting: toDelete) { project in
                Button(t("Delete %@", project.name), role: .destructive) { model.deleteProject(project) }
                Button(t("Cancel"), role: .cancel) {}
            }
            .overlay(alignment: .bottom) {
                if !model.skin.refusedReasons.isEmpty {
                    Text(t("This skin cannot be used, so skin A is shown. (%@)", model.skin.refusedReasons.joined(separator: "; ")))
                        .font(.caption)
                        .padding(8)
                        .background(.thinMaterial, in: Capsule())
                        .padding()
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ project: ScanProject) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(project.name).font(model.skin.font(.headline))
                Text(project.isSyntheticTestData ? t("%lld test pictures, not a real scan", project.imageCount)
                     : t("%lld pictures", project.imageCount))
                    .font(model.skin.font(.caption))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let answer = project.lastAnswer {
                Image(systemName: answer.enough ? "checkmark.seal.fill" : "xmark.seal")
                    .foregroundStyle(answer.enough ? model.skin.accentColor : LoadedSkin.openEdgeRed)
            }
        }
    }
}

/// One project: scan, size, answer, print - in the order they get used.
struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    let project: ScanProject

    var body: some View {
        List {
            Section {
                NavigationLink { ScanFlowView(project: project) } label: {
                    Label(project.imageCount == 0 ? t("Start the scan") : t("Continue the scan"),
                          systemImage: "camera.viewfinder")
                }
                NavigationLink { SizeEntryView(project: project) } label: {
                    Label(project.enteredLongestMM.map { t("Size: %.1f mm", $0) } ?? t("Size (type the longest side)"),
                          systemImage: "ruler")
                }
                NavigationLink { AnswerView(project: project) } label: {
                    Label(t("Enough to print?"), systemImage: "checkmark.seal")
                }
            }
            Section {
                NavigationLink { PrintView(project: project) } label: {
                    Label(t("Print"), systemImage: "printer")
                        .font(model.skin.font(.headline))
                }
            } footer: {
                Text(t("Your Mac builds the fine model and opens it in Bambu Studio. Nothing goes to the printer until you press Print there yourself."))
            }
        }
        .navigationTitle(project.name)
    }
}
