// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Which of the engine's temporary folders one rebuild may remove.
public enum EngineTemp {
    /// Exactly one new folder = ours. More = another program rebuilds at the
    /// same time, and then nothing is removed.
    public static func ours(before: Set<String>, after: Set<String>) -> String? {
        let new = after.subtracting(before)
        guard new.count == 1, let name = new.first, UUID(uuidString: name) != nil else { return nil }
        return name
    }
}
