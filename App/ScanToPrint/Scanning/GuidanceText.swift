// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// One thing to do at a time, in plain words. WHICH one is decided in
/// ScanHint (ScanToPrintCore), from Apple's feedback and the phone's angle.
enum GuidanceText {

    static func circleName(_ pass: ScanPass, in plan: [ScanPass]) -> String {
        guard let index = plan.firstIndex(of: pass) else { return t("One extra circle") }
        return t("Circle %1$lld of %2$lld: %3$@", index + 1, plan.count, position(pass))
    }

    static func position(_ pass: ScanPass) -> String {
        switch pass {
        case .around, .extra: return t("standing")
        case .higher: return t("from higher up")
        case .flipped: return t("upside down")
        case .oneSide: return t("on one side")
        case .otherSide: return t("on its other side")
        }
    }

    static func text(_ hint: ScanHint, pass: ScanPass) -> String {
        switch hint {
        case .pointAtObject: return t("Point the phone back at the object")
        case .slower: return t("Walk more slowly")
        case .further: return t("Step back a little")
        case .closer: return t("Come a little closer")
        case .moreLight: return t("It is dark here. Step aside from the lamp, or switch on more light")
        case .lower: return t("Lower the phone a little")
        case .higher: return t("Hold the phone higher")
        case .goRight: return t("This side is done. Walk to your right")
        case .goLeft: return t("This side is done. Walk to your left")
        case .holdStill: return t("This part is still missing. Hold the phone still for a moment")
        case .distanceGood: return t("The distance is right. Keep walking")
        case .keepGoing:
            return pass == .higher ? t("Good. Hold the phone higher and walk slowly around it")
                : t("Good. Walk slowly around it")
        }
    }
}
