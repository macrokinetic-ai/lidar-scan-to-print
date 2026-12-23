// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import ImageIO
import CoreImage
import ScanToPrintCore

/// Measures the capture for EnoughToPrint: how many usable pictures, what
/// share look blurred, what share look too dark, was the bottom pass done.
/// Real measurements on the saved images - not ObjectCaptureSession's mood.
enum CaptureStatsBuilder {

    static func stats(for project: ScanProject) -> EnoughToPrint.CaptureStats {
        let imageURLs = list(project.imagesURL)
        var blurred = 0
        var dark = 0
        var usable = 0

        // Sampling cap: sharpness/brightness on every 4K photo would take
        // minutes; 60 spread across the set tracks the share well enough.
        let sample = imageURLs.count <= 60 ? imageURLs : stride(from: 0, to: imageURLs.count,
            by: max(1, imageURLs.count / 60)).map { imageURLs[$0] }

        for url in sample {
            guard let measures = measure(url) else { continue }
            usable += 1
            if measures.sharpness < sharpnessFloor { blurred += 1 }
            if measures.meanLuma < lumaFloor { dark += 1 }
        }
        let denominator = max(1, usable)
        // Scale the sampled "usable" count back up to the whole set.
        let usableTotal = imageURLs.isEmpty ? 0
            : Int(Double(usable) / Double(max(1, sample.count)) * Double(imageURLs.count))

        let coverage = manifestCoverage(for: project)

        return EnoughToPrint.CaptureStats(
            passesCompleted: project.passesCompleted,
            usableImageCount: usableTotal,
            blurredShare: Double(blurred) / Double(denominator),
            lowLightShare: Double(dark) / Double(denominator),
            bottomCaptured: project.passesCompleted >= 3 && !project.bottomSkippedOnPurpose,
            bottomSkippedOnPurpose: project.bottomSkippedOnPurpose,
            // From the synthetic manifest when there is one. On a real
            // scan the phone does not know each picture's angle; the Mac
            // helper computes it from the solved poses, and the capture
            // flow's own guard is the full-ring flip pass.
            lowAngleImageCount: coverage?.lowAngleCount)
    }

    /// Coverage from a synthetic set's manifest.json (true camera angles,
    /// copied into the project by SimulatorCaptureView). nil on real scans.
    static func manifestCoverage(for project: ScanProject) -> CoverageCheck.Report? {
        let manifestURL = project.imagesURL.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let shots = json["shots"] as? [[String: Any]], !shots.isEmpty else { return nil }
        let samples = shots.compactMap { shot -> CoverageCheck.CameraSample? in
            guard let elevation = shot["elevation_deg"] as? Double,
                  let azimuth = shot["azimuth_deg"] as? Double else { return nil }
            return CoverageCheck.CameraSample(azimuthDeg: azimuth, elevationDeg: elevation)
        }
        guard !samples.isEmpty else { return nil }
        return CoverageCheck.evaluate(samples)
    }

    // Bars MEASURED on the synthetic sets (job 2): sharp frames score a
    // 99th-percentile |Laplacian| of 29-40, the blurred set 3. The job-1
    // floor (mean of 4.0) had never actually run and marked every sharp
    // frame blurred - the first Simulator run caught it. The 99th
    // percentile is used instead of the mean because flat background
    // dilutes a mean; "is there ANY sharp detail" is the real question.
    // Revisit with real iPhone 13 Pro photos (BRIEF "Proof" step).
    static let sharpnessFloor = 8.0
    static let lumaFloor = 0.18

    private static func list(_ directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.sorted()
            .filter { ["jpg", "jpeg", "png", "heic"].contains(($0 as NSString).pathExtension.lowercased()) }
            .map { directory.appendingPathComponent($0) }
    }

    /// Sharpness: mean magnitude of a small Laplacian on a downscaled grey
    /// image (blurry = small edges everywhere). Brightness: mean luma.
    static func measure(_ url: URL) -> (sharpness: Double, meanLuma: Double)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
              ] as CFDictionary) else { return nil }

        let width = thumbnail.width, height = thumbnail.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: width, height: height))

        var lumaSum = 0.0
        var laplacians: [Double] = []
        laplacians.reserveCapacity(max(0, (width - 2) * (height - 2)))
        for y in 0..<height {
            for x in 0..<width {
                let value = Double(pixels[y * width + x]) / 255.0
                lumaSum += value
                if x > 0, x < width - 1, y > 0, y < height - 1 {
                    let laplacian = 4.0 * Double(pixels[y * width + x])
                        - Double(pixels[y * width + x - 1]) - Double(pixels[y * width + x + 1])
                        - Double(pixels[(y - 1) * width + x]) - Double(pixels[(y + 1) * width + x])
                    laplacians.append(abs(laplacian))
                }
            }
        }
        // 99th percentile, not the mean: see sharpnessFloor above.
        let sharpness: Double
        if laplacians.isEmpty {
            sharpness = 0
        } else {
            laplacians.sort()
            sharpness = laplacians[min(laplacians.count - 1, Int(Double(laplacians.count) * 0.99))]
        }
        return (sharpness, lumaSum / Double(width * height))
    }
}
