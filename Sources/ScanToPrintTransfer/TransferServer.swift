// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import Network

/// The Mac side of route 1's first hop. Started by `scan2print pair` (with
/// a pairing window open) or `scan2print serve` (paired devices only).
///
/// Safety shape:
/// - The listener advertises _scan2print._tcp on the LOCAL network via
///   Bonjour, so the phone can find the Mac without typing an IP.
/// - While no pairing window is open, every message but a valid-token
///   upload/build is refused.
/// - `serve` refuses to run when no device has ever paired (no open port
///   without pairing).
/// - Tokens live in ~/Library/Application Support/scan2print/paired.json
///   on the Mac (the phone keeps its token in the Keychain - see the app).
public final class TransferServer: @unchecked Sendable {

    public struct Paired: Codable {
        public var tokens: [String] // paired device tokens
    }

    public let port: UInt16
    private let listener: NWListener
    private let queue = DispatchQueue(label: "scan2print.server")
    private let stateLock = NSLock()
    private var pairingCode: String?       // non-nil = pairing window open
    private var pairedTokens: Set<String>
    private var pendingNonces: [ObjectIdentifier: (client: String, server: String)] = [:]
    private let storeURL: URL
    private let uploadsDirectory: URL
    public var onEvent: (String) -> Void = { print($0) }
    /// Runs a build when the phone asks. Wired up by scan2print's serve
    /// command; nil = builds refused (upload only).
    public var buildHandler: ((_ projectDir: URL, _ longestMM: Double, _ detail: String, _ bottomSkippedOnPurpose: Bool) -> (ok: Bool, detail: String, reportJSON: String?))?

    public static func defaultStoreURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("scan2print/paired.json")
    }

    public static func loadPairedTokens(from url: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: url),
              let paired = try? JSONDecoder().decode(Paired.self, from: data) else { return [] }
        return Set(paired.tokens)
    }

    public init(uploadsDirectory: URL,
                storeURL: URL = TransferServer.defaultStoreURL(),
                advertise: Bool = true,
                requirePairedToStart: Bool = true,
                pairingCode: String? = nil) throws {
        self.storeURL = storeURL
        self.uploadsDirectory = uploadsDirectory
        self.pairingCode = pairingCode
        self.pairedTokens = TransferServer.loadPairedTokens(from: storeURL)

        if requirePairedToStart && pairingCode == nil && pairedTokens.isEmpty {
            throw NSError(domain: "scan2print", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "no device has paired yet - run `scan2print pair` first (no open port without pairing)"])
        }

        let parameters = NWParameters.tcp
        listener = try NWListener(using: parameters)
        if advertise {
            #if os(macOS)
            let serviceName = Host.current().localizedName ?? "Mac"
            #else
            let serviceName = "scan2print"
            #endif
            listener.service = NWListener.Service(name: serviceName, type: "_scan2print._tcp")
        }
        port = 0 // set after start
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
    }

    public func start() {
        listener.start(queue: queue)
    }

    public var actualPort: UInt16 {
        listener.port?.rawValue ?? 0
    }

    public func stop() {
        listener.cancel()
    }

    // MARK: connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveLoop(connection, buffer: Data(), expectingRaw: nil)
    }

    private struct RawExpectation {
        var remaining: Int
        var fileHandle: FileHandle
        var fileURL: URL
    }

    private func receiveLoop(_ connection: NWConnection, buffer: Data, expectingRaw: RawExpectation?) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            var expectingRaw = expectingRaw
            if let data { buffer.append(data) }

            // Drain the buffer completely before waiting for more bytes: a
            // frame and its raw payload often arrive in ONE receive
            // callback, and raw bytes left in `buffer` would otherwise sit
            // there until (never-coming) new data woke the loop again.
            var madeProgress = true
            while madeProgress {
                madeProgress = false

                if var raw = expectingRaw {
                    let chunk = buffer.prefix(raw.remaining)
                    if !chunk.isEmpty {
                        raw.fileHandle.write(chunk)
                        raw.remaining -= chunk.count
                        buffer = Data(buffer.dropFirst(chunk.count))
                        madeProgress = true
                    }
                    if raw.remaining == 0 {
                        try? raw.fileHandle.close()
                        self.onEvent("received \(raw.fileURL.lastPathComponent)")
                        self.send(connection, .uploadResult(ok: true, detail: raw.fileURL.path))
                        expectingRaw = nil
                        madeProgress = true
                    } else {
                        expectingRaw = raw
                        continue // need more bytes for the file
                    }
                }

                while expectingRaw == nil, let parsed = try? TransferFraming.decode(buffer) {
                    let (message, consumed) = parsed
                    buffer = Data(buffer.dropFirst(consumed))
                    madeProgress = true
                    if let raw = self.handle(message, on: connection) {
                        expectingRaw = raw
                        break // switch to raw mode against the SAME buffer
                    }
                }
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receiveLoop(connection, buffer: buffer, expectingRaw: expectingRaw)
        }
    }

    private func handle(_ message: TransferMessage, on connection: NWConnection) -> RawExpectation? {
        switch message {
        case .pairRequest(let clientNonce):
            stateLock.lock(); let code = pairingCode; stateLock.unlock()
            guard code != nil else {
                send(connection, .pairRefused(reason: "no pairing window is open on the Mac - run `scan2print pair` there"))
                return nil
            }
            let serverNonce = TransferCrypto.randomNonce()
            stateLock.lock()
            pendingNonces[ObjectIdentifier(connection)] = (clientNonce, serverNonce)
            stateLock.unlock()
            send(connection, .pairChallenge(serverNonce: serverNonce))

        case .pairProof(let proof):
            stateLock.lock()
            let code = pairingCode
            let nonces = pendingNonces[ObjectIdentifier(connection)]
            stateLock.unlock()
            guard let code, let nonces else {
                send(connection, .pairRefused(reason: "no pairing in progress on this connection"))
                return nil
            }
            let expected = TransferCrypto.pairingProof(code: code, clientNonce: nonces.client,
                                                       serverNonce: nonces.server)
            if TransferCrypto.equalProofs(proof, expected) {
                let token = TransferCrypto.randomToken()
                stateLock.lock()
                pairedTokens.insert(token)
                pairingCode = nil // one pairing per window
                stateLock.unlock()
                persistTokens()
                onEvent("paired a new device; pairing window closed")
                send(connection, .pairOK(token: token))
            } else {
                onEvent("pairing refused: wrong code")
                send(connection, .pairRefused(reason: "wrong code"))
            }

        case .uploadBegin(let token, let projectName, let fileName, let byteCount):
            guard isValid(token) else {
                send(connection, .uploadResult(ok: false, detail: "not paired (invalid token)"))
                return nil
            }
            guard byteCount > 0, byteCount < 4 << 30 else {
                send(connection, .uploadResult(ok: false, detail: "bad byteCount"))
                return nil
            }
            let safeProject = sanitize(projectName), safeFile = sanitize(fileName)
            let dir = uploadsDirectory.appendingPathComponent(safeProject)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let fileURL = dir.appendingPathComponent(safeFile)
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
                let handle = try FileHandle(forWritingTo: fileURL)
                onEvent("receiving \(safeProject)/\(safeFile) (\(byteCount) bytes)")
                return RawExpectation(remaining: byteCount, fileHandle: handle, fileURL: fileURL)
            } catch {
                send(connection, .uploadResult(ok: false, detail: "\(error)"))
            }

        case .buildRequest(let token, let projectName, let longestMM, let detail, let bottomSkipped):
            guard isValid(token) else {
                send(connection, .buildResult(ok: false, detail: "not paired (invalid token)", reportJSON: nil))
                return nil
            }
            guard let buildHandler else {
                send(connection, .buildResult(ok: false, detail: "builds are not enabled on this serve run", reportJSON: nil))
                return nil
            }
            let dir = uploadsDirectory.appendingPathComponent(sanitize(projectName))
            let result = buildHandler(dir, longestMM, detail, bottomSkipped ?? false)
            send(connection, .buildResult(ok: result.ok, detail: result.detail, reportJSON: result.reportJSON))

        case .pairChallenge, .pairOK, .pairRefused, .uploadResult, .buildResult:
            break // server never receives these
        }
        return nil
    }

    private func isValid(_ token: String) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return pairedTokens.contains(token)
    }

    private func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_. "))
        let cleaned = String(name.unicodeScalars.filter { allowed.contains($0) })
        return cleaned.isEmpty ? "unnamed" : cleaned
    }

    private func persistTokens() {
        stateLock.lock(); let tokens = Array(pairedTokens); stateLock.unlock()
        let dir = storeURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Paired(tokens: tokens)) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private func send(_ connection: NWConnection, _ message: TransferMessage) {
        guard let data = try? TransferFraming.encode(message) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }
}
