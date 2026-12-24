// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Where the pictures of one circle were really taken from. The phone writes
/// its position and direction into every picture (seen in all 93 pictures of
/// the first real scan). The motion sensor only knows which way the phone
/// looks, so it is wrong when the object is not in the middle.
public enum PicturePlaces {
    public struct Picture: Sendable {
        /// From the motion sensor, when the shutter fired. nil = no sensor.
        public var looked: (azimuthDeg: Double, elevationDeg: Double)?
        /// From the picture itself: Y is up, metres. nil = not read (yet).
        public var position: Vec3?
        public var direction: Vec3?
        public init(looked: (azimuthDeg: Double, elevationDeg: Double)?, position: Vec3? = nil, direction: Vec3? = nil) {
            self.looked = looked; self.position = position; self.direction = direction
        }
    }

    /// The camera part of a picture's header ("{HEIF}", CameraExtrinsics):
    /// `rotation` row by row; its third column is where the camera looks.
    public static func read(position: [Double], rotation: [Double]) -> (position: Vec3, direction: Vec3)? {
        guard position.count == 3, rotation.count == 9 else { return nil }
        let direction = Vec3(rotation[2], rotation[5], rotation[8])
        guard abs(direction.length - 1) < 0.01 else { return nil }
        return (Vec3(position[0], position[1], position[2]), direction)
    }

    /// The point all pictures look at: nearest to all the lines of sight.
    /// nil when they are too few or too alike to say.
    /// `smallestSpread`: how different the directions must be at least.
    public static func centre(_ views: [(position: Vec3, direction: Vec3)], smallestSpread: Double = 0.05) -> Vec3? {
        guard views.count >= 4 else { return nil }
        var m = [[Double]](repeating: [0, 0, 0, 0], count: 3)
        for (p, d) in views {
            let u = [d.x, d.y, d.z], q = [p.x, p.y, p.z]
            for i in 0..<3 {
                for j in 0..<3 {
                    let k = (i == j ? 1 : 0) - u[i] * u[j]
                    m[i][j] += k
                    m[i][3] += k * q[j]
                }
            }
        }
        // Gauss with pivots; a small pivot = the lines are nearly parallel.
        for column in 0..<3 {
            let pivot = (column..<3).max { abs(m[$0][column]) < abs(m[$1][column]) }!
            m.swapAt(column, pivot)
            guard abs(m[column][column]) > smallestSpread * Double(views.count) else { return nil }
            for row in 0..<3 where row != column {
                let f = m[row][column] / m[column][column]
                for k in column..<4 { m[row][k] -= f * m[column][k] }
            }
        }
        return Vec3(m[0][3] / m[0][0], m[1][3] / m[1][1], m[2][3] / m[2][2])
    }

    /// One place per picture, in the motion sensor's own compass so it fits
    /// the live dot. Falls back to the sensor for a picture, or for all.
    public static func places(_ pictures: [Picture]) -> [(azimuthDeg: Double, elevationDeg: Double)] {
        let views = pictures.compactMap { p in p.position.flatMap { q in p.direction.map { (position: q, direction: $0) } } }
        guard let centre = centre(views) else { return pictures.compactMap(\.looked) }
        func real(_ p: Picture) -> (azimuthDeg: Double, elevationDeg: Double)? {
            guard let position = p.position else { return nil }
            let d = position - centre
            return (atan2(-d.z, d.x) * 180 / .pi, atan2(d.y, (d.x * d.x + d.z * d.z).squareRoot()) * 180 / .pi)
        }
        // The two compasses differ by one fixed turn: take the mean.
        var x = 0.0, y = 0.0
        for p in pictures {
            guard let looked = p.looked, let real = real(p) else { continue }
            let turn = (looked.azimuthDeg - real.azimuthDeg) * .pi / 180
            x += cos(turn); y += sin(turn)
        }
        guard x != 0 || y != 0 else { return pictures.compactMap(real) }
        let turn = atan2(y, x) * 180 / .pi
        return pictures.compactMap { p in real(p).map { ($0.azimuthDeg + turn, $0.elevationDeg) } ?? p.looked }
    }
}
