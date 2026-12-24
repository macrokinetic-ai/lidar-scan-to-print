// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited

/// One circle around the object, and which circle comes next. Kept out of
/// the camera view so a continued scan can be tested without a camera.
///
/// The plan is: standing, lying on one side, lying on its other side. On
/// made pictures this gave the same accuracy as two standing circles plus
/// one lying (0.35 mm against 0.36 mm), and only this plan sees the
/// underside all round (a gap of 45 degrees against 225).
public enum ScanPass: Int, Codable, Sendable, CaseIterable {
    case around = 1
    /// From higher up: circle 2 when the object cannot lie down.
    case higher
    /// Upside down: only in projects from before the plan above.
    case flipped
    /// One more circle in a scan that already has its circles: for the side
    /// the answer screen named. It never changes which circles are done.
    case extra
    case oneSide
    case otherSide

    public var isLyingDown: Bool { self == .oneSide || self == .otherSide }

    /// The circles this project needs, in order.
    public static func plan(done: Set<ScanPass>, bottomSkippedOnPurpose: Bool) -> [ScanPass] {
        if bottomSkippedOnPurpose {
            // It could lie on one side but not on the other: keep that one.
            return done.contains(.oneSide) && !done.contains(.higher) ? [.around, .oneSide] : [.around, .higher]
        }
        return done.contains(.flipped) ? [.around, .higher, .flipped] : [.around, .oneSide, .otherSide]
    }

    /// The side it stood on was photographed.
    public static func sawBottom(_ done: Set<ScanPass>) -> Bool {
        done.contains(.flipped) || done.isSuperset(of: [.oneSide, .otherSide])
    }

    /// Where a session starts: the first circle the project still misses.
    public static func first(done: Set<ScanPass>, bottomSkippedOnPurpose: Bool) -> ScanPass {
        plan(done: done, bottomSkippedOnPurpose: bottomSkippedOnPurpose).first { !done.contains($0) } ?? .extra
    }

    /// The circle after this one; nil = finish. Circles that are done are
    /// not asked for again, and nobody is sent back in the middle of a scan:
    /// an unfinished circle shows on the answer screen instead.
    public func next(done: Set<ScanPass>, bottomSkippedOnPurpose: Bool) -> ScanPass? {
        let plan = Self.plan(done: done, bottomSkippedOnPurpose: bottomSkippedOnPurpose)
        // After an extra circle only the bottom may still be asked for.
        let here = self == .extra ? 0 : plan.firstIndex(of: self) ?? plan.count
        return plan.dropFirst(here + 1).first { !done.contains($0) }
    }

    /// Projects saved before circles were kept one by one.
    public static func fromOldCount(_ count: Int) -> Set<ScanPass> {
        Set([.around, .higher, .flipped].prefix(max(0, count)))
    }
}
