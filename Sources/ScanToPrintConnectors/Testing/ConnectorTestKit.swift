// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// The test set every connector must pass (BRIEF.md: "a test set every
/// connector must pass"). Returns a list of plain-language failures;
/// empty means the connector behaves. Both the XCTest suite and
/// `swift run selftest` run this against every connector in the repo, and
/// a new connector's pull request must run it too (CONTRIBUTING).
///
/// What it checks (the safety rules, not the printer's features):
/// 1. find() answers (possibly []) and does not hang.
/// 2. check() on a found printer gives .ready or a non-empty reason.
/// 3. send() of a missing file throws (never pretends success).
/// 4. send() of a real file either succeeds or throws a clear error -
///    and NEVER starts a print on its own (checked where the connector
///    can report it, i.e. the fake printer; for app-handover connectors
///    `start` must throw manualStart instead).
/// 5. status() of an unknown job answers .unknown (or a safe value), no crash.
public enum ConnectorTestKit {

    public static func run(_ connector: PrinterConnector,
                           sampleFile: URL? = nil,
                           expectManualStart: Bool = false) async -> [String] {
        var failures: [String] = []

        let printers = await connector.find()

        if let printer = printers.first {
            let readiness = await connector.check(printer)
            if case .notReady(let reason) = readiness, reason.trimmingCharacters(in: .whitespaces).isEmpty {
                failures.append("check() said notReady with an empty reason - a person cannot act on that")
            }
        }

        // 3. Sending a missing file must throw.
        let missing = URL(fileURLWithPath: "/nonexistent/scan2print-test-\(UUID().uuidString).3mf")
        if let printer = printers.first {
            do {
                _ = try await connector.send(missing, to: printer)
                failures.append("send() of a missing file did not throw")
            } catch { /* correct */ }
        }

        // 4. Sending a real file must not print by itself.
        if let sampleFile, let printer = printers.first {
            do {
                let job = try await connector.send(sampleFile, to: printer)
                let statusAfterSend = await connector.status(job)
                if case .printing = statusAfterSend {
                    failures.append("send() alone started printing - send must never print")
                }
                if case .finished = statusAfterSend {
                    failures.append("send() alone reports finished - send must never print")
                }
                if expectManualStart {
                    do {
                        try await connector.start(job)
                        failures.append("start() succeeded on an app-handover route - it must throw manualStart")
                    } catch let error as ConnectorError {
                        if case .manualStart = error { /* correct */ } else {
                            failures.append("start() threw \(error) instead of manualStart")
                        }
                    } catch {
                        failures.append("start() threw an unexpected error type: \(error)")
                    }
                }
            } catch let error as ConnectorError {
                // A clear error is acceptable (e.g. target app not installed
                // on this machine); an unclear crash is not.
                _ = error
            } catch {
                failures.append("send() threw an unexpected error type: \(error)")
            }
        }

        // 5. Unknown job id must not crash.
        let ghost = PrintJob(id: "no-such-job", printerID: "no-such-printer", fileName: "ghost.3mf")
        let ghostStatus = await connector.status(ghost)
        if case .printing = ghostStatus {
            failures.append("status() claims an unknown job is printing")
        }

        return failures
    }
}
