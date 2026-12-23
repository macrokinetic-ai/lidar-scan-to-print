// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import XCTest
import ScanToPrintCoreTestSupport

final class CaptureTests: XCTestCase {
    func testEverySessionGetsItsOwnFoldersAndNoPictureIsLost() throws {
        for result in try CaptureScenarios.folders() { XCTAssertTrue(result.passed, result.name) }
    }

    func testSkippedBottomNeedsTwoPassesAndEasesNothingElse() {
        for result in CaptureScenarios.skippedBottom() { XCTAssertTrue(result.passed, result.name) }
    }

    func testSkippedBottomOnTheMac() {
        for result in CaptureScenarios.skippedBottomOnMac() { XCTAssertTrue(result.passed, result.name) }
    }

    func testPassOrderForNewAndContinuedScans() {
        for result in CaptureScenarios.passes() { XCTAssertTrue(result.passed, result.name) }
    }
}
