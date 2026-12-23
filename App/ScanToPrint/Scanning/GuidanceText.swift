// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
#if canImport(RealityKit) && !targetEnvironment(simulator)
// BOTH imports are needed: ObjectCaptureSession lives in the
// RealityKit x SwiftUI cross-import overlay (_RealityKit_SwiftUI), which
// only loads when RealityKit AND SwiftUI are imported together.
import RealityKit
import SwiftUI
#endif

/// One big instruction at a time, built from ObjectCaptureSession's REAL
/// feedback states (BRIEF.md Part 1: "Move left / Slower / Closer /
/// Further / More light / Turn it over") - never a guess.
enum GuidanceText {

    static func passTitle(_ passNumber: Int) -> String {
        switch passNumber {
        case 1: return "Walk around it slowly"
        case 2: return "Again, from higher up"
        default: return "Turned over - all the way around again"
        }
    }

    #if canImport(RealityKit) && !targetEnvironment(simulator)
    @available(iOS 17.0, *)
    static func instruction(state: ObjectCaptureSession.CaptureState,
                            feedback: Set<ObjectCaptureSession.Feedback>,
                            passNumber: Int) -> String {
        // The strongest problem wins; one line only.
        if feedback.contains(.movingTooFast) { return "Slower" }
        if feedback.contains(.environmentLowLight) { return "More light" }
        if feedback.contains(.objectTooClose) { return "Further away" }
        if feedback.contains(.objectTooFar) { return "Closer" }
        if feedback.contains(.environmentTooDark) { return "Much more light" }
        if feedback.contains(.outOfFieldOfView) { return "Point back at the object" }
        if feedback.contains(.objectNotFlippable) { return "If it cannot be turned, choose 'leave the bottom open'" }

        switch state {
        case .initializing: return "Getting ready..."
        case .ready: return "Stand the object on a clear surface"
        case .detecting: return "Fit the box around the object"
        case .capturing: return passTitle(passNumber)
        case .finishing: return "Saving..."
        case .completed: return "Done"
        case .failed: return "Scan failed"
        @unknown default: return ""
        }
    }
    #endif
}
