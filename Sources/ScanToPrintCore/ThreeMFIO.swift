// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Minimal 3MF writer. A .3mf file is a ZIP container holding an XML mesh
/// ("3D/3dmodel.model", unit="millimeter"), a content-types file and a
/// relationships file - nothing else is required by the spec for a plain
/// one-object model. Bambu Studio and OrcaSlicer both open files written
/// here (that is what `--open` hands to Bambu Studio for route 1).
///
/// Zipping uses /usr/bin/zip (ships with macOS): Foundation has no zip
/// writer, and a third-party dependency is not worth it for one call.
public enum ThreeMFIO {

    public enum ThreeMFError: Error, CustomStringConvertible {
        case zipFailed(Int32, String)
        public var description: String {
            switch self {
            case .zipFailed(let code, let output):
                return "zip exited with code \(code): \(output)"
            }
        }
    }

    static func modelXML(_ mesh: Mesh, objectName: String) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
          <metadata name="Application">scan2print</metadata>
          <resources>
            <object id="1" name="\(objectName)" type="model">
              <mesh>
                <vertices>

        """
        for v in mesh.vertices {
            xml += "          <vertex x=\"\(v.x)\" y=\"\(v.y)\" z=\"\(v.z)\"/>\n"
        }
        xml += "        </vertices>\n        <triangles>\n"
        for t in mesh.triangles {
            xml += "          <triangle v1=\"\(t.a)\" v2=\"\(t.b)\" v3=\"\(t.c)\"/>\n"
        }
        xml += """
                </triangles>
              </mesh>
            </object>
          </resources>
          <build>
            <item objectid="1"/>
          </build>
        </model>
        """
        return xml
    }

    public static func write(_ mesh: Mesh, to path: String, objectName: String = "scan2print") throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("scan2print-3mf-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }

        let threeD = staging.appendingPathComponent("3D")
        let rels = staging.appendingPathComponent("_rels")
        try fm.createDirectory(at: threeD, withIntermediateDirectories: true)
        try fm.createDirectory(at: rels, withIntermediateDirectories: true)

        try modelXML(mesh, objectName: objectName)
            .write(to: threeD.appendingPathComponent("3dmodel.model"), atomically: true, encoding: .utf8)

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
        </Types>
        """
        try contentTypes.write(to: staging.appendingPathComponent("[Content_Types].xml"),
                               atomically: true, encoding: .utf8)

        let relationships = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Target="/3D/3dmodel.model" Id="rel-1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
        </Relationships>
        """
        try relationships.write(to: rels.appendingPathComponent(".rels"),
                                atomically: true, encoding: .utf8)

        let absoluteOutput = URL(fileURLWithPath: path).standardizedFileURL
        try? fm.removeItem(at: absoluteOutput)

        #if !os(macOS)
        // The phone never writes 3MF (the Mac helper does, after the fine
        // rebuild); /usr/bin/zip does not exist on iOS.
        throw ThreeMFError.zipFailed(-1, "3MF writing runs on the Mac helper only")
        #else
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = staging
        zip.arguments = ["-r", "-X", "-q", absoluteOutput.path, "[Content_Types].xml", "_rels", "3D"]
        let pipe = Pipe()
        zip.standardOutput = pipe
        zip.standardError = pipe
        try zip.run()
        zip.waitUntilExit()
        if zip.terminationStatus != 0 {
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ThreeMFError.zipFailed(zip.terminationStatus, output)
        }
        #endif
    }
}
