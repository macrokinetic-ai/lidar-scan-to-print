// swift-tools-version:5.10
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import PackageDescription

// NOTE for contributors: the iOS app (App/) is NOT a target here. It uses
// iOS-only RealityKit APIs (ObjectCaptureSession) that do not exist on macOS,
// so it cannot be built by `swift build` on a Mac. It is a plain folder of
// Swift source files meant to be dropped into an Xcode "App" project (iOS 17,
// SwiftUI) once Xcode is installed. See App/README.md.
let package = Package(
    name: "ScanToPrint",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        .library(name: "ScanToPrintCore", targets: ["ScanToPrintCore"]),
        .library(name: "ScanToPrintConnectors", targets: ["ScanToPrintConnectors"]),
        .library(name: "ScanToPrintTransfer", targets: ["ScanToPrintTransfer"]),
        .executable(name: "scan2print", targets: ["scan2print"]),
        .executable(name: "selftest", targets: ["selftest"]),
    ],
    targets: [
        .target(name: "ScanToPrintCore"),
        // Test fixtures (synthetic good/bad meshes), shared by the XCTest
        // target below and by `selftest`, which needs no XCTest/Xcode.
        .target(name: "ScanToPrintCoreTestSupport", dependencies: ["ScanToPrintCore"]),
        .target(name: "ScanToPrintConnectors", dependencies: ["ScanToPrintCore"]),
        // Route 1's first hop: pairing + project upload over the home
        // network (phone -> Mac). Shared so the Mac can loopback-test the
        // same client code the app uses.
        .target(name: "ScanToPrintTransfer"),
        .executableTarget(
            name: "scan2print",
            dependencies: ["ScanToPrintCore", "ScanToPrintConnectors", "ScanToPrintTransfer"]
        ),
        // `swift run selftest` - runs the same checks as the XCTest target,
        // but with no dependency on XCTest.framework, so it works under
        // Command Line Tools alone (no Xcode). See job report, Part B.1.
        .executableTarget(
            name: "selftest",
            dependencies: ["ScanToPrintCore", "ScanToPrintCoreTestSupport", "ScanToPrintConnectors", "ScanToPrintTransfer"]
        ),
        // NOTE: Swift tests live under SwiftTests/, not Tests/ or tests/ -
        // this repo's volume is case-insensitive (ExFAT) and already has a
        // top-level tests/ for the Python/Blender suite; Tests/ would
        // silently merge with it on disk.
        .testTarget(name: "ScanToPrintCoreTests",
                    dependencies: ["ScanToPrintCore", "ScanToPrintCoreTestSupport"],
                    path: "SwiftTests/ScanToPrintCoreTests"),
        .testTarget(name: "ScanToPrintConnectorsTests",
                    dependencies: ["ScanToPrintConnectors", "ScanToPrintCoreTestSupport"],
                    path: "SwiftTests/ScanToPrintConnectorsTests"),
    ]
)
