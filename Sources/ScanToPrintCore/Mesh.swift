// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// A point in 3-D space. Units are whatever the caller says they are
/// (metres coming out of PhotogrammetrySession, millimetres after `scale(to:)`).
public struct Vec3: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x; self.y = y; self.z = z
    }

    public static let zero = Vec3(0, 0, 0)

    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }

    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vec3) -> Vec3 {
        Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public func distance(to o: Vec3) -> Double { (self - o).length }
}

/// One triangle, as indices into a `Mesh.vertices` array. Winding order
/// (a -> b -> c) decides which way the face normal points.
public struct IndexTriangle: Equatable, Hashable, Codable, Sendable {
    public var a: Int
    public var b: Int
    public var c: Int
    public init(_ a: Int, _ b: Int, _ c: Int) { self.a = a; self.b = b; self.c = c }

    /// `true` if the closed boundary loop that this tool added to cap a hole
    /// or the bottom made this face — never set by cleanup or import. Carried
    /// through so the report and a viewer can colour it amber. See
    /// `CloseBottomHoles.swift`.
    public var addedByTool: Bool = false
}

/// A triangle mesh: nothing fancier than vertices and faces. No normals, no
/// UVs, no colour — this tool only cares about shape, closedness and size.
public struct Mesh: Sendable {
    public var vertices: [Vec3]
    public var triangles: [IndexTriangle]

    public init(vertices: [Vec3] = [], triangles: [IndexTriangle] = []) {
        self.vertices = vertices
        self.triangles = triangles
    }

    public var isEmpty: Bool { triangles.isEmpty }

    public func faceNormal(_ t: IndexTriangle) -> Vec3 {
        let p0 = vertices[t.a], p1 = vertices[t.b], p2 = vertices[t.c]
        return (p1 - p0).cross(p2 - p0)
    }

    /// Axis-aligned bounding box, or `nil` if there are no vertices used by
    /// any triangle.
    public func boundingBox() -> (min: Vec3, max: Vec3)? {
        var used = Set<Int>()
        for t in triangles { used.insert(t.a); used.insert(t.b); used.insert(t.c) }
        guard !used.isEmpty else { return nil }
        var lo = Vec3(.infinity, .infinity, .infinity)
        var hi = Vec3(-.infinity, -.infinity, -.infinity)
        for i in used {
            let v = vertices[i]
            lo = Vec3(min(lo.x, v.x), min(lo.y, v.y), min(lo.z, v.z))
            hi = Vec3(max(hi.x, v.x), max(hi.y, v.y), max(hi.z, v.z))
        }
        return (lo, hi)
    }

    /// Longest edge of the bounding box, in the mesh's own units. This is
    /// what `--longest-mm` scales against (no manual calibration points
    /// needed, unlike the Blender tool's `--measure-a/--measure-b`).
    public func longestBoundingBoxDimension() -> Double? {
        guard let bb = boundingBox() else { return nil }
        let d = bb.max - bb.min
        return max(d.x, d.y, d.z)
    }

    /// Scale every vertex about the origin. Used to turn PhotogrammetrySession's
    /// metres into millimetres sized to the real object.
    public mutating func scale(by factor: Double) {
        for i in vertices.indices { vertices[i] = vertices[i] * factor }
    }

    /// Signed volume of a closed mesh (tetrahedra from the origin to each
    /// face). Positive when normals point outward. Meaningless if the mesh
    /// is not closed — callers must check `boundaryEdgeCount == 0` first.
    public func signedVolume() -> Double {
        var sum = 0.0
        for t in triangles {
            let p0 = vertices[t.a], p1 = vertices[t.b], p2 = vertices[t.c]
            sum += p0.dot(p1.cross(p2))
        }
        return sum / 6.0
    }

    public mutating func flipAllFaces() {
        for i in triangles.indices {
            let t = triangles[i]
            triangles[i] = IndexTriangle(t.a, t.c, t.b)
        }
    }

    /// Rotate a Y-up mesh (PhotogrammetrySession's world: gravity = -Y)
    /// into this package's Z-up convention, so "the bottom" really is the
    /// bottom in every side name, close-bottom cut and coverage check.
    /// (x, y, z) -> (x, -z, y): +90 degrees about X, handedness kept.
    public mutating func convertYUpToZUp() {
        for i in vertices.indices {
            let v = vertices[i]
            vertices[i] = Vec3(v.x, -v.z, v.y)
        }
    }

    public static func yUpToZUp(_ v: Vec3) -> Vec3 { Vec3(v.x, -v.z, v.y) }
}
