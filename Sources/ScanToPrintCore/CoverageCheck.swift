// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Coverage from the CAMERA POSITIONS alone (job 2, point 4). Needed
/// because Apple's reconstruction closes holes by itself: a side that was
/// never photographed comes back as smooth, watertight, invented surface,
/// so no mesh check can catch it. Where the cameras actually were can.
///
/// Positions must be Z-up and in the same frame as the mesh (scan2print
/// converts PhotogrammetrySession's Y-up world before calling this), taken
/// relative to the object's bounding-box centre.
///
/// The bars (set by the job-2 experiment, where 6 pictures from below left
/// a ~2 mm bulge on the unseen bottom edge - see the report):
/// - walk-around band (elevation -30..+70 deg): the largest contiguous
///   azimuth gap must be <= 60 deg, or one side was never photographed.
/// - low band (elevation <= -10 deg): at least 12 pictures, and their own
///   largest azimuth gap <= 120 deg - a full ring from below, not a few
///   shots. 6 shots at -75 deg passed nothing between -75 and +15 and
///   measurably bulged; two low rings fixed it.
public enum CoverageCheck {

    public struct CameraSample: Codable, Sendable {
        public var azimuthDeg: Double   // 0..360, atan2(y, x)
        public var elevationDeg: Double // -90..+90, 0 = level with the centre
        public init(azimuthDeg: Double, elevationDeg: Double) {
            self.azimuthDeg = azimuthDeg
            self.elevationDeg = elevationDeg
        }
    }

    public struct Report: Codable, Sendable {
        public var cameraCount: Int
        public var lowAngleCount: Int          // elevation <= lowBandMaxElevation
        public var walkGapDeg: Double          // largest contiguous azimuth gap, walk band
        public var walkGapSide: String?        // side name at the gap's centre
        public var lowGapDeg: Double           // largest contiguous azimuth gap, low band
        public var lowGapSide: String?
        public var failures: [String]
        public var passed: Bool { failures.isEmpty }
    }

    public static let walkBandElevation = -30.0...70.0
    public static let lowBandMaxElevation = -10.0
    public static let maxWalkGapDeg = 60.0
    public static let minLowAngleCount = 12
    public static let maxLowGapDeg = 120.0

    public static func samples(positions: [Vec3], centre: Vec3) -> [CameraSample] {
        positions.compactMap { position in
            let d = position - centre
            let horizontal = (d.x * d.x + d.y * d.y).squareRoot()
            guard d.length > 1e-9 else { return nil }
            let elevation = atan2(d.z, horizontal) * 180.0 / .pi
            var azimuth = atan2(d.y, d.x) * 180.0 / .pi
            if azimuth < 0 { azimuth += 360 }
            return CameraSample(azimuthDeg: azimuth, elevationDeg: elevation)
        }
    }

    /// Largest contiguous azimuth gap (degrees) in a circular set, and the
    /// azimuth at that gap's centre. Empty set = the whole circle.
    static func largestGap(_ azimuths: [Double]) -> (gapDeg: Double, centreDeg: Double) {
        guard !azimuths.isEmpty else { return (360, 0) }
        let sorted = azimuths.sorted()
        var worst = 0.0
        var centre = 0.0
        for i in 0..<sorted.count {
            let a = sorted[i]
            let b = i + 1 < sorted.count ? sorted[i + 1] : sorted[0] + 360
            let gap = b - a
            if gap > worst {
                worst = gap
                centre = (a + gap / 2).truncatingRemainder(dividingBy: 360)
            }
        }
        return (worst, centre)
    }

    /// A horizontal direction's side name, same word choices as
    /// MeshTopology.sideName so coverage failures and mesh-hole failures
    /// speak the same language. (With solved camera poses the frame's yaw
    /// is the reconstruction's own, so the name orients within the scan,
    /// and the azimuth range is reported next to it.)
    public static func sideName(azimuthDeg: Double) -> String {
        let radians = azimuthDeg * .pi / 180
        let x = cos(radians), y = sin(radians)
        if abs(x) >= abs(y) {
            return x >= 0 ? "the right side" : "the left side"
        }
        return y >= 0 ? "the back" : "the front"
    }

    public static func check(positions: [Vec3], centre: Vec3,
                             bottomSkippedOnPurpose: Bool = false) -> Report {
        evaluate(samples(positions: positions, centre: centre),
                 bottomSkippedOnPurpose: bottomSkippedOnPurpose)
    }

    /// Same bars, straight from angle samples (used by the manifest.json
    /// fallback for synthetic sets, where the true angles are known).
    ///
    /// `bottomSkippedOnPurpose`: the person said the object cannot be turned
    /// over. The pictures from below are then still counted, but missing ones
    /// are no failure. The walk-around bar does not change.
    public static func evaluate(_ all: [CameraSample], bottomSkippedOnPurpose: Bool = false) -> Report {
        let walk = all.filter { walkBandElevation.contains($0.elevationDeg) }
        let low = all.filter { $0.elevationDeg <= lowBandMaxElevation }

        let (walkGap, walkCentre) = largestGap(walk.map(\.azimuthDeg))
        let (lowGap, lowCentre) = largestGap(low.map(\.azimuthDeg))

        var report = Report(cameraCount: all.count, lowAngleCount: low.count,
                            walkGapDeg: walkGap,
                            walkGapSide: walkGap > maxWalkGapDeg ? sideName(azimuthDeg: walkCentre) : nil,
                            lowGapDeg: lowGap,
                            lowGapSide: lowGap > maxLowGapDeg ? sideName(azimuthDeg: lowCentre) : nil,
                            failures: [])

        if walk.isEmpty {
            report.failures.append("no usable walk-around pictures at all")
        } else if walkGap > maxWalkGapDeg {
            report.failures.append(String(format:
                "one side was never photographed: %@ (no camera for %.0f degrees of the walk-around, azimuth %.0f-%.0f)",
                sideName(azimuthDeg: walkCentre), walkGap,
                (walkCentre - walkGap / 2).truncatingRemainder(dividingBy: 360),
                (walkCentre + walkGap / 2).truncatingRemainder(dividingBy: 360)))
        }
        if bottomSkippedOnPurpose { return report }
        if low.count < minLowAngleCount {
            report.failures.append(
                "only \(low.count) pictures from below (need \(minLowAngleCount)): " +
                "the bottom edge would be guessed, not seen - after the flip, go all the way around")
        } else if lowGap > maxLowGapDeg {
            report.failures.append(String(format:
                "the under side was not seen all round: %.0f degree gap at %@",
                lowGap, sideName(azimuthDeg: lowCentre)))
        }
        return report
    }
}
