// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
//
// The Example connector: start here if you want to add your printer.
// "Add your printer in an afternoon" - copy this file into
// Connectors/<YourBrand>/, rename the struct, and fill in the five
// methods for your printer's own local interface (OctoPrint, Moonraker,
// PrusaLink and friends all have open HTTP APIs on the home network).
//
// It is fully working: it "prints" into a folder on disk, so you can watch
// every step behave before you touch a real machine. The connector test
// kit (SwiftTests/ScanToPrintConnectorsTests) runs this same connector
// through the checks every connector must pass.
import Foundation

public struct ExampleConnector: PrinterConnector {

    // 1. A short name. Shown in the app's printer list and the README table.
    public let name = "Example (prints to a folder)"

    /// Where this pretend printer "prints" to. A real connector would hold
    /// its network address or discovery state here instead.
    public let spoolDirectory: URL

    public init(spoolDirectory: URL? = nil) {
        self.spoolDirectory = spoolDirectory
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("example-printer-spool")
    }

    // 2. find(): discover printers you can talk to. Real connectors browse
    //    the local network (Bonjour/mDNS, SSDP) or read a configured
    //    address. NEVER call out to the internet: home network only.
    public func find() async -> [Printer] {
        [Printer(id: "example-1", displayName: "Example printer (a folder)",
                 model: "Folder 3000", connectorName: name)]
    }

    // 3. check(): can send() work right now? Return .notReady with a plain
    //    sentence a person can act on, not an error code.
    public func check(_ printer: Printer) async -> ConnectorReadiness {
        var isDirectory: ObjCBool = false
        let parentExists = FileManager.default.fileExists(
            atPath: spoolDirectory.deletingLastPathComponent().path, isDirectory: &isDirectory)
        if !parentExists {
            return .notReady(reason: "spool folder's parent does not exist: " +
                                     spoolDirectory.deletingLastPathComponent().path)
        }
        return .ready
    }

    // 4. send(): deliver the file. Copy it, upload it, whatever your
    //    printer needs - but NEVER start the print here. The test kit
    //    checks that send() alone leaves the printer idle.
    public func send(_ file: URL, to printer: Printer) async throws -> PrintJob {
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw ConnectorError.fileNotFound(file.path)
        }
        try FileManager.default.createDirectory(at: spoolDirectory, withIntermediateDirectories: true)
        let jobID = UUID().uuidString
        let destination = spoolDirectory.appendingPathComponent("\(jobID)-\(file.lastPathComponent)")
        try FileManager.default.copyItem(at: file, to: destination)
        // The file sits in the spool, NOT "printing": that is the contract.
        return PrintJob(id: jobID, printerID: printer.id, fileName: file.lastPathComponent)
    }

    // 5. start(): begin the print. Only the app's confirmation screen calls
    //    this (printer name, size, time, "is the plate empty?"), never
    //    send(). Here we just drop a marker file next to the job.
    public func start(_ job: PrintJob) async throws {
        let marker = spoolDirectory.appendingPathComponent("\(job.id).started")
        try "started \(Date())\n".write(to: marker, atomically: true, encoding: .utf8)
    }

    // 6. status(): report where the job stands. Real connectors poll their
    //    printer's API; this one looks for the marker file.
    public func status(_ job: PrintJob) async -> PrintJobStatus {
        let marker = spoolDirectory.appendingPathComponent("\(job.id).started")
        if FileManager.default.fileExists(atPath: marker.path) {
            return .printing(percent: nil)
        }
        let anySpooled = (try? FileManager.default.contentsOfDirectory(atPath: spoolDirectory.path))?
            .contains { $0.hasPrefix(job.id) } ?? false
        return anySpooled ? .sent : .unknown
    }
}
