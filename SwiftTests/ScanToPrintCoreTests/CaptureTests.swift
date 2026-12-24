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

    func testCircleProgress() {
        for result in CaptureScenarios.circle() { XCTAssertTrue(result.passed, result.name) }
    }

    func testOneHintAtATime() {
        for result in CaptureScenarios.hints() { XCTAssertTrue(result.passed, result.name) }
    }

    func testARealScanAgain() {
        for result in CaptureScenarios.realHints() { XCTAssertTrue(result.passed, result.name) }
    }

    func testHintsDoNotFlicker() {
        for result in CaptureScenarios.steadyHints() { XCTAssertTrue(result.passed, result.name) }
    }

    func testReallyDarkOrOnlyAShadow() {
        for result in CaptureScenarios.light() { XCTAssertTrue(result.passed, result.name) }
    }

    func testScanLog() throws {
        for result in try CaptureScenarios.log() { XCTAssertTrue(result.passed, result.name) }
    }

    func testChineseText() {
        for result in TextScenarios.all() { XCTAssertTrue(result.passed, result.name) }
    }

    func testStandCutAndTwoStepRebuild() {
        for result in RebuildScenarios.all() { XCTAssertTrue(result.passed, result.name) }
    }

    func testRealPlaces() {
        for result in CaptureScenarios.realPlaces() { XCTAssertTrue(result.passed, result.name) }
    }
}
