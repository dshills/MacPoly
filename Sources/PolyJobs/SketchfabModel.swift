import Foundation
import PolyCore

/// The offline index deliberately contains no remote links except validated public thumbnails.
/// Model links, license links and archive endpoints are derived from trusted constants.
struct SketchfabModel: Codable, Sendable {
    enum License: String, Codable {
        case by = "322a749bcfa841b29dff1e8a1bb74b0b"
        case zero = "7c23a1ba438d4306920229c12afcb5f9"

        var title: String { self == .by ? "CC BY 4.0" : "CC0 1.0" }
        var address: String { self == .by ? "creativecommons.org/licenses/by/4.0/" : "creativecommons.org/publicdomain/zero/1.0/" }
        init?(_ raw: [String: Any], detail: Bool) {
            guard let value = (raw["uid"] as? String) ?? (raw["uri"] as? String)?.components(separatedBy: "/").last,
                  let id = License(rawValue: value),
                  raw["label"] as? String == (id == .by ? "CC Attribution" : "CC0 Public Domain") else { return nil }
            if detail || raw["url"] != nil {
                guard raw["uri"] as? String == "https://api.sketchfab.com/v3/licenses/" + value,
                      raw["slug"] as? String == (id == .by ? "by" : "cc0"),
                      let url = raw["url"] as? String, ["http://", "https://"].contains(where: { url == $0 + id.address })
                else { return nil }
            }
            self = id
        }
    }

    let id, title, username, authorID, published: String
    let license: License
    let category: String
    let tags: [String]
    let bytes: Int64
    let faces, vertices: Int
    let thumbnail: URL?

    static let categories = [
        "Animals & Pets", "Architecture", "Art & Abstract", "Cars & Vehicles", "Characters & Creatures",
        "Cultural Heritage & History", "Electronics & Gadgets", "Fashion & Style", "Food & Drink",
        "Furniture & Home", "Music", "Nature & Plants", "News & Politics", "People", "Places & Travel",
        "Science & Technology", "Sports & Fitness", "Weapons & Military"
    ]

    static func slug(_ category: String) -> String {
        category.lowercased().replacingOccurrences(of: " & ", with: "-").replacingOccurrences(of: " ", with: "-")
    }

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func text(_ value: String, limit: Int) -> String? {
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty, result.utf8.count <= limit, result.rangeOfCharacter(from: .controlCharacters) == nil,
              result.rangeOfCharacter(from: .newlines) == nil else { return nil }
        return result
    }

    private static func safeThumbnail(_ url: URL, id: String) -> Bool {
        OnlineAssetTransfer.accepts(url, hosts: ["media.sketchfab.com"]) && url.query == nil && url.fragment == nil &&
        url.absoluteString.utf8.count <= 512 && url.standardized.path.hasPrefix("/models/\(id)/thumbnails/") &&
        ["jpg", "jpeg", "png", "webp"].contains(url.pathExtension.lowercased())
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    /// Search provides sizes. The detail endpoint instead supplies canonical license information.
    init?(_ object: [String: Any], detail: Bool = false, category filter: String? = nil) {
        guard Self.boolean(object["isDownloadable"]) == true, Self.boolean(object["isAgeRestricted"]) == false,
              !detail || Self.boolean(object["isProtected"]) == false,
              let uid = object["uid"] as? String, Self.validID(uid),
              let user = object["user"] as? [String: Any], let author = user["uid"] as? String, Self.validID(author),
              let username = user["username"] as? String, let name = object["name"] as? String,
              let date = object["publishedAt"] as? String, let rights = object["license"] as? [String: Any],
              let license = License(rights, detail: detail), let faceCount = object["faceCount"] as? Int,
              let vertexCount = object["vertexCount"] as? Int else { return nil }
        self.id = uid
        self.authorID = author
        self.username = username
        self.title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.published = date
        self.license = license
        self.faces = faceCount
        self.vertices = vertexCount
        let archives = object["archives"] as? [String: Any]
        let weights = ["glb", "gltf"].compactMap { kind -> Int64? in
            guard let record = archives?[kind] as? [String: Any], let size = record["size"] as? Int else { return nil }
            return Int64(size)
        }
        bytes = weights.first(where: { (1...OnlineAssetTransfer.maximum).contains($0) }) ?? (detail ? OnlineAssetTransfer.maximum : 0)
        let names = (object["categories"] as? [[String: Any]] ?? []).compactMap { item -> String? in
            guard let name = (item["slug"] ?? item["name"]) as? String else { return nil }
            return Self.categories.first(where: { name == Self.slug($0) })
        }
        if let filter, !names.contains(filter) { return nil }
        self.category = filter ?? names.first ?? "Other"
        self.tags = ((object["tags"] as? [[String: Any]] ?? []).compactMap {
            ($0["name"] as? String).flatMap { Self.text($0, limit: 80) }
        }.prefix(24)) + names
        let previews = (object["thumbnails"] as? [String: Any])?["images"] as? [[String: Any]] ?? []
        thumbnail = previews.compactMap { image -> (Int, URL)? in
            guard let width = image["width"] as? Int, (128...1024).contains(width),
                  let size = image["size"] as? Int, (1...2_000_000).contains(size),
                  let address = image["url"] as? String, let url = URL(string: address),
                  Self.safeThumbnail(url, id: uid) else { return nil }
            return (abs(width - 320), url)
        }.min(by: { $0.0 < $1.0 })?.1
        guard valid else { return nil }
    }

    var valid: Bool {
        Self.validID(id) && Self.validID(authorID) && Self.text(title, limit: 400) == title &&
        Self.text(username, limit: 100) == username && Self.text(published, limit: 50) == published &&
        (Self.categories.contains(category) || category == "Other") &&
        (1...OnlineAssetTransfer.maximum).contains(bytes) && (1...2_000_000).contains(faces) &&
        (1...4_000_000).contains(vertices) && tags.count <= 48 && tags.allSatisfy { Self.text($0, limit: 80) == $0 } &&
        (thumbnail.map { Self.safeThumbnail($0, id: id) } ?? true)
    }

    var asset: OnlineAsset {
        let fields = [id, title, username, authorID, published, license.rawValue, String(faces), String(vertices)]
        let revision = ImageResource.computeSHA256Hex(Data(fields.joined(separator: "\n").utf8))
        return OnlineAsset(id: id, name: title, category: category, dimensions: [], bytes: bytes,
                           thumbnail: thumbnail, source: URL(string: "https://sketchfab.com/models/" + id)!,
                           author: username, license: license.title, licenseURL: URL(string: "https://" + license.address)!,
                           revision: revision, tags: tags)
    }
}
