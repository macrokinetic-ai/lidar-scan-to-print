// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// Where one project's pictures live, and how each capture session's
/// pictures get there.
///
/// Apple's ObjectCaptureSession cannot continue an earlier capture: both its
/// images folder and its checkpoint folder must be EMPTY, or the session
/// fails (`Error.directoryNotEmpty`). So every session writes into its own
/// new folder, and its files are then MOVED into the one `Images` folder
/// that the counts, the quick model and the Mac transfer read:
///
///   Images/                           every picture of the project
///   Sessions/scan-001/Images/         what session 1 is writing right now
///   Sessions/scan-001/Checkpoint/     Apple's own session data
///
/// Nothing here deletes or overwrites a file. A file that cannot be moved
/// stays in its session folder and is tried again by `importLeftovers()`.
public struct CaptureFolders: Sendable {

    public struct Session: Equatable, Sendable {
        /// "scan-001": the folder name and the prefix of every imported file.
        public let name: String
        public let folderURL: URL
        public var imagesURL: URL { folderURL.appendingPathComponent("Images") }
        public var checkpointURL: URL { folderURL.appendingPathComponent("Checkpoint") }
    }

    public static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "heic"]

    public static func isPicture(_ name: String) -> Bool {
        pictureExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    public let projectURL: URL
    public init(projectURL: URL) { self.projectURL = projectURL }

    public var imagesURL: URL { projectURL.appendingPathComponent("Images") }
    public var sessionsURL: URL { projectURL.appendingPathComponent("Sessions") }

    public var pictureCount: Int { Self.names(in: imagesURL).filter(Self.isPicture).count }

    /// New, empty folders for one capture session. The number is never one
    /// that an earlier session folder or an imported picture already uses.
    public func makeSession() throws -> Session {
        let fm = FileManager.default
        try fm.createDirectory(at: sessionsURL, withIntermediateDirectories: true)
        let sessionNames = Set(Self.names(in: sessionsURL))
        let imageNames = Self.names(in: imagesURL)
        var number = 1
        while true {
            let name = String(format: "scan-%03d", number)
            if !sessionNames.contains(name), !imageNames.contains(where: { $0.hasPrefix(name + "-") }) {
                let session = Session(name: name, folderURL: sessionsURL.appendingPathComponent(name))
                try fm.createDirectory(at: session.imagesURL, withIntermediateDirectories: true)
                try fm.createDirectory(at: session.checkpointURL, withIntermediateDirectories: true)
                return session
            }
            number += 1
        }
    }

    /// Move the session's files into `Images`, each named
    /// "scan-001-<original name>". The same prefix goes on companion files
    /// (depth, gravity), so they still match their picture. Returns how many
    /// PICTURES moved. If a file fails, the others still move, then it throws.
    @discardableResult
    public func importPictures(from session: Session) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: imagesURL, withIntermediateDirectories: true)
        var moved = 0
        var firstError: Error?
        for name in Self.names(in: session.imagesURL).sorted() {
            let source = session.imagesURL.appendingPathComponent(name)
            let attributes = try? fm.attributesOfItem(atPath: source.path)
            // Only finished files: no sub-folders, nothing still empty.
            guard attributes?[.type] as? FileAttributeType == .typeRegular,
                  (attributes?[.size] as? NSNumber)?.int64Value ?? 0 > 0 else { continue }
            do {
                // moveItem refuses to replace an existing file.
                try fm.moveItem(at: source,
                                to: imagesURL.appendingPathComponent("\(session.name)-\(name)"))
                if Self.isPicture(name) { moved += 1 }
            } catch {
                firstError = firstError ?? error
            }
        }
        // Written beside Apple's folder, not in it.
        let list = session.folderURL.appendingPathComponent(CircleList.fileName)
        if moved > 0, fm.fileExists(atPath: list.path) {
            do { try fm.moveItem(at: list, to: imagesURL.appendingPathComponent("\(session.name)-\(CircleList.fileName)")) }
            catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
        return moved
    }

    /// Bring in what an interrupted session (app closed, phone off) left
    /// behind. Call only while no session of this project is running.
    @discardableResult
    public func importLeftovers() throws -> Int {
        var moved = 0
        var firstError: Error?
        for name in Self.names(in: sessionsURL).sorted() {
            let session = Session(name: name, folderURL: sessionsURL.appendingPathComponent(name))
            do { moved += try importPictures(from: session) } catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
        return moved
    }

    /// Visible names only (no .DS_Store or half-written dot files).
    private static func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
    }
}
