// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation
import Network
import Security
import Observation
import ScanToPrintTransfer

/// The app's door to the Mac helper: find it on the home network
/// (Bonjour _scan2print._tcp), pair once with the code shown on the Mac,
/// then send projects. The pairing token lives in the KEYCHAIN (BRIEF.md:
/// access codes only in the Keychain), the Mac's name in UserDefaults.
@Observable
final class MacHelperClient {

    static let shared = MacHelperClient()

    struct FoundMac: Identifiable, Equatable {
        var id: String { name }
        var name: String
        var endpoint: NWEndpoint
        static func == (a: FoundMac, b: FoundMac) -> Bool { a.name == b.name }
    }

    var foundMacs: [FoundMac] = []
    var isPaired: Bool { (try? KeychainToken.load()) != nil }

    private var browser: NWBrowser?

    // MARK: Bonjour discovery

    func startBrowsing() {
        let browser = NWBrowser(for: .bonjour(type: "_scan2print._tcp", domain: nil),
                                using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let macs = results.compactMap { result -> FoundMac? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return FoundMac(name: name, endpoint: result.endpoint)
            }
            Task { @MainActor in self?.foundMacs = macs }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
    }

    /// Resolve a Bonjour endpoint to host:port for TransferClient.
    /// (NWConnection could take the endpoint directly; resolving keeps
    /// TransferClient simple and testable with plain host/port.)
    func resolve(_ mac: FoundMac) async throws -> (host: String, port: UInt16) {
        try await withCheckedThrowingContinuation { continuation in
            let connection = NWConnection(to: mac.endpoint, using: .tcp)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let path = connection.currentPath,
                       case .hostPort(let host, let port) = path.remoteEndpoint {
                        let hostName: String
                        switch host {
                        case .ipv4(let address): hostName = "\(address)"
                        case .ipv6(let address): hostName = "\(address)"
                        case .name(let name, _): hostName = name
                        @unknown default: hostName = "\(host)"
                        }
                        connection.cancel()
                        continuation.resume(returning: (hostName, port.rawValue))
                    } else {
                        connection.cancel()
                        continuation.resume(throwing: TransferClient.ClientError.protocolError("no remote endpoint"))
                    }
                case .failed(let error):
                    connection.cancel()
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            connection.start(queue: .main)
        }
    }

    // MARK: pairing + sending (wraps the shared TransferClient)

    func pair(host: String, port: UInt16, code: String) throws {
        let client = TransferClient(host: host, port: port)
        client.start()
        defer { client.cancel() }
        let token = try client.pair(code: code)
        try KeychainToken.save(token, macHost: host, macPort: port)
    }

    /// Zip the project folder and send it; optionally ask for the build.
    /// Returns the Mac's report JSON when a build ran.
    func sendProject(_ project: ScanProject, requestBuild: Bool) throws -> String? {
        guard let stored = try KeychainToken.load() else {
            throw TransferClient.ClientError.refused("not paired with a Mac yet")
        }
        let client = TransferClient(host: stored.macHost, port: stored.macPort)
        client.start()
        defer { client.cancel() }

        // One file at a time keeps the protocol dumb and resumable; images
        // are the bulk, state.json is tiny.
        let fm = FileManager.default
        let imageNames = (try? fm.contentsOfDirectory(atPath: project.imagesURL.path)) ?? []
        for name in imageNames.sorted() {
            try client.upload(token: stored.token, projectName: project.id.uuidString,
                              file: project.imagesURL.appendingPathComponent(name))
        }
        if requestBuild {
            return try client.requestBuild(token: stored.token,
                                           projectName: project.id.uuidString,
                                           longestMM: project.enteredLongestMM ?? 0,
                                           detail: "full",
                                           bottomSkippedOnPurpose: project.bottomSkippedOnPurpose)
        }
        return nil
    }
}

/// The pairing token, in the Keychain and nowhere else.
enum KeychainToken {
    struct Stored {
        var token: String
        var macHost: String
        var macPort: UInt16
    }

    private static let service = "com.macrokinetic.scan2print.mac-helper"

    static func save(_ token: String, macHost: String, macPort: UInt16) throws {
        let payload = "\(token)|\(macHost)|\(macPort)"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "pairing",
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(payload.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func load() throws -> Stored? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "pairing",
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let payload = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        let parts = payload.split(separator: "|")
        guard parts.count == 3, let port = UInt16(parts[2]) else { return nil }
        return Stored(token: String(parts[0]), macHost: String(parts[1]), macPort: port)
    }

    static func forget() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "pairing",
        ]
        SecItemDelete(query as CFDictionary)
    }
}
