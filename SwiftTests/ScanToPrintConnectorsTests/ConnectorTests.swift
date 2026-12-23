// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
//
// XCTest mirror of the connector cases in Sources/selftest/main.swift (the
// selftest executable runs without Xcode; this copy is what Xcode's Test
// navigator and `swift test` run once Xcode is set up).
import XCTest
import ScanToPrintCore
import ScanToPrintCoreTestSupport
@testable import ScanToPrintConnectors

final class ConnectorTests: XCTestCase {

    private func writeSample3MF() throws -> URL {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".3mf")
        var box = SyntheticMeshes.closedBox(sx: 60, sy: 40, sz: 20)
        box = MeshTopology.makeWindingConsistent(box)
        try ThreeMFIO.write(box, to: tmp.path)
        return tmp
    }

    func testFakePrinterPassesTestKitAndNeverPrintsOnSend() async throws {
        let fake = FakePrinterConnector()
        let sample = try writeSample3MF()
        defer { try? FileManager.default.removeItem(at: sample) }

        let failures = await ConnectorTestKit.run(fake, sampleFile: sample)
        XCTAssertEqual(failures, [])
        let printing = await fake.anythingPrinting
        XCTAssertFalse(printing, "send() alone must never print")

        guard let printer = await fake.find().first else { return XCTFail("no fake printer") }
        let job = try await fake.send(sample, to: printer)
        let afterSend = await fake.status(job)
        XCTAssertEqual(afterSend, .sent)
        try await fake.start(job)
        var sawFinished = false
        for _ in 0..<5 {
            if case .finished = await fake.status(job) { sawFinished = true; break }
        }
        XCTAssertTrue(sawFinished)
    }

    func testExampleConnectorPassesTestKit() async throws {
        let spool = FileManager.default.temporaryDirectory.appendingPathComponent("xctest-spool-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: spool) }
        let sample = try writeSample3MF()
        defer { try? FileManager.default.removeItem(at: sample) }
        let failures = await ConnectorTestKit.run(ExampleConnector(spoolDirectory: spool), sampleFile: sample)
        XCTAssertEqual(failures, [])
    }

    func testBambuRoute1RefusesNon3MFAndNeverStarts() async throws {
        let connector = BambuStudioConnector(installedAppPath: { "/pretend/BambuStudio.app" })
        let printers = await connector.find()
        XCTAssertEqual(printers.count, 1)

        let notA3MF = FileManager.default.temporaryDirectory.appendingPathComponent("x.stl")
        try "not a 3mf".write(to: notA3MF, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: notA3MF) }
        do {
            _ = try await connector.send(notA3MF, to: printers[0])
            XCTFail("send() accepted a non-3MF file")
        } catch let error as ConnectorError {
            guard case .wrongFileType = error else { return XCTFail("wrong error: \(error)") }
        }

        do {
            try await connector.start(PrintJob(id: "j", printerID: "p", fileName: "f.3mf"))
            XCTFail("start() must throw manualStart on route 1")
        } catch let error as ConnectorError {
            guard case .manualStart = error else { return XCTFail("wrong error: \(error)") }
        }

        XCTAssertEqual(BambuStudioConnector.url(for: URL(fileURLWithPath: "/tmp/m.3mf"))?.scheme,
                       "bambustudioopen")
        XCTAssertNil(BambuStudioConnector.url(for: URL(fileURLWithPath: "/tmp/m.stl")))
    }

    func testBambuRoute2URLFormAndSlicedOnlyRule() async throws {
        let connector = BambuConnectConnector(installedAppPath: { "/pretend/Bambu Connect.app" })
        let printers = await connector.find()
        XCTAssertEqual(printers.count, 1)

        let unsliced = FileManager.default.temporaryDirectory.appendingPathComponent("y.3mf")
        try "x".write(to: unsliced, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: unsliced) }
        do {
            _ = try await connector.send(unsliced, to: printers[0])
            XCTFail("route 2 accepted an unsliced 3mf")
        } catch let error as ConnectorError {
            guard case .wrongFileType = error else { return XCTFail("wrong error: \(error)") }
        }

        let url = BambuConnectConnector.url(for: URL(fileURLWithPath: "/tmp/part.gcode.3mf"))
        XCTAssertEqual(url?.scheme, "bambu-connect")
        XCTAssertEqual(url?.host, "import-file")
        XCTAssertEqual(url?.query?.contains("version=1.0.0"), true)
        XCTAssertNil(BambuConnectConnector.url(for: URL(fileURLWithPath: "/tmp/part.3mf")))
    }
}
