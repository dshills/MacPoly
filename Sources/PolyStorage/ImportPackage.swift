import Foundation
import PolyCore

extension PackageWriter {
    /// Reopen the staged document and compare semantic content before publishing
    /// an import. Use the same exclusive rename as migration, including races.
    @discardableResult
    public func publishImport(_ snapshot: DocumentSnapshot, to package: URL) throws -> PackageWriteResult {
        var options = PackageWriteOptions()
        options.isMigrationCopy = true
        return try write(snapshot: snapshot, to: package, options: options)
    }
}
