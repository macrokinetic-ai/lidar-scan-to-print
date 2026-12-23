// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// A fake printer to test ANY connector workflow without a real machine
/// (BRIEF.md: "a fake printer to test without any real machine"). It is a
/// complete in-memory connector: files "arrive", jobs "print" when started
/// and "finish" after a set number of status polls. Tests use it to drive
/// the whole send -> confirm -> start -> status loop, and to prove that
/// nothing prints without `start`. An actor, so its state is safe to poke
/// from any async test without locks.
public actor FakePrinterConnector: PrinterConnector {
    public nonisolated let name = "Fake printer (tests only)"

    public struct ReceivedFile: Equatable, Sendable {
        public var fileName: String
        public var byteCount: Int
    }

    private var received: [String: ReceivedFile] = [:] // job id -> file
    private var started: Set<String> = []
    private var pollsSinceStart: [String: Int] = [:]
    /// How many status() polls after start() before the job reads .finished.
    private var pollsUntilFinished = 3
    /// Simulates a printer that is off / unreachable.
    private var pretendUnreachable = false

    public init() {}

    public func setPollsUntilFinished(_ n: Int) { pollsUntilFinished = n }
    public func setUnreachable(_ unreachable: Bool) { pretendUnreachable = unreachable }

    public func find() async -> [Printer] {
        if pretendUnreachable { return [] }
        return [Printer(id: "fake-1", displayName: "Fake A1", model: "FAKE-A1",
                        connectorName: name)]
    }

    public func check(_ printer: Printer) async -> ConnectorReadiness {
        pretendUnreachable ? .notReady(reason: "the fake printer is switched off") : .ready
    }

    public func send(_ file: URL, to printer: Printer) async throws -> PrintJob {
        if pretendUnreachable { throw ConnectorError.notImplemented("fake printer unreachable") }
        guard let data = FileManager.default.contents(atPath: file.path) else {
            throw ConnectorError.fileNotFound(file.path)
        }
        let job = PrintJob(id: UUID().uuidString, printerID: printer.id,
                           fileName: file.lastPathComponent)
        received[job.id] = ReceivedFile(fileName: file.lastPathComponent, byteCount: data.count)
        return job
    }

    public func start(_ job: PrintJob) async throws {
        guard received[job.id] != nil else { throw ConnectorError.fileNotFound(job.fileName) }
        started.insert(job.id)
        pollsSinceStart[job.id] = 0
    }

    public func status(_ job: PrintJob) async -> PrintJobStatus {
        guard received[job.id] != nil else { return .unknown }
        guard started.contains(job.id) else { return .sent }
        let polls = (pollsSinceStart[job.id] ?? 0) + 1
        pollsSinceStart[job.id] = polls
        if polls >= pollsUntilFinished { return .finished }
        return .printing(percent: min(99, polls * 100 / pollsUntilFinished))
    }

    // Test hooks ----------------------------------------------------------

    /// Did anything start printing? The safety tests use this to prove
    /// send() alone never prints.
    public var anythingPrinting: Bool { !started.isEmpty }

    public var receivedFiles: [ReceivedFile] { Array(received.values) }
}
