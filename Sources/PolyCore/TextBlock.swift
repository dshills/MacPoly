import Foundation

/// Plain, inert document content. Language selects presentation only.
/// No path, executable flag, grant or review is carried in a block.
public struct TextBlock: Identifiable, Equatable, Sendable {
    public enum Language: String, CaseIterable, Sendable {
        case plain, python
    }
    public let id: UUID
    public var name: String
    public var language: Language
    public var body: String

    public init(id: UUID = UUID(), name: String, language: Language = .plain, body: String = "") {
        self.id = id
        self.name = name
        self.language = language
        self.body = body
    }

    public static let maximumCount = 128
    public static let maximumBytes = 256 << 10
    public static let totalBytes = 2 << 20
    public var byteCount: Int { name.utf8.count + body.utf8.count }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.language == rhs.language && lhs.name.utf8.elementsEqual(rhs.name.utf8) &&
            lhs.body.utf8.elementsEqual(rhs.body.utf8)
    }

    public static func validate(_ blocks: [Self]) throws {
        guard blocks.count <= maximumCount else {
            throw PolyCoreError.invalidOperation("Keep at most 128 text blocks per document.")
        }
        var ids = Set<UUID>(), names = Set<String>(), bytes = 0
        for block in blocks {
            guard (1...160).contains(block.name.utf8.count),
                  block.name == block.name.trimmingCharacters(in:.whitespacesAndNewlines),
                  block.name.rangeOfCharacter(from:.controlCharacters) == nil,
                  ids.insert(block.id).inserted, names.insert(block.name).inserted else {
                throw PolyCoreError.invalidOperation("Each text needs a unique ID and a distinct name of 1–160 UTF-8 bytes.")
            }
            guard block.body.utf8.count <= maximumBytes, !block.body.utf8.contains(0) else {
                throw PolyCoreError.invalidOperation("Keep each text within 256 KiB of UTF-8 without null characters.")
            }
            bytes += block.byteCount
            guard bytes <= totalBytes else {
                throw PolyCoreError.invalidOperation("Keep all document text within 2 MiB.")
            }
        }
    }

    /// Recheck the original record when publishing local edits. A different
    /// block's edits can coexist with this one.
    public static func edit(_ original: Self?, to edited: Self?, in document: DocumentSnapshot) throws -> DocumentCommand {
        var next = document.textBlocks
        if let original {
            guard let index = next.firstIndex(of:original), edited == nil || original.id == edited?.id else {
                throw PolyCoreError.invalidOperation("That text changed or was removed. Reload before editing.")
            }
            if let edited { next[index] = edited } else { next.remove(at:index) }
        } else if let edited {
            next.append(edited)
        }
        try validate(next)
        guard next != document.textBlocks else { throw PolyCoreError.invalidOperation("No text changes to apply.") }
        return .setTextBlocks(next)
    }
}
