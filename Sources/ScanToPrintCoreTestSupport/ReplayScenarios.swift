// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// The second real scan again, through the hint rules as they are now. It
/// shows what the screen would have said to the same walk; a person who
/// reads other hints would of course have walked another way.
public enum ReplayScenarios {
    public struct Circle {
        public var pass: ScanPass
        public var seconds = 0.0
        /// Seconds each hint was on the screen, and how often it changed.
        public var shown: [ScanHint: Double] = [:]
        public var changes = 0
        /// "Walk left" right after "walk right", or the other way round.
        public var turnedBack = 0
        /// The phone was too high for the circle / of that, not told so.
        public var tooHigh = 0.0, tooHighUntold = 0.0
        /// Pictures, how many of them counted, and moments for the app's own shutter.
        public var pictures = 0, counted = 0, ownShutter = 0
        /// Seconds until the circle left 0%.
        public var first: Double?
        public var line: String {
            let hints = shown.sorted { $0.value > $1.value }.map { String(format: "%@ %.0f", $0.key.rawValue, $0.value) }
            return String(format: "%@: %.0f s, %d changes, %d times turned back; too high %.0f s, untold %.0f s; %d of %d pictures count, first after %.0f s; own shutter %d; ",
                          "\(pass)", seconds, changes, turnedBack, tooHigh, tooHighUntold, counted, pictures, first ?? -1, ownShutter) + hints.joined(separator: ", ")
        }
    }

    public static func replay() -> [Circle] {
        var events: [(at: Double, kind: String, numbers: [Double])] = []
        for event in RealScanLog.text.split(whereSeparator: { $0 == "," || $0 == "\n" }) {
            let words = event.split(separator: " ")
            guard words.count > 1, let at = Double(words[0]) else { continue }
            events.append((at, String(words[1]), words.dropFirst(2).compactMap { Double($0) }))
        }
        let places = events.filter { $0.kind == "p" || $0.kind == "s" }
        var circles: [Circle] = [], feedback = 0
        var next = 0
        for (index, begin) in events.filter({ $0.kind == "b" }).enumerated() {
            let end = events.first { $0.kind == "e" && $0.at > begin.at }!.at
            var circle = Circle(pass: [.around, .oneSide, .otherSide][index]), progress = CircleProgress(pass: circle.pass)
            var filter = HintFilter(), before = ScanHint.keepGoing, way: ScanHint?
            var lastPicture = begin.at, lastProgress = begin.at, lastOwn = begin.at
            circle.seconds = end - begin.at
            for now in stride(from: begin.at, to: end, by: 0.15) {
                while next < events.count, events[next].at <= now {
                    let e = events[next]; next += 1
                    if e.kind == "f" { feedback = Int(e.numbers[0]) }
                    guard e.kind == "s", e.at >= begin.at else { continue }
                    circle.pictures += 1
                    lastPicture = now
                    if progress.heights.contains(e.numbers[1]) { circle.counted += 1 }
                    if progress.addPicture(azimuthDeg: e.numbers[0], elevationDeg: e.numbers[1]) {
                        lastProgress = now
                        if circle.first == nil { circle.first = now - begin.at }
                    }
                }
                let a = places.last { $0.at <= now } ?? places[0], b = places.first { $0.at > now } ?? a
                let part = b.at > a.at ? (now - a.at) / (b.at - a.at) : 0
                let turn = (b.numbers[0] - a.numbers[0]).remainder(dividingBy: 360)
                let azimuth = a.numbers[0] + part * turn, height = a.numbers[1] + part * (b.numbers[1] - a.numbers[1])
                let signals = signals(feedback)
                let hint = filter.update(ScanHint.now(signals: signals, progress: progress, azimuthDeg: azimuth, elevationDeg: height,
                                                      secondsSinceProgress: now - lastProgress, secondsSincePicture: now - lastPicture, way: way), at: now)
                circle.shown[hint, default: 0] += 0.15
                if hint != before {
                    circle.changes += 1; before = hint
                    if hint == .goLeft || hint == .goRight {
                        if let way, way != hint { circle.turnedBack += 1 }
                        way = hint
                    }
                }
                if height > progress.heights.upperBound {
                    circle.tooHigh += 0.15
                    if hint != .lower { circle.tooHighUntold += 0.15 }
                }
                if now - lastOwn > 1.5, ScanHint.shouldTakePicture(signals: signals, progress: progress, azimuthDeg: azimuth,
                                                                   elevationDeg: height, secondsSincePicture: now - lastPicture) {
                    circle.ownShutter += 1; lastOwn = now
                }
            }
            circles.append(circle)
        }
        return circles
    }

    static func signals(_ f: Int) -> ScanHint.Signals {
        .init(tooFast: f & 4 != 0, tooClose: f & 2 != 0, tooFar: f & 16 != 0, notInView: f & 8 != 0, notDetected: f & 1 != 0)
    }
}
