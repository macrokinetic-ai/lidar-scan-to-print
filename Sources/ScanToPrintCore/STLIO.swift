// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Binary STL reader/writer. 1 file unit = 1 mm, by this tool's convention
/// (the mesh must already be scaled to millimetres before writing).
public enum STLIO {

    public static func write(_ mesh: Mesh, to path: String) throws {
        var data = Data(capacity: 84 + 50 * mesh.triangles.count)
        var header = [UInt8](repeating: 0, count: 80)
        let banner = Array("scan2print STL (binary, 1 unit = 1 mm)".utf8)
        for i in 0..<min(80, banner.count) { header[i] = banner[i] }
        data.append(contentsOf: header)

        func appendUInt32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendFloat(_ v: Double) {
            var f = Float32(v).bitPattern.littleEndian
            withUnsafeBytes(of: &f) { data.append(contentsOf: $0) }
        }

        appendUInt32(UInt32(mesh.triangles.count))
        for t in mesh.triangles {
            let p0 = mesh.vertices[t.a], p1 = mesh.vertices[t.b], p2 = mesh.vertices[t.c]
            let n = (p1 - p0).cross(p2 - p0)
            let len = n.length
            let normal = len > 0 ? n * (1.0 / len) : Vec3.zero
            appendFloat(normal.x); appendFloat(normal.y); appendFloat(normal.z)
            for p in [p0, p1, p2] { appendFloat(p.x); appendFloat(p.y); appendFloat(p.z) }
            data.append(contentsOf: [0, 0]) // attribute byte count
        }
        try data.write(to: URL(fileURLWithPath: path))
    }

    /// Load a binary STL as a Mesh. Every triangle gets its own 3 vertices
    /// (that is how STL stores them); run MeshChecker (whose cleanup welds
    /// duplicates) before judging topology, or the whole mesh looks like
    /// loose triangles.
    public static func load(path: String) throws -> Mesh {
        guard FileManager.default.fileExists(atPath: path) else { throw MeshIOError.fileNotFound(path) }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard data.count >= 84 else { throw MeshIOError.malformed("STL shorter than header") }
        let count = Int(data[80...83].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard data.count == 84 + 50 * count else {
            throw MeshIOError.malformed("binary STL size mismatch (ASCII STL is not supported; export binary)")
        }
        func readFloat(at offset: Int) -> Double {
            let bits = data[offset..<offset+4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
            return Double(Float32(bitPattern: bits))
        }
        var mesh = Mesh()
        mesh.vertices.reserveCapacity(count * 3)
        mesh.triangles.reserveCapacity(count)
        for i in 0..<count {
            let base = 84 + 50 * i + 12
            let start = mesh.vertices.count
            for k in 0..<3 {
                let off = base + 12 * k
                mesh.vertices.append(Vec3(readFloat(at: off), readFloat(at: off + 4), readFloat(at: off + 8)))
            }
            mesh.triangles.append(IndexTriangle(start, start + 1, start + 2))
        }
        guard !mesh.triangles.isEmpty else { throw MeshIOError.noFaces(vertexCount: 0) }
        return mesh
    }

    /// For the test suite: triangle count and axis-aligned bounding box of a
    /// binary STL file, independent of `Mesh`/`STLIO.write` so a round-trip
    /// bug cannot hide from its own test.
    public static func readBoundingBox(path: String) throws -> (triangleCount: Int, size: Vec3) {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard data.count >= 84 else { throw MeshIOError.malformed("STL shorter than header") }
        // `loadUnaligned` on purpose: a byte offset into a file's raw bytes
        // has no alignment guarantee, and plain `load(as:)` traps if it is
        // not aligned for the type (it crashed here on real STL files).
        let count = data[80...83].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
        let expected = 84 + 50 * Int(count)
        guard data.count == expected else {
            throw MeshIOError.malformed("binary STL size mismatch: expected \(expected) bytes, got \(data.count)")
        }
        func readFloat(at offset: Int) -> Double {
            let bits = data[offset..<offset+4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
            return Double(Float32(bitPattern: bits))
        }
        var lo = Vec3(.infinity, .infinity, .infinity)
        var hi = Vec3(-.infinity, -.infinity, -.infinity)
        for i in 0..<Int(count) {
            let base = 84 + 50 * i + 12 // skip normal (3 floats)
            for k in 0..<3 {
                let off = base + 12 * k
                let x = readFloat(at: off)
                let y = readFloat(at: off + 4)
                let z = readFloat(at: off + 8)
                lo = Vec3(min(lo.x, x), min(lo.y, y), min(lo.z, z))
                hi = Vec3(max(hi.x, x), max(hi.y, y), max(hi.z, z))
            }
        }
        return (Int(count), hi - lo)
    }
}
