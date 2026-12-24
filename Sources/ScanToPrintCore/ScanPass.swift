// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited

/// One circle around the object, and which circle comes next. Kept out of
/// the camera view so a continued scan can be tested without a camera.
public enum ScanPass: Int, Codable, Sendable, CaseIterable {
    case around = 1, higher, flipped
    /// One more circle in a scan that already has its three: for the side
    /// the answer screen named. It never changes which circles are done.
    case extra

    /// Where a session starts: the first circle the project still misses.
    /// "Cannot turn it over" was chosen = do not start by asking for it.
    public static func first(done: Set<ScanPass>, bottomSkippedOnPurpose: Bool) -> ScanPass {
        let wanted: [ScanPass] = bottomSkippedOnPurpose ? [.around, .higher] : [.around, .higher, .flipped]
        return wanted.first { !done.contains($0) } ?? .extra
    }

    /// The circle after this one; nil = finish. Circles that are done are
    /// not asked for again, and nobody is sent back in the middle of a scan:
    /// an unfinished circle shows on the answer screen instead.
    public func next(done: Set<ScanPass>, bottomSkippedOnPurpose: Bool) -> ScanPass? {
        switch self {
        case .around, .higher:
            let wanted: [ScanPass] = bottomSkippedOnPurpose ? [.higher] : [.higher, .flipped]
            return wanted.first { $0.rawValue > rawValue && !done.contains($0) }
        case .flipped: return nil
        case .extra: return done.contains(.flipped) || bottomSkippedOnPurpose ? nil : .flipped
        }
    }

    /// Projects saved before circles were kept one by one.
    public static func fromOldCount(_ count: Int) -> Set<ScanPass> {
        Set([.around, .higher, .flipped].prefix(max(0, count)))
    }
}
