import Foundation
import PolyCore

extension PackageCodec {
    private static let assetKeys: Set<String> = ["id", "kind", "target", "name", "catalog", "tags", "author", "summary"]

    static func encodeAssets(_ document: DocumentSnapshot) -> CanonicalJSONValue {
        .array(document.assets.map { mark in
            var record: [String: CanonicalJSONValue] = [
                "id": .string(mark.id.uuidString.lowercased()), "kind": .string(mark.target.kind.rawValue),
                "target": .string(mark.target.id.uuidString.lowercased()),
                // Only for the library, which lists projects without opening them. The item itself holds the name.
                "name": .string(document.assetName(mark.target) ?? ""),
                "catalog": .string(mark.catalog), "tags": .array(mark.tags.map { .string($0) }),
                "author": .string(mark.author), "summary": .string(mark.summary)
            ]
            if let id = mark.previewID { record["preview"] = .string(id.uuidString) }
            return .object(record)
        })
    }

    static func decodeAssets(_ value: CanonicalJSONValue, member: String) throws -> [(mark: AssetMark, name: String)] {
        func invalid(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let entries = value.arrayValue, (1...AssetMark.maximumCount).contains(entries.count) else { throw invalid("Invalid asset list.") }
        return try entries.map { entry in
            guard let record = entry.objectValue, Set(record.keys).subtracting(["preview"]) == assetKeys,
                  let id = record["id"]?.stringValue.flatMap(UUID.init(uuidString:)),
                  let kind = record["kind"]?.stringValue.flatMap(AssetTarget.Kind.init(rawValue:)),
                  let target = record["target"]?.stringValue.flatMap(UUID.init(uuidString:)),
                  let name = record["name"]?.stringValue, let catalog = record["catalog"]?.stringValue,
                  let tags = record["tags"]?.arrayValue?.map(\.stringValue), !tags.contains(nil),
                  let author = record["author"]?.stringValue, let summary = record["summary"]?.stringValue else {
                throw invalid("Malformed or unsupported asset.")
            }
            var preview: ImageID?
            if let value = record["preview"] {
                guard let id = value.stringValue.flatMap(ImageID.init(uuidString:)) else { throw invalid("Malformed asset picture.") }
                preview = id
            }
            let mark = AssetMark(id: id, target: AssetTarget(kind: kind, id: target), catalog: catalog, tags: tags.compactMap { $0 },
                                 author: author, summary: summary, previewID: preview)
            guard mark.tidied() == mark else { throw invalid("An asset has text outside its limits.") }
            return (mark, name)
        }
    }
}

extension DocumentSnapshot {
    /// A damaged picture is offered for repair like any other image, so it does not stop the project from opening.
    func checkAssets() throws {
        guard !assets.isEmpty else { return }
        var readable = self
        for index in readable.assets.indices {
            if let id = readable.assets[index].previewID, images[id]?.isMissingOrCorrupt == true { readable.assets[index].previewID = nil }
        }
        try readable.validateAssets()
    }
}
