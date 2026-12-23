import Foundation
import PolyCore

/// `paint/<material>.mppaint` holds the layers of one painted material. The flattened maps are ordinary images.
enum PaintMember {
    static func path(_ id: MaterialID) -> String { "paint/\(id.uuidString).mppaint" }

    static func materialID(_ path: String) -> MaterialID? {
        guard path.hasPrefix("paint/"), path.hasSuffix(".mppaint") else { return nil }
        let id = MaterialID(uuidString: String(path.dropFirst(6).dropLast(8)))
        // One spelling only, so that saving again writes the same member.
        return id.flatMap { self.path($0) == path ? $0 : nil }
    }

    static func decode(_ data: Data, path: String) throws -> PaintStack {
        do { return try PaintStack(encoded: data) } catch {
            throw StorageError.schemaValidationFailed(member: path, detail: error.localizedDescription)
        }
    }
}
