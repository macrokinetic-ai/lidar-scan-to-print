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
                    Label("Synthetic test set - fine for testing the route, says nothing about a real scan.",
                          systemImage: "testtube.2").font(model.skin.font(.caption))
                }
            }
            Section {
                if !MacHelperClient.shared.isPaired {
                    Text("Not paired with the Mac helper yet.")
                    NavigationLink("Pair with the Mac") { MacPairingView() }
                } else if project.enteredLongestMM == nil {
                    Text("Type the longest side first (Size screen) - the Mac scales the model by it.")
                } else {
                    Button {
                        send()
                    } label: {
                        if sending {
                            ProgressView("Sending + rebuilding on the Mac...")
                        } else {
                            Label("Send to the Mac helper", systemImage: "arrow.up.forward.app")
                                .font(model.skin.font(.headline))
                        }
                    }
                    .disabled(sending)
                }
            } header: {
                Text("Route 1 - Open in Bambu Studio (on the Mac)")
            } footer: {
                Text("The Mac rebuilds at full detail, checks the mesh, scales it, writes " +
                     "3MF + STL and opens Bambu Studio. Nothing is sent to the printer: " +
                     "you press Print in Bambu Studio after looking at the plate.")
            }

            if let resultText {
                Section("Mac helper says") { Text(resultText).font(.caption.monospaced()) }
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(LoadedSkin.openEdgeRed) }
            }
        }
        .navigationTitle("Print")
    }

    private func send() {
        sending = true
        errorText = nil
        let projectToSend = project  // capture on the main actor, use off it
        Task.detached {
            do {
                let report = try MacHelperClient.shared.sendProject(projectToSend, requestBuild: true)
                await MainActor.run {
                    resultText = report ?? "sent; the Mac did not run a build (serve without --build?)"
                    sending = false
                }
            } catch {
                await MainActor.run {
                    errorText = "\(error)"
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
            Section("On the Mac") {
                Text("Run `scan2print pair` in Terminal. It shows a 6-digit code.")
            }
            Section("Macs found on this network") {
                if client.foundMacs.isEmpty {
                    HStack { ProgressView(); Text("Looking (Bonjour)...") }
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
                Section("The code on the Mac's screen") {
                    TextField("6-digit code", text: $code).keyboardType(.numberPad)
                    Button("Pair") { pair() }.disabled(code.count != 6)
                }
            }
            if client.isPaired {
                Section {
                    Label("Paired", systemImage: "checkmark.seal.fill")
                    Button("Forget this Mac", role: .destructive) { KeychainToken.forget() }
                }
            }
            if let status { Section { Text(status) } }
        }
        .navigationTitle("Mac helper")
        .onAppear { client.startBrowsing() }
        .onDisappear { client.stopBrowsing() }
    }

    private func pair() {
        guard let mac = selected else { return }
        status = "pairing..."
        let pairingClient = client   // capture on the main actor
        let pairingCode = code
        Task.detached {
            do {
                let (host, port) = try await pairingClient.resolve(mac)
                try pairingClient.pair(host: host, port: port, code: pairingCode)
                await MainActor.run { status = "Paired. The token is in the Keychain." }
            } catch {
                await MainActor.run { status = "Pairing failed: \(error)" }
            }
        }
    }
}
