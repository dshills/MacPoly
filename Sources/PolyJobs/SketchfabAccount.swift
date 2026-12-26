import Foundation
import PolyCore
import Security

/// Personal API tokens are used only by the authenticated Sketchfab endpoints.
/// Neither provider values nor cached model records ever hold a token.
public enum SketchfabAccount {
    public static let tokenURL = URL(string: "https://sketchfab.com/settings/password")!

    private static var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "MacPoly.Sketchfab",
         kSecAttrAccount as String: "personal-api-token",
         kSecAttrSynchronizable as String: false]
    }

    public static func isConnected() async -> Bool {
        SecItemCopyMatching(key as CFDictionary, nil) == errSecSuccess
    }

    static func checked(_ token: String) throws -> String {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (20...256).contains(value.utf8.count), value.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw LibraryError("Enter the personal API token from Sketchfab account settings.") }
        return value
    }

    public static func connect(token: String) async throws -> String {
        struct Profile: Decodable { let username: String }
        let value = try checked(token)
        let response = try await SketchfabAPI.get("me", token: value)
        guard let profile = try? JSONDecoder().decode(Profile.self, from: response),
              let name = SketchfabModel.text(profile.username, limit: 100) else {
            throw LibraryError("Sketchfab could not verify this account.")
        }
        try Task.checkCancellation()
        let data = Data(value.utf8)
        var attributes = key
        attributes[kSecAttrLabel as String] = "MacPoly Sketchfab"
        attributes[kSecValueData as String] = data
        let add = SecItemAdd(attributes as CFDictionary, nil)
        guard add == errSecSuccess || (add == errSecDuplicateItem &&
              SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess)
        else { throw LibraryError("Couldn’t save the Sketchfab token. Unlock your Mac’s Keychain and try again.") }
        return name
    }

    public static func disconnect() async throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LibraryError("Couldn’t remove the Sketchfab token. Unlock your Mac’s Keychain and try again.")
        }
    }

    static func token() throws -> String {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw LibraryError("Connect your Sketchfab account in the Library to download this model.")
        }
        return try checked(value)
    }
}

enum SketchfabAPI {
    static let base = URL(string: "https://api.sketchfab.com/v3/")!

    static func get(_ path: String, query: [URLQueryItem] = [], token: String? = nil) async throws -> Data {
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        guard OnlineAssetTransfer.accepts(url, hosts: ["api.sketchfab.com"]) else {
            throw LibraryError("Invalid Sketchfab address.")
        }
        var request = URLRequest(url: url)
        request.setValue(OnlineAssetTransfer.agent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            guard path == "me" || (path.hasPrefix("models/") && path.hasSuffix("/download") &&
                SketchfabModel.validID(String(path.dropFirst(7).dropLast(9)))), query.isEmpty else {
                throw LibraryError("Invalid Sketchfab account request.")
            }
            request.setValue("Token " + (try SketchfabAccount.checked(token)), forHTTPHeaderField: "Authorization")
        }
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 40
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let response: URLResponse
        var data = Data()
        do {
            let result = try await session.bytes(for: request, delegate: NoRedirect())
            response = result.1
            let maximum = 2 << 20
            guard response.expectedContentLength <= maximum else { throw LibraryError("Oversized Sketchfab metadata.") }
            for try await byte in result.0 {
                guard data.count < maximum else { throw LibraryError("Oversized Sketchfab metadata.") }
                data.append(byte)
            }
        } catch let error as LibraryError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw LibraryError("Couldn’t reach Sketchfab. Check your connection and try again.")
        }
        try Task.checkCancellation()
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw LibraryError("Sketchfab returned an invalid response.")
        }
        switch status {
        case 200: return data
        case 401: throw LibraryError("Sketchfab couldn’t verify your token. Connect again in the Library.")
        case 403: throw LibraryError("Sketchfab denied access. Check your account and the model’s download permissions.")
        case 404: throw LibraryError("Sketchfab could not find this model.")
        case 429: throw LibraryError("Sketchfab’s request limit was reached. Try again later.")
        default: throw LibraryError("Sketchfab request failed (HTTP \(status)). Try again later.")
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
