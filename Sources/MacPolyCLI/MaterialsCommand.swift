import Foundation
import PolyCore
import PolyStorage

/// Draws the materials that come with the app. The app's build runs it.
enum MaterialsCommand {
    static let help = """
    Usage: macpoly make-materials --output <folder> [--family <name>] [--pixels N]

    Draw the materials that come with MacPoly and save one project per family into a
    new folder. The app's build does this. The projects carry small pictures; MacPoly
    draws the full ones when a material is used. --pixels draws them N points wide first.
    """

    static func run(_ args: [String]) -> CLIExitCode {
        if args == ["--help"] || args == ["-h"] {
            print(help)
            return .ok
        }
        var values = [String: String](), rest = args[...]
        while let key = rest.popFirst() {
            guard ["--output", "--family", "--pixels"].contains(key), values[key] == nil, let value = rest.popFirst(), !value.hasPrefix("--") else {
                return fail(help, .usage)
            }
            values[key] = value
        }
        let pixels = values["--pixels"].flatMap(Int.init)
        guard let output = values["--output"], values["--pixels"] == nil || pixels.map((64...8192).contains) == true else { return fail(help, .usage) }
        let folder = URL(fileURLWithPath: output, isDirectory: true)
        let families = values["--family"].map { [$0] } ?? RealMaterialLibrary.families
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for family in families {
                let project = try RealMaterialLibrary.project(family, pixels: pixels)
                _ = try PackageWriter().write(snapshot: project, to: folder.appendingPathComponent("\(family) Materials.macpoly"))
                print("\(family): \(project.materials.count) materials")
            }
            return .ok
        } catch {
            return fail(error.localizedDescription, .ioOrPermission)
        }
    }

    private static func fail(_ message: String, _ code: CLIExitCode) -> CLIExitCode {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return code
    }
}
