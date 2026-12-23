// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// A tiny, dependency-free stand-in for XCTest. Needed because the system
/// Command Line Tools package (no Xcode) does not ship XCTest.framework, so
/// `swift test` cannot run there — see the job report. This lets every
/// ScanToPrintCore rule be checked for real with nothing but `swift run
/// selftest`, both now (Command Line Tools only) and later (with Xcode,
/// where `swift test` also works and exercises the same assertions via
/// ScanToPrintCoreTestSupport).
final class MiniTest {
    private(set) var failures: [String] = []
    private(set) var passCount = 0
    let name: String
    init(_ name: String) { self.name = name }

    func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
        if condition() {
            passCount += 1
        } else {
            failures.append("\(message)  (\((file as NSString).lastPathComponent):\(line))")
        }
    }

    func checkEqual<T: Equatable>(_ a: T, _ b: T, _ message: String, file: String = #file, line: Int = #line) {
        check(a == b, "\(message): expected \(b), got \(a)", file: file, line: line)
    }

    func checkClose(_ a: Double, _ b: Double, accuracy: Double, _ message: String, file: String = #file, line: Int = #line) {
        check(abs(a - b) <= accuracy, "\(message): expected \(b) +/- \(accuracy), got \(a)", file: file, line: line)
    }
}

var allFailures: [String: [String]] = [:]
var allPassCounts: [String: Int] = [:]

func runCase(_ name: String, _ body: (MiniTest) -> Void) {
    let t = MiniTest(name)
    body(t)
    allFailures[name] = t.failures
    allPassCounts[name] = t.passCount
    if t.failures.isEmpty {
        print("ok   \(name)  (\(t.passCount) checks)")
    } else {
        print("FAIL \(name)")
        for f in t.failures { print("       - \(f)") }
    }
}

func selfTestSummaryAndExit() -> Never {
    let total = allPassCounts.values.reduce(0, +)
    let failedCases = allFailures.filter { !$0.value.isEmpty }
    print(String(repeating: "-", count: 64))
    if failedCases.isEmpty {
        print("ALL PASS  (\(allPassCounts.count) cases, \(total) checks)")
        exit(0)
    } else {
        print("FAIL  \(failedCases.count) of \(allPassCounts.count) cases failed")
        exit(1)
    }
}
