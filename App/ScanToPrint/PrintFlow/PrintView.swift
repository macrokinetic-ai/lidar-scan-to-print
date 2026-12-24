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
    @State var report: ScanCheckReport?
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
                    Text(t("The Mac needs the real size first."))
                    NavigationLink(t("Type the longest side")) { SizeEntryView(project: project) }
                } else {
                    Button {
                        send()
                    } label: {
                        if sending {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(t("The Mac is building the model..."))
                                Text(t("This can take 10 minutes or more. Keep the app open.")).font(model.skin.font(.caption))
                            }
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

            if let report {
                Section(t("The Mac says")) {
                    Label(report.status == .pass ? t("Enough to print") : t("Not yet"),
                          systemImage: report.status == .pass ? "checkmark.seal.fill" : "xmark.seal.fill")
                        .font(model.skin.font(.headline))
                        .foregroundStyle(report.status == .pass ? AnyShapeStyle(.tint) : AnyShapeStyle(LoadedSkin.openEdgeRed))
                    Text(t(report.advice.rawValue))
                    if report.status == .pass, let doubt = report.sizeDoubt {
                        // Amber, not red: the model can still be printed.
                        Label { Text(t("Check the size before you print: the scan sheet says %1$.0f mm, you typed %2$.0f mm. Measure the longest side again, and the sheet's 100 mm line. If both are right, the scan itself is a little too thin or thick, as happens with plain or shiny things: paper tape with pen marks on it helps.", doubt.sheetMM, doubt.typedMM)) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LoadedSkin.closedByToolAmber)
                        }
                    } else if report.status == .pass, let size = report.dimensionsMM {
                        Text(t("The model is %1$.0f × %2$.0f × %3$.0f mm. Check one more side with a ruler before you print.", size.x, size.y, size.z))
                    }
                    DisclosureGroup(t("Details (in English)")) {
                        Text(report.formatted()).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
            } else if let resultText {
                Section(t("The Mac says")) { Text(resultText) }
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
        resultText = nil
        report = nil
        // The Mac may need many minutes, and a sleeping phone hangs up.
        UIApplication.shared.isIdleTimerDisabled = true
        let projectToSend = project  // capture on the main actor, use off it
        Task.detached {
            do {
                let answer = try MacHelperClient.shared.sendProject(projectToSend, requestBuild: true)
                await MainActor.run {
                    report = answer.flatMap { try? JSONDecoder().decode(ScanCheckReport.self, from: Data($0.utf8)) }
                    resultText = answer ?? t("Sent, but the Mac gave no answer. Look at scan2print on the Mac.")
                    done()
                }
            } catch {
                await MainActor.run {
                    errorText = t("Sending did not work. (%@)", "\(error)")
                    done()
                }
            }
        }
    }

    private func done() {
        sending = false
        UIApplication.shared.isIdleTimerDisabled = false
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
            Section {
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
            } header: {
                Text(t("Macs on this network"))
            } footer: {
                Text(t("Your Mac is not in the list? Keep scan2print pair running on it, use the same Wi-Fi on both, and allow Local Network for this app in Settings."))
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
                    Button(t("Forget this Mac"), role: .destructive) {
                        KeychainToken.forget()
                        status = t("Not connected to your Mac yet.")
                    }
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
                await MainActor.run { status = t("Connected. Now run scan2print serve on the Mac and leave it on.") }
            } catch {
                await MainActor.run { status = t("Connecting did not work. (%@)", "\(error)") }
            }
        }
    }
}
