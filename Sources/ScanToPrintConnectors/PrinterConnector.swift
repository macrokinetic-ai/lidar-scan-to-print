// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// One connector per printer family, one file (or folder) per connector, in
/// Connectors/. This is the protocol from BRIEF.md ("Connectors are the
/// second thing other people can add"):
///
///   name, find() -> [Printer], check(printer) -> ready / why not,
///   send(file, printer), start(job), status(job)
///
/// Rules every connector must keep (they are tested by ConnectorTestKit):
/// - A connector never slices. It only ever sees the already-sliced file
///   (or, for "open in another app" routes, the checked 3MF) and its own
///   printer's settings.
/// - `send` never starts a print. Only `start` does, and the app calls
///   `start` only after a human tap that shows printer, size, time and
///   "is the plate empty?".
/// - Access codes go in the Keychain, never in files or UserDefaults.
/// - Home network only. Nothing goes through our servers.
public protocol PrinterConnector {
    /// Short human name shown in the app's printer list, e.g. "Bambu Studio".
    var name: String { get }

    /// Look for printers this connector can talk to. For "open in another
    /// app" routes (Bambu route 1 and 2) this is the installed app, not a
    /// network printer. Must be quick; may return [].
    func find() async -> [Printer]

    /// Can `send` work right now? Returns .ready, or a plain-language
    /// reason why not ("Bambu Studio is not installed", "printer is off").
    func check(_ printer: Printer) async -> ConnectorReadiness

    /// Hand the file over (upload it, or open it in the target app).
    /// NEVER starts a print. Returns a job handle for `start`/`status`.
    func send(_ file: URL, to printer: Printer) async throws -> PrintJob

    /// Start the job. Only ever called after the human confirmation tap.
    /// Connectors for "open in another app" routes must throw
    /// `ConnectorError.manualStart` - the person presses Print in that app.
    func start(_ job: PrintJob) async throws

    /// Where the job stands, best effort.
    func status(_ job: PrintJob) async -> PrintJobStatus
}

/// A printer (or a target app standing in for one) that a connector found.
public struct Printer: Equatable, Sendable {
    public var id: String
    public var displayName: String
    public var model: String
    public var connectorName: String

    public init(id: String, displayName: String, model: String, connectorName: String) {
        self.id = id
        self.displayName = displayName
        self.model = model
        self.connectorName = connectorName
    }
}

public enum ConnectorReadiness: Equatable, Sendable {
    case ready
    case notReady(reason: String)
}

public struct PrintJob: Equatable, Sendable {
    public var id: String
    public var printerID: String
    public var fileName: String
    public init(id: String, printerID: String, fileName: String) {
        self.id = id
        self.printerID = printerID
        self.fileName = fileName
    }
}

public enum PrintJobStatus: Equatable, Sendable {
    case sent
    case waitingForHuman(String) // e.g. "press Print in Bambu Studio"
    case printing(percent: Int?)
    case finished
    case failed(String)
    case unknown
}

public enum ConnectorError: Error, Equatable, CustomStringConvertible {
    /// This route hands over to another app; the person starts the print
    /// there. `start` must never pretend to work.
    case manualStart(inApp: String)
    case appNotInstalled(String)
    case fileNotFound(String)
    case wrongFileType(expected: String, got: String)
    case notImplemented(String)

    public var description: String {
        switch self {
        case .manualStart(let app):
            return "this route never starts the print itself: press Print in \(app)"
        case .appNotInstalled(let app): return "\(app) is not installed"
        case .fileNotFound(let p): return "file not found: \(p)"
        case .wrongFileType(let expected, let got):
            return "wrong file type: expected \(expected), got \(got)"
        case .notImplemented(let what): return "\(what) is not implemented"
        }
    }
}
