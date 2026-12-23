// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI

/// Home: the project list. Few words, one main button (BRIEF.md "Look").
struct ProjectListView: View {
    @Environment(AppModel.self) private var model
    @State private var showingNew = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.projects.isEmpty {
                    ContentUnavailableView {
                        Label("No scans yet", systemImage: "cube.transparent")
                    } description: {
                        Text("Scan a thing, hear honestly if it is enough to print, print it.")
                    } actions: {
                        BigButton("New scan") { showingNew = true }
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
                            for index in indexSet { model.deleteProject(model.projects[index]) }
                        }
                    }
                }
            }
            .navigationTitle("Scan to Print")
            .background(model.skin.backgroundColor)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingNew = true } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink("Skins") { SkinPickerView() }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink("Mac helper") { MacPairingView() }
                }
            }
            .alert("New scan", isPresented: $showingNew) {
                TextField("Name (what is it?)", text: $newName)
                Button("Create") {
                    let project = ScanProject(name: newName.isEmpty ? "Scan" : newName)
                    model.addProject(project)
                    newName = ""
                }
                Button("Cancel", role: .cancel) {}
            }
            .overlay(alignment: .bottom) {
                if !model.skin.refusedReasons.isEmpty {
                    Text("Skin refused (back on A): " + model.skin.refusedReasons.joined(separator: "; "))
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
                Text("\(project.imageCount) pictures" +
                     (project.isSyntheticTestData ? " - synthetic test set" : ""))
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
                NavigationLink { ScanCaptureView(project: project) } label: {
                    Label(project.imageCount == 0 ? "Scan (3 passes)" : "Continue the scan",
                          systemImage: "camera.viewfinder")
                }
                NavigationLink { SizeEntryView(project: project) } label: {
                    Label(project.enteredLongestMM.map { String(format: "Size: %.1f mm", $0) } ?? "Size (type the longest side)",
                          systemImage: "ruler")
                }
                NavigationLink { AnswerView(project: project) } label: {
                    Label("Enough to print?", systemImage: "checkmark.seal")
                }
            }
            Section {
                NavigationLink { PrintView(project: project) } label: {
                    Label("Print", systemImage: "printer")
                        .font(model.skin.font(.headline))
                }
            } footer: {
                Text("Print sends the project to the Mac helper for the fine rebuild, " +
                     "then the model opens in Bambu Studio there. Nothing ever goes to " +
                     "the printer without you pressing Print in Bambu Studio yourself.")
            }
        }
        .navigationTitle(project.name)
    }
}
