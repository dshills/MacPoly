// Import the static GLB, publish a new package, and inspect the reopened evaluated meshes.
import Foundation
import PolyExchange
import PolyStorage

@main private enum ForestReturn {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let result = try GLBImporter.importGLB(from: out.appendingPathComponent("Autumn-10.glb"))
        try JSONEncoder().encode(result.report).write(to: out.appendingPathComponent("import.json"))
        guard !result.isPartialPreview, !result.report.isBlocked, result.report.errors.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let project = out.appendingPathComponent("Autumn-10.macpoly")
        try PackageWriter().publishImport(result.snapshot, to: project)
        let saved = try PackageReader().read(at: project).snapshot
        try measureForest(saved, to: out.appendingPathComponent("native.json"))
    }
}
