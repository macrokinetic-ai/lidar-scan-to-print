// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Route 1, the default: "Open in Bambu Studio". The checked 3MF opens in
/// Bambu Studio on the Mac; the person looks at it and presses Print there
/// themselves. Keeps the printer on the Bambu cloud and Bambu Handy.
///
/// How the handover works (BRIEF.md): on the Mac we open the file with the
/// app directly (`open -a "BambuStudio" file.3mf`); the URL form
/// `bambustudioopen://<encoded url of a 3mf>` exists for links (3MF only)
/// and `url(for:)` builds it for the app side.
///
/// This connector NEVER sends anything to the printer and `start` always
/// throws `ConnectorError.manualStart` - pressing Print happens in Bambu
/// Studio, by a person.
public struct BambuStudioConnector: PrinterConnector {
    public let name = "Bambu Studio (route 1)"

    /// Candidate install locations and bundle ids for Bambu Studio.
    static let bundleID = "com.bambulab.bambu-studio"
    static let appPaths = [
        "/Applications/BambuStudio.app",
        "/Applications/Bambu Studio.app",
    ]

    /// Allows tests to pretend the app is (not) installed without touching
    /// /Applications.
    var installedAppPath: () -> String?

    public init() {
        installedAppPath = {
            Self.appPaths.first { FileManager.default.fileExists(atPath: $0) }
        }
    }

    /// For tests: pretend the app is (not) installed without touching /Applications.
    public init(installedAppPath: @escaping () -> String?) {
        self.installedAppPath = installedAppPath
    }

    public func find() async -> [Printer] {
        guard installedAppPath() != nil else { return [] }
        // Route 1's "printer" is Bambu Studio itself: the plate/printer
        // choice happens inside Bambu Studio, not here.
        return [Printer(id: "bambu-studio-app", displayName: "Open in Bambu Studio",
                        model: "Bambu Studio (A1 plate set in the app)", connectorName: name)]
    }

    public func check(_ printer: Printer) async -> ConnectorReadiness {
        if installedAppPath() == nil {
            return .notReady(reason: "Bambu Studio is not installed (bambulab.com -> Software)")
        }
        return .ready
    }

    /// The bambustudioopen:// link form for a 3MF that is reachable by URL.
    /// 3MF only, by Bambu's rule. Percent-encodes the whole file URL.
    public static func url(for fileURL: URL) -> URL? {
        guard fileURL.pathExtension.lowercased() == "3mf" else { return nil }
        let encoded = fileURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return URL(string: "bambustudioopen://\(encoded)")
    }

    public func send(_ file: URL, to printer: Printer) async throws -> PrintJob {
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw ConnectorError.fileNotFound(file.path)
        }
        guard file.pathExtension.lowercased() == "3mf" else {
            throw ConnectorError.wrongFileType(expected: "3mf", got: file.pathExtension)
        }
        guard let appPath = installedAppPath() else {
            throw ConnectorError.appNotInstalled("Bambu Studio")
        }
        #if os(macOS)
        // `open -a <app> <file>` opens the file in the running Bambu Studio
        // (or launches it). It never touches the printer.
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", appPath, file.path]
        try open.run()
        open.waitUntilExit()
        if open.terminationStatus != 0 {
            throw ConnectorError.notImplemented("open exited with \(open.terminationStatus)")
        }
        return PrintJob(id: UUID().uuidString, printerID: printer.id,
                        fileName: file.lastPathComponent)
        #else
        // On the phone, route 1 hands the project to the Mac helper (see
        // ScanToPrintTransfer); Bambu Studio opens on the Mac, not here.
        _ = appPath
        throw ConnectorError.notImplemented("route 1 opens Bambu Studio on the Mac, not on this device")
        #endif
    }

    public func start(_ job: PrintJob) async throws {
        // Route 1 never starts a print. The person presses Print in Bambu
        // Studio after looking at the plate.
        throw ConnectorError.manualStart(inApp: "Bambu Studio")
    }

    public func status(_ job: PrintJob) async -> PrintJobStatus {
        .waitingForHuman("look at the plate in Bambu Studio and press Print there")
    }
}
