// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import CryptoKit

/// Print route 1's first hop: the phone sends the scan project to the Mac
/// helper over the home network. The rules (job file Part D):
///
/// - Pairing by a code shown on the Mac. `scan2print pair` prints a 6-digit
///   code and opens a short pairing window; the app proves it knows the
///   code (HMAC challenge-response - the code itself never crosses the
///   network) and both sides keep a random session token.
/// - No open port without pairing: outside the pairing window the server
///   only answers requests carrying a valid token, and `scan2print serve`
///   refuses to start before anything has ever been paired.
/// - Home network only; nothing through any server of ours.
///
/// Wire form: a 4-byte big-endian length, then that many bytes of JSON
/// (one `Message`). A file upload sends `uploadBegin` first, then the raw
/// bytes, then waits for `uploadResult`.
public enum TransferMessage: Codable, Equatable, Sendable {
    case pairRequest(clientNonce: String)
    case pairChallenge(serverNonce: String)
    case pairProof(proof: String)
    case pairOK(token: String)
    case pairRefused(reason: String)

    case uploadBegin(token: String, projectName: String, fileName: String, byteCount: Int)
    case uploadResult(ok: Bool, detail: String)

    /// `bottomSkippedOnPurpose` is left out by older apps, and unknown to
    /// older Mac helpers: both then mean "the bottom must have been scanned".
    case buildRequest(token: String, projectName: String, longestMM: Double, detail: String,
                      bottomSkippedOnPurpose: Bool? = nil)
    case buildResult(ok: Bool, detail: String, reportJSON: String?)
}

public enum TransferCrypto {
    /// HMAC-SHA256 proof that we know `code`, bound to both nonces. The
    /// code never travels; a listener on the network sees only nonces and
    /// this proof.
    public static func pairingProof(code: String, clientNonce: String, serverNonce: String) -> String {
        let key = SymmetricKey(data: Data(code.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data((clientNonce + serverNonce).utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    public static func randomNonce() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    public static func randomToken() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Constant-time-ish comparison (length check then XOR fold) so a
    /// proof guess cannot be timed.
    public static func equalProofs(_ a: String, _ b: String) -> Bool {
        let ba = Array(a.utf8), bb = Array(b.utf8)
        guard ba.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ba.count { diff |= ba[i] ^ bb[i] }
        return diff == 0
    }
}

public enum TransferFraming {
    public static func encode(_ message: TransferMessage) throws -> Data {
        let body = try JSONEncoder().encode(message)
        var length = UInt32(body.count).bigEndian
        var data = Data()
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(body)
        return data
    }

    /// Parses one framed message from the FRONT of `buffer`; returns the
    /// message and how many bytes it consumed, or nil if incomplete.
    /// Index-safe for Data slices: a Data that came out of dropFirst/append
    /// does NOT start at index 0, so all arithmetic is startIndex-relative.
    public static func decode(_ buffer: Data) throws -> (TransferMessage, Int)? {
        guard buffer.count >= 4 else { return nil }
        let start = buffer.startIndex
        let length = buffer[start..<start + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.bigEndian
        guard buffer.count >= 4 + Int(length) else { return nil }
        let body = buffer.subdata(in: (start + 4)..<(start + 4 + Int(length)))
        let message = try JSONDecoder().decode(TransferMessage.self, from: body)
        return (message, 4 + Int(length))
    }
}
