// CPU-only probe. Link against the Debug MacPoly.debug.dylib as in cad_link.sh.
// From the repository root pass a fresh test folder. Only Python's parser runs, without Blender or the CLI.
import Foundation
import PolyCore
import PolyStorage
@testable import MacPoly

@main
struct GeometryPanelProbe {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        let source = root.appendingPathComponent("Garden 森.macpoly", isDirectory: true)
        let edited = root.appendingPathComponent("My edited copy 🌱.blend")
        let send = root.appendingPathComponent("New copy.blend")
        let returned = root.appendingPathComponent("New project.macpoly")
        try files.createDirectory(at: source, withIntermediateDirectories: false)
        try Data("edited".utf8).write(to: edited)
        let script = root.appendingPathComponent("Parser only.py")
        // Use the production parser but stop at the boundary where the exchange would start.
        let parser = """
        import json, runpy
        main = runpy.run_path("Scripts/geometry_bridge.py")["main"]
        main.__globals__["exchange"] = lambda args: print(json.dumps(vars(args), default=str))
        main()
        """
        try parser.write(to: script, atomically: true, encoding: .utf8)
        let blender = root.appendingPathComponent("Blender 5.3/Blender")
        let cli = root.appendingPathComponent("My App/Helpers/macpoly")

        let name = "Café du Monde • 輪"
        let limit = String(repeating: "輪", count: 21)
        var snapshot = DocumentSnapshot.makeEmpty()
        func add(_ name: String, starter: GeometryStarter? = .radial) {
            let kind = starter.map { ObjectKind.mesh(.init(meshID: MeshID(), geometryGraph: $0.graph())) } ?? .empty
            let object = SceneObject(name: name, collectionID: snapshot.rootCollectionID, kind: kind)
            snapshot.objects[object.id] = object
            snapshot.objectOrder.append(object.id)
        }
        for value in [name, limit, limit + "x", "North Dial", "--edited", "Twin", "", "   ", "A\nB", "A\0B"] { add(value) }
        add("Twin", starter: nil)
        add("Fence", starter: .fence)
        let manifest = source.appendingPathComponent("manifest.json")
        try Data("original".utf8).write(to: manifest)
        let exchange = GeometryExchange(snapshot: snapshot, savedManifest: try LocalFileSystem().fileIdentity(at: manifest))
        precondition(Set(exchange.names) == [name, limit, "North Dial", "--edited"])
        typealias Mode = GeometryExchange.Mode
        func arguments(_ mode: Mode, _ object: String?, _ edit: URL?, output: URL? = nil) throws -> [String] {
            try exchange.arguments(mode: mode, object: object, source: source, output: output ?? (edit == nil ? send : returned),
                                   edited: edit, script: script, blender: blender, cli: cli)
        }
        func parse(_ args: [String], mode: Mode, object: String?, edit: URL?) throws {
            let python = Process(), pipe = Pipe()
            python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            python.arguments = args
            python.standardOutput = pipe
            try python.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            python.waitUntilExit()
            precondition(python.terminationStatus == 0)
            let values = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            let names = values["object"] as! [String]
            // Swift string equality alone misses canonical decomposition across Process.
            precondition(names.map { Array($0.utf8) } == (object.map { [Array($0.utf8)] } ?? []))
            precondition(values["nested_ring"] as? Bool == (mode == .nestedRing))
            precondition(values["animated_scale"] as? Bool == (mode == .animatedScale))
            precondition(values["animated_copies"] as? Bool == (mode == .animatedCopies))
            precondition(values["source"] as? String == source.path && values["edited"] as? String == edit?.path)
            precondition(values["output"] as? String == (edit == nil ? send : returned).path)
            precondition(values["blender"] as? String == blender.path && values["cli"] as? String == cli.path)
        }
        func refuse<T>(_ text: String, _ body: () throws -> T) throws {
            do {
                _ = try body()
                preconditionFailure("Expected refusal containing \(text)")
            } catch PolyCoreError.invalidOperation(let reason) {
                precondition(reason.contains(text), reason)
            }
        }

        let profiles: [(Mode, String)] = [(.nestedRing, "--nested-ring"), (.animatedScale, "--animated-scale"),
                                          (.animatedCopies, "--animated-copies")]
        precondition(Mode.allCases == [.starters] + profiles.map(\.0))
        for edit in [nil, edited] {
            let output = edit == nil ? send : returned
            let base = ["-IB", script.path, source.path, output.path, "--blender", blender.path, "--cli", cli.path]
            let tail = edit.map { ["--edited", $0.path] } ?? []
            let starter = try arguments(.starters, nil, edit)
            precondition(starter == base + tail)
            try parse(starter, mode: .starters, object: nil, edit: edit)
            try refuse("all supported starters") { try arguments(.starters, name, edit) }
            for (mode, flag) in profiles {
                for valid in ["North Dial", name, limit, "--edited"] {
                    let actual = try arguments(mode, valid, edit)
                    if valid == "North Dial" { precondition(actual == base + [flag, "--object", valid] + tail) }
                    try parse(actual, mode: mode, object: valid, edit: edit)
                }
                for invalid in [nil, "", "   ", "Twin", "Fence", "Missing", limit + "x", "A\nB", "A\0B"] {
                    try refuse("uniquely named") { try arguments(mode, invalid, edit) }
                }
            }
            try refuse("new .") { try arguments(.starters, nil, edit, output: edit == nil ? edited : source) }
            try refuse("new .") { try arguments(.starters, nil, edit, output: edit == nil ? returned : send) }
            try refuse("new .") { try arguments(.starters, nil, edit, output: source.appendingPathComponent(output.lastPathComponent)) }
        }
        try refuse("edited .blend") { try arguments(.animatedScale, name, source) }
        let link = root.appendingPathComponent("dangling.blend")
        try files.createSymbolicLink(at: link, withDestinationURL: send)
        try refuse("new .") { try arguments(.nestedRing, name, nil, output: link) }
        let notice = "Omitted preview.png from the returned package to avoid a stale Finder thumbnail."
        let message = try GeometryExchange.status(log: Data("\(notice)\nresult\n".utf8), exitCode: 0, output: returned)
        precondition(message.contains(notice) && message.contains(returned.lastPathComponent))
        let saved = try GeometryExchange.status(log: Data(), exitCode: 0, output: send)
        precondition(saved == "Saved \(send.lastPathComponent)")
        try refuse("Keep the original Copy Scale key times") {
            try GeometryExchange.status(log: Data("geometry_bridge.py: error: Keep the original Copy Scale key times.\nBlender quit\n".utf8),
                                        exitCode: 2, output: returned)
        }
        try Data("replaced".utf8).write(to: manifest, options: .atomic)
        for edit in [nil, edited] {
            try refuse("saved project changed") { try arguments(.animatedCopies, name, edit) }
        }
        precondition(!files.fileExists(atPath: send.path) && !files.fileExists(atPath: returned.path))
        let original = try Data(contentsOf: edited)
        precondition(original == Data("edited".utf8))
        print("PASS Geometry Nodes panel • four modes both ways • saved names • output guards • notices and errors")
    }
}
