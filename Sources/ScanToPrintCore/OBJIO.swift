// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

public enum MeshIOError: Error, CustomStringConvertible {
    case fileNotFound(String)
    case noFaces(vertexCount: Int)
    case malformed(String)

    public var description: String {
        switch self {
        case .fileNotFound(let p): return "file not found: \(p)"
        case .noFaces(let n):
            return "input has no faces (\(n) vertices, 0 faces). This looks like a point " +
                   "cloud; export a mesh (with faces) from your scanner app instead."
        case .malformed(let s): return "malformed input: \(s)"
        }
    }
}

/// Reads and writes the plain subset of Wavefront OBJ that PhotogrammetrySession
/// and Blender both produce: `v x y z` and `f a b c` (or `f a/.. b/.. c/..`,
/// 1-based indices, polygons fan-triangulated). No materials, no groups.
public enum OBJIO {

    public static func load(path: String) throws -> Mesh {
        guard FileManager.default.fileExists(atPath: path) else { throw MeshIOError.fileNotFound(path) }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var vertices: [Vec3] = []
        var triangles: [IndexTriangle] = []

        func faceIndex(_ token: Substring) -> Int? {
            let raw = token.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0]
            guard var i = Int(raw) else { return nil }
            if i < 0 { i = vertices.count + i + 1 } // OBJ allows negative (relative) indices
            return i - 1 // OBJ is 1-based
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("v ") || line == "v" {
                let parts = line.split(separator: " ").dropFirst()
                let nums = parts.compactMap { Double($0) }
                guard nums.count >= 3 else { continue }
                vertices.append(Vec3(nums[0], nums[1], nums[2]))
            } else if line.hasPrefix("f ") {
                let tokens = line.split(separator: " ").dropFirst()
                let indices = tokens.compactMap(faceIndex)
                guard indices.count >= 3 else { continue }
                // Fan-triangulate polygons with more than 3 vertices.
                for k in 1..<(indices.count - 1) {
                    triangles.append(IndexTriangle(indices[0], indices[k], indices[k + 1]))
                }
            }
        }
        guard !triangles.isEmpty else { throw MeshIOError.noFaces(vertexCount: vertices.count) }
        return Mesh(vertices: vertices, triangles: triangles)
    }

    public static func write(_ mesh: Mesh, to path: String) throws {
        var out = "# written by ScanToPrintCore\n"
        out.reserveCapacity(mesh.vertices.count * 20 + mesh.triangles.count * 20)
        for v in mesh.vertices { out += "v \(v.x) \(v.y) \(v.z)\n" }
        for t in mesh.triangles { out += "f \(t.a + 1) \(t.b + 1) \(t.c + 1)\n" }
        try out.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
