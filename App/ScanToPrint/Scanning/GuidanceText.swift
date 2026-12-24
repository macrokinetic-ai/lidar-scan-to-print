// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ScanToPrintCore

/// One thing to do at a time, in plain words. WHICH one is decided in
/// ScanHint (ScanToPrintCore), from Apple's feedback and the phone's angle.
enum GuidanceText {

    static func circleName(_ pass: ScanPass) -> String {
        switch pass {
        case .around: return t("Circle 1 of 3")
        case .higher: return t("Circle 2 of 3, from higher up")
        case .flipped: return t("Circle 3 of 3, upside down")
        case .extra: return t("One extra circle")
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
