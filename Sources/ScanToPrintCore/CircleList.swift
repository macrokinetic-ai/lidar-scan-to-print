// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Which circle each picture of one capture session belongs to. The app
/// writes it next to the pictures ("scan-001-circles.json"), so the Mac
/// knows how the object lay without having to guess it from the pictures.
public struct CircleList: Codable, Sendable, Equatable {
    public static let fileName = "circles.json"
    /// `ScanPass` numbers, in the order the pictures were taken.
    public var circles: [Int]
    /// Gravity per picture, only for made pictures: a phone writes it into
    /// the picture itself.
    public var gravity: [[Double]]?

    public init(circles: [Int], gravity: [[Double]]? = nil) { self.circles = circles; self.gravity = gravity }

    /// Every way the object can lie is one position; standing is the first.
    public static func position(of circle: Int) -> Int {
        switch ScanPass(rawValue: circle) {
        case .oneSide: return 1
        case .otherSide: return 2
        case .flipped: return 3
        default: return 0
        }
    }

    /// Pictures to leave out: an older scan without a list, in a project whose
    /// listed pictures already show the object standing and on both sides. The
    /// first real project was like that: the old pictures had a stand in them,
    /// and mixed in they also hid which way the object lay.
    public static func leftOver(circleOf: [String: Int], pictures: [String]) -> Set<String> {
        let without = Set(pictures).subtracting(circleOf.keys)
        guard Set(circleOf.values.map(position)).isSuperset(of: [0, 1, 2]) else { return [] }
        return without
    }

    /// Picture name -> its place in the list, for the list whose file is
    /// called `<prefix>circles.json`. The last pictures can be written after
    /// the list, or not at all, so a few more or less are fine. Empty when
    /// the numbers do not match: then the list says nothing.
    public func names(listFile: String, pictures: [String]) -> [String: Int] {
        let own = pictures.filter { $0.hasPrefix(listFile.dropLast(Self.fileName.count)) }.sorted()
        guard listFile.hasSuffix(Self.fileName), !circles.isEmpty,
              abs(own.count - circles.count) <= 3 else { return [:] }
        return Dictionary(uniqueKeysWithValues: own.enumerated().map { ($1, min($0, circles.count - 1)) })
    }
}
