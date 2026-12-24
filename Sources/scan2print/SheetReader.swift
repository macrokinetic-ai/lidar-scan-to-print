// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import CoreImage
import RealityKit
import ScanToPrintCore

/// Finds the scan sheet's marks in the pictures and measures the model with
/// them. See ScanSheet for the mathematics.
@available(macOS 15.0, *)
enum SheetReader {
    /// One reading per placing of the object and page that could be read.
    static func read(pictures: [URL], poses: [String: CameraPose], gravity: [String: Vec3]) -> [ScanSheet.Reading] {
        let files = pictures.filter { poses[$0.lastPathComponent] != nil }
        var found = [ScanSheet.Picture?](repeating: nil, count: files.count)
        let lock = NSLock()
        let context = CIContext(options: [.cacheIntermediates: false])
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4       // each holds a 12-megapixel picture
        for (i, url) in files.enumerated() {
            queue.addOperation {
                autoreleasepool {
                    guard let sample = try? PhotogrammetrySample(contentsOf: url),
                          let lens = Photogrammetry.lens(of: sample) else { return }
                    let marks = marks(in: sample.image, context: context)
                    let picture = ScanSheet.Picture(pose: poses[url.lastPathComponent]!, lens: lens, marks: marks)
                    lock.lock(); found[i] = picture; lock.unlock()
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        if ProcessInfo.processInfo.environment["SCAN2PRINT_DEBUG"] != nil {
            for (url, p) in zip(files, found) { print("  \(url.lastPathComponent)", p?.marks.map(\.id).sorted() ?? "not read") }
        }
        let positions = Upright.positions(files.map { url in
            let name = url.lastPathComponent
            return gravity[name].map { Upright.up(gravity: $0, pose: poses[name]!) }
        })
        var readings: [ScanSheet.Reading] = []
        for position in Set(positions) {
            let group = zip(found, positions).filter { $0.1 == position }.compactMap(\.0)
            readings += [1, 2].compactMap { ScanSheet.measure(group, page: $0) }
        }
        return readings.sorted { $0.corners > $1.corners }
    }

    private static func marks(in image: CVPixelBuffer, context: CIContext) -> [ScanSheet.Mark] {
        let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image)
        var grey = [UInt8](repeating: 0, count: width * height)
        context.render(CIImage(cvPixelBuffer: image), toBitmap: &grey, rowBytes: width,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .L8,
                       colorSpace: CGColorSpaceCreateDeviceGray())
        return grey.withUnsafeBufferPointer { ScanSheet.marks(grey: $0, width: width, height: height) }
    }
}
