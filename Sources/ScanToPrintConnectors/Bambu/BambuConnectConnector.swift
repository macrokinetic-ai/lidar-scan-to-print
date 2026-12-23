// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Route 2: "Open in Bambu Connect" - Bambu's official hand-off for other
/// software. Takes a SLICED .gcode.3mf (route 1 takes the unsliced,
/// checked 3MF) and opens it in Bambu Connect via
///
///   bambu-connect://import-file?path=...&name=...&version=1.0.0
///
/// (all three values URL-encoded; see wiki.bambulab.com/en/software/bambu-connect).
///
/// *** NOT TESTED. *** Written from Bambu's wiki only (job file Part E:
/// "Route 2 as code, marked not tested"). Nobody has run this against a
/// real Bambu Connect install yet; the README's connector table lists it
/// as "not tested" until someone shows a real print. The open question
/// from BRIEF.md - can Bambu Handy on the phone open a sliced .gcode.3mf
/// from the share sheet? - is also still unanswered (sources disagree);
/// testing that needs the real iPhone.
public struct BambuConnectConnector: PrinterConnector {
    public let name = "Bambu Connect (route 2, not tested)"

    static let appPaths = [
        "/Applications/Bambu Connect.app",
        "/Applications/BambuConnect.app",
    ]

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
        return [Printer(id: "bambu-connect-app", displayName: "Open in Bambu Connect (not tested)",
                        model: "Bambu Connect", connectorName: name)]
    }

    public func check(_ printer: Printer) async -> ConnectorReadiness {
        if installedAppPath() == nil {
            return .notReady(reason: "Bambu Connect is not installed")
        }
        return .notReady(reason: "route 2 is written but has never been tested " +
                                 "against a real Bambu Connect; test it before trusting it")
    }

    /// The documented import URL. `version` is Bambu Connect's URL-scheme
    /// version, fixed at "1.0.0" per the wiki as of Dec 2026.
    public static func url(for fileURL: URL) -> URL? {
        guard fileURL.lastPathComponent.lowercased().hasSuffix(".gcode.3mf") else { return nil }
        var components = URLComponents()
        components.scheme = "bambu-connect"
        components.host = "import-file"
        components.queryItems = [
            URLQueryItem(name: "path", value: fileURL.path),
            URLQueryItem(name: "name", value: fileURL.lastPathComponent),
            URLQueryItem(name: "version", value: "1.0.0"),
        ]
        return components.url
    }

    public func send(_ file: URL, to printer: Printer) async throws -> PrintJob {
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw ConnectorError.fileNotFound(file.path)
        }
        // Route 2 takes a SLICED file only.
        guard file.lastPathComponent.lowercased().hasSuffix(".gcode.3mf") else {
            throw ConnectorError.wrongFileType(expected: "gcode.3mf (sliced)", got: file.lastPathComponent)
        }
        guard installedAppPath() != nil else {
            throw ConnectorError.appNotInstalled("Bambu Connect")
        }
        guard let url = Self.url(for: file) else {
            throw ConnectorError.wrongFileType(expected: "gcode.3mf (sliced)", got: file.lastPathComponent)
        }
        #if os(macOS)
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [url.absoluteString]
        try open.run()
        open.waitUntilExit()
        if open.terminationStatus != 0 {
            throw ConnectorError.notImplemented("open exited with \(open.terminationStatus) - " +
                                                "route 2 is untested; this may be why")
        }
        return PrintJob(id: UUID().uuidString, printerID: printer.id, fileName: file.lastPathComponent)
        #else
        _ = url
        throw ConnectorError.notImplemented("route 2 opens Bambu Connect on the Mac, not on this device")
        #endif
    }

    public func start(_ job: PrintJob) async throws {
        throw ConnectorError.manualStart(inApp: "Bambu Connect")
    }

    public func status(_ job: PrintJob) async -> PrintJobStatus {
        .waitingForHuman("confirm in Bambu Connect (route 2 is not tested)")
    }
}
