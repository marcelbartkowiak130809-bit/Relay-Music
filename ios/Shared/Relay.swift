import Foundation
import Security
#if !RELAY_PORTABLE
import NowPlaying
#endif

struct Playback: Codable, Sendable {
    struct Capabilities: Codable, Sendable {
        let play, previous, next, seek: Bool
        let shuffle, `repeat`: Bool?
    }
    let connected, playing: Bool
    let shuffle: Bool?
    let `repeat`: String?
    let volume: Double?
    let computer, title, artist, album, artKey: String
    let position, duration: Double
    let capabilities: Capabilities
    let appControl, appRunning: Bool?
}

#if !RELAY_PORTABLE
struct SessionData: RemoteMediaSessionAttributes, Sendable {
    let id: String
    let state: Playback
    var timestamp = Date()
}
#endif

enum RelayError: LocalizedError {
    case address, pairing, storage, server(String)
    var errorDescription: String? {
        switch self {
        case .address: "Enter the PC address and port from Relay using http:// or just IP:port. HTTPS is unsupported."
        case .pairing: "Pair again with the current PIN."
        case .storage: "Check shared Keychain signing."
        case .server(let message): message
        }
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Relay: Codable, Sendable {
    let base: URL
    private let token: String
    let id: String

    static func address(_ raw: String) throws -> URL {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s.contains("://") ? s : "http://" + s),
              u.scheme == "http", let host = u.host, let port = u.port,
              (1...65535).contains(port), u.user == nil, u.password == nil,
              u.query == nil, u.fragment == nil, u.path.isEmpty || u.path == "/" else {
            throw RelayError.address
        }
        let ip = host.split(separator: ".").compactMap { UInt8($0) }
        guard ip.count == 4, ip.map({ String($0) }).joined(separator: ".") == host,
              ip[0] == 10 || (ip[0] == 192 && ip[1] == 168) ||
              (ip[0] == 172 && (16...31).contains(ip[1])) ||
              (ip[0] == 100 && (64...127).contains(ip[1])) else { throw RelayError.address }
        return u
    }

    private static let network = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private func request(_ path: String, _ body: [String: Any]? = nil) async throws -> Data {
        var r = URLRequest(url: base.appendingPathComponent("api/" + path),
                           cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: ["library","playlist","playtrack","art","control"].contains(path) ? 35 : 12)
        r.setValue("1", forHTTPHeaderField: "X-Relay")
        if !token.isEmpty { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await Self.network.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode
        if code == 401 { throw RelayError.pairing }
        guard code == 200 else {
            let error = try? JSONDecoder().decode([String:String].self, from: data)
            throw RelayError.server(error?["error"] ?? "Relay request failed.")
        }
        return data
    }

    static func pair(_ address: String, pin: String) async throws -> Relay {
        struct Pair: Decodable { let token: String }
        let url = try Self.address(address)
        let temp = Relay(base: url, token: "", id: UUID().uuidString)
        let data = try await temp.request("pair", ["pin": pin])
        let key = try JSONDecoder().decode(Pair.self, from: data).token
        guard !key.isEmpty else { throw RelayError.pairing }
        let relay = Relay(base: url, token: key, id: temp.id)
        do { try relay.save() } catch {
            try? await relay.unpair()
            throw error
        }
        return relay
    }

    func state() async throws -> Playback {
        try JSONDecoder().decode(Playback.self, from: await request("state"))
    }
    func artwork() async throws -> Data { try await request("art") }
    func unpair() async throws { _ = try await request("unpair", [:]) }
    func control(_ action: String, value: Double? = nil) async throws {
        var body: [String:Any] = ["action": action]
        if let value { body["value"] = value }
        _ = try await request("control", body)
    }

    private static var query: [String:Any] {
        var result: [String:Any] = [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "RelayMusic",
         kSecAttrAccount as String: "Windows"]
#if !RELAY_PORTABLE
        result[kSecAttrAccessGroup as String] = Bundle.main.object(forInfoDictionaryKey: "RelayGroup") as? String ?? ""
#endif
        return result
    }
    static func load() -> Relay? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    func save() throws {
        var q = Self.query
        q[kSecValueData as String] = try JSONEncoder().encode(self)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw RelayError.storage }
    }
    static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw RelayError.storage }
    }
}

struct LibraryEntry: Decodable, Identifiable {
    let id: String
    let name, title, artist, duration: String?
}
struct LibraryPage: Decodable {
    let ok: Bool
    let items: [LibraryEntry]?
    let message, error: String?
    let complete: Bool?
}
extension Relay {
    func browse(_ id: String?) async throws -> LibraryPage {
        let bytes: Data
        if let id { bytes = try await request("playlist", ["id": id]) }
        else { bytes = try await request("library") }
        let page = try JSONDecoder().decode(LibraryPage.self, from: bytes)
        guard page.ok else { throw RelayError.server(page.error ?? "Library unavailable") }
        return page
    }
    func playTrack(_ id: String, in playlist: String) async throws {
        _ = try await request("playtrack", ["playlist": playlist, "track": id])
    }
}
