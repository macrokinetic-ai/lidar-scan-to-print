// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
/// The words for each check on the answer screen, as a key for the app's
/// String Catalog plus the numbers that go in it. Kept here, without any
/// language, so a test can walk every check and see that each has its text.
public enum CheckText {
    public enum Argument: Equatable, Sendable {
        case count(Int), millimetres(Double), sides([String])
    }
    public struct Reason: Equatable, Sendable {
        public let key: String
        public let arguments: [Argument]
        init(_ key: String, _ arguments: Argument...) { self.key = key; self.arguments = arguments }
    }

    public static func nameKey(_ check: EnoughToPrint.Check) -> String {
        switch check.name {
        case "scan passes": return "Circles"
        case "usable pictures": return "Pictures"
        case "blur": return "Sharpness"
        case "light": return "Light"
        case "bottom": return "Bottom"
        case "low-angle pictures": return "Pictures from below"
        case "all sides seen": return "All sides seen"
        case "under side seen all round": return "Under side seen all round"
        case "closed mesh": return "No holes"
        case "manifold": return "Clean surface"
        case "size against entered": return "Size"
        default: return check.name
        }
    }

    public static func reason(_ check: EnoughToPrint.Check, sides: [String]) -> Reason {
        let measured = check.measured, bar = check.threshold
        let percent = Argument.count(Int(measured * 100))
        let number = Argument.count(Int(measured)), needed = Argument.count(Int(bar))
        switch check.name {
        case "scan passes":
            return check.passed ? Reason("All circles that are needed are done")
                : Reason("%1$lld of %2$lld circles done", number, needed)
        case "usable pictures":
            return check.passed ? Reason("%lld usable pictures", number)
                : Reason("Only %1$lld usable pictures, %2$lld are needed", number, needed)
        case "blur":
            return check.passed ? Reason("%lld%% of the pictures are blurred", percent)
                : Reason("%lld%% of the pictures are blurred. Walk slower", percent)
        case "light":
            return check.passed ? Reason("%lld%% of the pictures are too dark", percent)
                : Reason("%lld%% of the pictures are too dark. Use more light", percent)
        case "bottom":
            if measured >= 1 { return Reason("The bottom is scanned") }
            return check.passed ? Reason("Not scanned, because you chose that. Its shape is a guess")
                : Reason("Not scanned yet. Lay the object on one side, then on its other side")
        case "low-angle pictures", "under side seen all round":
            return check.passed ? Reason("%lld pictures from below", number)
                : Reason("Not seen all the way around (%lld pictures from below). Do the circles with the object on its side again", number)
        case "all sides seen":
            return check.passed ? Reason("The biggest gap in the circle is %lld°", number)
                : Reason("One part was never photographed (a gap of %lld°)", number)
        case "closed mesh":
            return check.passed ? Reason("The model has no holes")
                : Reason("The model has holes here: %@. Scan that side again", .sides(sides))
        case "manifold":
            return check.passed ? Reason("The surface does not cross itself")
                : Reason("The surface crosses itself in %lld places. Scan again", number)
        case "size against entered":
            return check.passed
                ? Reason("The scan says %1$.1f mm, you typed %2$.1f mm", .millimetres(measured), .millimetres(bar))
                : Reason("The scan says %1$.1f mm, but you typed %2$.1f mm. Measure again", .millimetres(measured), .millimetres(bar))
        default: return Reason(check.reason)
        }
    }

    public enum MacAdvice: String, CaseIterable, Sendable {
        case passed = "The model passed every check on the Mac."
        case notChecked = "The Mac could not check the model. Open the details below."
        case addMarks = "The pictures did not fit together: the object looks too much alike on all sides. Stick on small pieces of paper tape with different pen marks, on every side, and scan again."
        case sidesMissing = "Some sides are missing in the pictures. Go on with this scan and walk every circle all the way around."
        case holes = "The model has holes. That happens at shiny, clear or one-colour places. Stick on small pieces of paper tape with pen marks, and scan again."
        case other = "The model did not pass every check on the Mac. Open the details below."
    }

    /// Every side name MeshTopology and CoverageCheck can give.
    public static let sideKeys = ["the bottom", "the top", "the left side", "the right side",
                                  "the front", "the back", "an unclear side"]
}
