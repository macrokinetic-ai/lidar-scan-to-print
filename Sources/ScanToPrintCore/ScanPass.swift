// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited

/// One ring around the object, and which ring comes next. Kept out of the
/// camera view so a continued scan can be tested without a camera.
public enum ScanPass: Int, Sendable {
    case around = 1, higher, flipped
    /// One more ring in a scan that already has its passes: for the side
    /// the answer screen named. It never changes the number of passes done.
    case extra

    /// Where a session starts: at the first pass the project still misses.
    public static func first(passesCompleted: Int, bottomSkippedOnPurpose: Bool) -> ScanPass {
        switch passesCompleted {
        case ..<1: return .around
        case 1: return .higher
        // "Cannot turn it over" was chosen: do not start by asking for it.
        case 2: return bottomSkippedOnPurpose ? .extra : .flipped
        default: return .extra
        }
    }

    /// The project's number of passes once this ring is complete. Never lower.
    public func passesCompleted(before: Int) -> Int {
        self == .extra ? before : max(before, rawValue)
    }

    /// The ring to offer after this one; nil = nothing is missing, finish.
    public func next(passesCompleted: Int) -> ScanPass? {
        switch self {
        case .around: return .higher
        case .higher: return .flipped
        case .flipped: return nil
        case .extra: return passesCompleted >= EnoughToPrint.minimumPasses ? nil : .flipped
        }
    }
}
