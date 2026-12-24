// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// The Print button. Route 1 only in this version: project -> Mac helper
/// over the home network -> fine rebuild -> Bambu Studio opens there with
/// the model on the plate. He looks and presses Print HIMSELF; this app
/// never starts a print. (Routes 2/3 are connector code on the Mac side;
/// the app shows only routes that work for the chosen printer - today
/// that is route 1 or nothing.)
struct PrintView: View {
    @Environment(AppModel.self) private var model
    let project: ScanProject

    @State private var sending = false
    @State private var resultText: String?
    @State private var errorText: String?

    var body: some View {
        List {
            if project.isSyntheticTestData {
                Section {
                    Label(t("Test pictures made on a computer, not a real scan"),
                          systemImage: "testtube.2").font(model.skin.font(.caption))
                }
            }
            Section {
                if !MacHelperClient.shared.isPaired {
                    Text(t("Not connected to your Mac yet."))
                    NavigationLink(t("Connect to the Mac")) { MacPairingView() }
                } else if project.enteredLongestMM == nil {
                    Text(t("Type the longest side first, under Size."))
                } else {
                    Button {
                        send()
                    } label: {
                        if sending {
                            ProgressView(t("The Mac is building the model..."))
                        } else {
                            Label(t("Send to the Mac"), systemImage: "arrow.up.forward.app")
                                .font(model.skin.font(.headline))
                        }
                    }
                    .disabled(sending)
                }
            } header: {
                Text(t("Open in Bambu Studio on the Mac"))
            } footer: {
                Text(t("Your Mac builds the fine model and opens it in Bambu Studio. Nothing goes to the printer until you press Print there yourself."))
            }

            if let resultText {
                Section(t("The Mac says")) { Text(resultText).font(.caption.monospaced()) }
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(LoadedSkin.openEdgeRed) }
            }
        }
        .navigationTitle(t("Print"))
    }

    private func send() {
        sending = true
        errorText = nil
        let projectToSend = project  // capture on the main actor, use off it
        Task.detached {
            do {
                let report = try MacHelperClient.shared.sendProject(projectToSend, requestBuild: true)
                await MainActor.run {
                    resultText = report ?? t("Sent. The Mac did not build the model: start the helper there with --build.")
                    sending = false
                }
            } catch {
                await MainActor.run {
                    errorText = t("Sending did not work. (%@)", "\(error)")
                    sending = false
                }
            }
        }
    }
}

/// Pairing screen: find Macs via Bonjour, type the code scan2print shows.
struct MacPairingView: View {
    @Environment(AppModel.self) private var model
    @State private var client = MacHelperClient.shared
    @State private var code = ""
    @State private var selected: MacHelperClient.FoundMac?
    @State private var status: String?

    var body: some View {
        Form {
            Section(t("On the Mac")) {
                Text(t("Run scan2print pair in Terminal. It shows a 6-digit code."))
            }
            Section(t("Macs on this network")) {
                if client.foundMacs.isEmpty {
                    HStack { ProgressView(); Text(t("Looking...")) }
                }
                ForEach(client.foundMacs) { mac in
                    Button {
                        selected = mac
                    } label: {
                        HStack {
                            Text(mac.name)
                            Spacer()
                            if selected == mac { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            if selected != nil {
                Section(t("The code on the Mac's screen")) {
                    TextField(t("6-digit code"), text: $code).keyboardType(.numberPad)
                    Button(t("Connect")) { pair() }.disabled(code.count != 6)
                }
            }
            if client.isPaired {
                Section {
                    Label(t("Connected"), systemImage: "checkmark.seal.fill")
                    Button(t("Forget this Mac"), role: .destructive) { KeychainToken.forget() }
                }
            }
            if let status { Section { Text(status) } }
        }
        .navigationTitle(t("Mac helper"))
        .onAppear { client.startBrowsing() }
        .onDisappear { client.stopBrowsing() }
    }

    private func pair() {
        guard let mac = selected else { return }
        status = t("Connecting...")
        let pairingClient = client   // capture on the main actor
        let pairingCode = code
        Task.detached {
            do {
                let (host, port) = try await pairingClient.resolve(mac)
                try pairingClient.pair(host: host, port: port, code: pairingCode)
                await MainActor.run { status = t("Connected") }
            } catch {
                await MainActor.run { status = t("Connecting did not work. (%@)", "\(error)") }
            }
        }
    }
}
