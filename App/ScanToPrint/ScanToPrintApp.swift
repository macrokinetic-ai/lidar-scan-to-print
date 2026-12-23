// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI

/// Scan to Print - scan a thing with the iPhone/iPad, hear honestly whether
/// the data is enough to print, and send it to the Mac helper for the fine
/// rebuild (print route 1). iOS 17+, iPhone and iPad.
///
/// In the Simulator there is no camera and no LiDAR, and Object Capture
/// does not run there: the scan screen offers the MADE (synthetic) picture
/// sets instead - see SimulatorCapture.swift and the job file's 12:25 note.
@main
struct ScanToPrintApp: App {
    @State private var model = AppModel()

    /// DEBUG screenshot tour (see TourView.swift): `-tour answer -skin C
    /// -tourSet pony-good` opens that one screen with that skin and set.
    private var tourScreen: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "tour")
        #else
        return nil
        #endif
    }

    init() {
        #if DEBUG
        if let skin = UserDefaults.standard.string(forKey: "skin") {
            model.skinChoice = skin
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let tourScreen {
                    TourView(screen: tourScreen,
                             setName: UserDefaults.standard.string(forKey: "tourSet"))
                } else {
                    ProjectListView()
                }
                #else
                ProjectListView()
                #endif
            }
            .environment(model)
            .tint(model.skin.accentColor)
            .preferredColorScheme(model.skin.prefersDark ? .dark : .light)
        }
    }
}
