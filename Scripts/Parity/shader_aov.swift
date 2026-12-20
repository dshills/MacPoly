import Foundation
import PolyStorage

@main
enum MakeShaderProbe {
    static func main() throws {
        let scene = try ShaderPassFixture.scene()
        let package = URL(fileURLWithPath: CommandLine.arguments[1])
        _ = try PackageWriter().write(snapshot: scene, to: package)
        let reopened = try PackageReader().read(at: package)
        guard !reopened.snapshot.isReadOnly, reopened.snapshot.semanticHash() == scene.semanticHash() else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}
