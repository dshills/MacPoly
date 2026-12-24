import Foundation

/// What an asset offers to other projects.
public struct AssetTarget: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case object, collection, material, world, pose, nodes, group
    }

    public let kind: Kind
    public let id: UUID

    public init(kind: Kind, id: UUID) {
        self.kind = kind
        self.id = id
    }

    public static func object(_ id: ObjectID) -> Self { .init(kind: .object, id: id.rawValue) }
    public static func collection(_ id: CollectionID) -> Self { .init(kind: .collection, id: id.rawValue) }
    public static func material(_ id: MaterialID) -> Self { .init(kind: .material, id: id.rawValue) }
    /// The sky, light and finish of the project. There is one in each, and it keeps its identity in saved copies.
    public static let world = Self(kind: .world, id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)))
}

/// Something in this project that other projects can use. It is always called what the item itself is called.
public struct AssetMark: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let target: AssetTarget
    /// Names from the outermost catalog inwards, joined by a slash. Empty for assets outside any catalog.
    public var catalog: String
    public var tags: [String]
    public var author: String
    public var summary: String
    public var previewID: ImageID?

    public init(id: UUID = UUID(), target: AssetTarget, catalog: String = "", tags: [String] = [], author: String = "",
                summary: String = "", previewID: ImageID? = nil) {
        self.id = id
        self.target = target
        self.catalog = catalog
        self.tags = tags
        self.author = author
        self.summary = summary
        self.previewID = previewID
    }

    public static let maximumCount = 4096
    public static let maximumTags = 32
    public static let maximumPreviewAxis = 1024
    static let maximumDepth = 8

    // MARK: - Text people type

    private static func words(_ text: String, limit: Int) -> String {
        var clean = String(String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while clean.utf8.count > limit { clean.removeLast() }
        return clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// " Furniture / Chairs/" becomes "Furniture/Chairs".
    public static func catalog(from text: String) -> String {
        text.split(separator: "/").map { words(String($0), limit: 64) }.filter { !$0.isEmpty }.prefix(maximumDepth).joined(separator: "/")
    }

    /// Tags without empty or repeated ones. "Oak" and "oak" are the same tag.
    public static func tags(from text: [String]) -> [String] {
        var seen = Set<String>()
        return Array(text.map { words($0, limit: 64) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(maximumTags))
    }

    /// The same mark with its text tidied up and kept within its limits.
    public func tidied() -> Self {
        var result = self
        result.catalog = Self.catalog(from: catalog)
        result.tags = Self.tags(from: tags)
        result.author = Self.words(author, limit: 128)
        result.summary = Self.words(summary, limit: 1024)
        return result
    }

    // MARK: - Checks

    static func validate(_ marks: [Self], in document: DocumentSnapshot) throws {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        guard marks.count <= maximumCount else { throw fail("A project can hold \(maximumCount) assets.") }
        guard Set(marks.map(\.id)).count == marks.count, Set(marks.map(\.target)).count == marks.count else {
            throw fail("Something is marked as an asset twice.")
        }
        for mark in marks {
            guard document.assetName(mark.target) != nil else { throw fail("An asset is missing from the project.") }
            guard mark.tidied() == mark else { throw fail("An asset has a catalog, tag, author or description outside its limits.") }
            if let id = mark.previewID {
                guard let image = document.images[id], image.format != .hdr,
                      max(image.width, image.height) <= maximumPreviewAxis else { throw fail("An asset has an unusable picture.") }
            }
        }
    }

    // MARK: - Edits

    /// Marks something, or replaces its existing mark. The picture is stored with the project.
    public static func set(_ mark: Self, preview: ImageResource? = nil, in document: DocumentSnapshot) throws -> DocumentCommand {
        var mark = mark.tidied(), next = document.assets, added = [DocumentCommand](), after = document
        if let preview {
            mark.previewID = preview.id
            if document.images[preview.id] == nil {
                added.append(.addImage(image: preview))
                after.images[preview.id] = preview
            }
        }
        if let index = next.firstIndex(where: { $0.target == mark.target }) {
            next[index] = Self(id: next[index].id, target: mark.target, catalog: mark.catalog, tags: mark.tags, author: mark.author,
                               summary: mark.summary, previewID: mark.previewID)
        } else {
            next.append(mark)
        }
        try validate(next, in: after)
        let label = next.count > document.assets.count ? "Mark as Asset" : "Edit Asset"
        return .batch(commands: added + [.setAssets(next)], label: label)
    }

    public static func remove(_ targets: Set<AssetTarget>, in document: DocumentSnapshot) throws -> DocumentCommand {
        let next = document.assets.filter { !targets.contains($0.target) }
        guard next.count < document.assets.count else { throw PolyCoreError.invalidOperation("That is not an asset.") }
        return .setAssets(next)
    }
}

public extension DocumentSnapshot {
    /// The name of what an asset stands for, or nil when it is not in the project.
    func assetName(_ target: AssetTarget) -> String? {
        switch target.kind {
        case .object: objects[ObjectID(target.id)]?.name
        case .collection: target.id == rootCollectionID.rawValue ? nil : collections[CollectionID(target.id)]?.name
        case .material: materials[MaterialID(target.id)]?.name
        case .world: target == .world ? "World" : nil
        case .pose: savedPose(target.id)?.pose.name
        case .nodes: geometryGraphHost(NodeGraphID(rawValue: target.id)).flatMap { objects[$0]?.kind.meshData?.geometryGraph?.name }
        case .group: (nodeGroups.first { $0.id.rawValue == target.id } ?? geometryGroupSource().first { $0.id.rawValue == target.id })?.name
        }
    }

    func asset(_ target: AssetTarget) -> AssetMark? { assets.first { $0.target == target } }

    /// Like reference pictures, these are not scene content, so `referencedImages()` leaves them out.
    var assetPreviewIDs: Set<ImageID> { Set(assets.compactMap(\.previewID)) }

    func validateAssets() throws { try AssetMark.validate(assets, in: self) }
}

extension DocumentSnapshot {
    /// Replaces the marks and drops pictures nothing uses anymore.
    mutating func replaceAssets(with marks: [AssetMark]) {
        let gone = assetPreviewIDs.subtracting(marks.compactMap(\.previewID))
        assets = marks
        guard !gone.isEmpty, unknownOptionalJSON["manifest:sourceInventory"] == nil else { return }
        let used = usedImageIDs
            .union(materials.values.flatMap { $0.shaderGraph?.maps?.images ?? [] })
        for id in gone where !used.contains(id) { images[id] = nil }
    }

    /// An asset goes away together with what it stands for.
    mutating func pruneAssets() {
        guard !assets.isEmpty else { return }
        let kept = assets.compactMap { mark -> AssetMark? in
            guard assetName(mark.target) != nil else { return nil }
            var mark = mark
            if let id = mark.previewID, images[id] == nil { mark.previewID = nil }
            return mark
        }
        if kept != assets { replaceAssets(with: kept) }
    }
}
