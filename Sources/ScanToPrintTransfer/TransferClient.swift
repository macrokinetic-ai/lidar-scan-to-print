// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import Network

/// The phone side of route 1's first hop (also used by the loopback tests
/// on the Mac, which is why it lives in this shared target and not in the
/// app). Finds the Mac over Bonjour (or takes a host:port directly), pairs
/// once with the code shown on the Mac, then uploads project files and
/// asks for a build.
public final class TransferClient: @unchecked Sendable {

    public enum ClientError: Error, CustomStringConvertible {
        case refused(String)
        case protocolError(String)
        case timeout(String)

        public var description: String {
            switch self {
            case .refused(let r): return "refused: \(r)"
            case .protocolError(let r): return "protocol error: \(r)"
            case .timeout(let what): return "timed out waiting for \(what)"
            }
        }
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "scan2print.client")
    private var buffer = Data()
    private var waiters: [(TransferMessage) -> Bool] = [] // return true when consumed
    private let waitersLock = NSLock()

    public init(host: String, port: UInt16) {
        connection = NWConnection(host: NWEndpoint.Host(host),
                                  port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    }

    public func start() {
        connection.start(queue: queue)
        receiveLoop()
    }

    public func cancel() { connection.cancel() }

    private func receiveLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            while let parsed = try? TransferFraming.decode(self.buffer) {
                let (message, consumed) = parsed
                self.buffer = Data(buffer.dropFirst(consumed))
                self.waitersLock.lock()
                if let index = self.waiters.firstIndex(where: { $0(message) }) {
                    self.waiters.remove(at: index)
                }
                self.waitersLock.unlock()
            }
            if isComplete || error != nil { return }
            self.receiveLoop()
        }
    }

    private func send(_ message: TransferMessage) throws {
        let data = try TransferFraming.encode(message)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendRaw(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Waits (blocking) for the next message the filter accepts.
    private func wait(seconds: Double, what: String,
                      accept: @escaping (TransferMessage) -> TransferMessage?) throws -> TransferMessage {
        let semaphore = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        var result: TransferMessage?
        waitersLock.lock()
        waiters.append { message in
            if let accepted = accept(message) {
                resultLock.lock(); result = accepted; resultLock.unlock()
                semaphore.signal()
                return true
            }
            return false
        }
        waitersLock.unlock()
        guard semaphore.wait(timeout: .now() + seconds) == .success else {
            throw ClientError.timeout(what)
        }
        resultLock.lock(); defer { resultLock.unlock() }
        guard let result else { throw ClientError.protocolError("no message after wait") }
        return result
    }

    /// Full pairing handshake. Returns the token to keep (Keychain on the
    /// phone). `code` is the 6-digit code shown on the Mac's screen.
    public func pair(code: String, timeout: Double = 15) throws -> String {
        let clientNonce = TransferCrypto.randomNonce()
        try send(.pairRequest(clientNonce: clientNonce))
        let challenge = try wait(seconds: timeout, what: "pair challenge") { message in
            switch message {
            case .pairChallenge, .pairRefused: return message
            default: return nil
            }
        }
        guard case .pairChallenge(let serverNonce) = challenge else {
            if case .pairRefused(let reason) = challenge { throw ClientError.refused(reason) }
            throw ClientError.protocolError("unexpected \(challenge)")
        }
        let proof = TransferCrypto.pairingProof(code: code, clientNonce: clientNonce, serverNonce: serverNonce)
        try send(.pairProof(proof: proof))
        let outcome = try wait(seconds: timeout, what: "pair result") { message in
            switch message {
            case .pairOK, .pairRefused: return message
            default: return nil
            }
        }
        switch outcome {
        case .pairOK(let token): return token
        case .pairRefused(let reason): throw ClientError.refused(reason)
        default: throw ClientError.protocolError("unexpected \(outcome)")
        }
    }

    /// Upload one file into the named project folder on the Mac.
    public func upload(token: String, projectName: String, file: URL, timeout: Double = 120) throws {
        let data = try Data(contentsOf: file)
        try send(.uploadBegin(token: token, projectName: projectName,
                              fileName: file.lastPathComponent, byteCount: data.count))
        sendRaw(data)
        let result = try wait(seconds: timeout, what: "upload result") { message in
            if case .uploadResult = message { return message }
            return nil
        }
        guard case .uploadResult(let ok, let detail) = result, ok else {
            if case .uploadResult(_, let detail) = result { throw ClientError.refused(detail) }
            throw ClientError.protocolError("unexpected \(result)")
        }
        _ = detail
    }

    /// Ask the Mac to rebuild the uploaded project. Returns the report JSON,
    /// also when the model did not pass: its `status` says which.
    public func requestBuild(token: String, projectName: String, longestMM: Double,
                             detail: String, bottomSkippedOnPurpose: Bool = false,
                             timeout: Double = 1800) throws -> String? {
        try send(.buildRequest(token: token, projectName: projectName,
                               longestMM: longestMM, detail: detail,
                               bottomSkippedOnPurpose: bottomSkippedOnPurpose ? true : nil))
        let result = try wait(seconds: timeout, what: "build result") { message in
            if case .buildResult = message { return message }
            return nil
        }
        guard case .buildResult(let ok, let detailText, let reportJSON) = result else {
            throw ClientError.protocolError("unexpected \(result)")
        }
        // A model that failed its checks comes with a report that says why.
        guard ok || reportJSON != nil else { throw ClientError.refused(detailText) }
        return reportJSON
    }
}
