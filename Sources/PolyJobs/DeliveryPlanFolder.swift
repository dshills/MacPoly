import Foundation
import PolyCore
import PolyStorage

extension DeliveryPlan {
    /// The name of the project inside the folder of a saved plan.
    public static let savedPackage = "Source.macpoly"

    /// Saves the plan with a copy of the project in a new folder. The result is the plan file, ready to render here or on another Mac.
    public func save(_ snapshot: DocumentSnapshot, in parent: URL) throws -> URL {
        var plan = self
        plan.package = Self.savedPackage
        try plan.validate()
        let folder = parent.appendingPathComponent("\(generation)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            _ = try PackageWriter().write(snapshot: snapshot, to: folder.appendingPathComponent(plan.package))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let file = folder.appendingPathComponent("job.json")
            try encoder.encode(plan).write(to: file, options: .atomic)
            return file
        } catch {
            // The folder is new and only holds what was just written.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
