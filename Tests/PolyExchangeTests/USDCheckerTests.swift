import PolyCore
@testable import PolyExchange
import simd
import XCTest

/// Apple's own `usdchecker` reads what is written. It comes with macOS, or with Xcode on some versions.
final class USDCheckerTests: XCTestCase {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/Parity")

    private func run(_ tool: URL, _ arguments: [String]) throws -> (status: Int32, text: String) {
        let process = Process(), pipe = Pipe()
        (process.executableURL, process.arguments) = (tool, arguments)
        (process.standardOutput, process.standardError) = (pipe, pipe)
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func checker() throws -> URL {
        let usual = URL(fileURLWithPath: "/usr/bin/usdchecker")
        // Without the tool, a stand-in at the same place may only ask for Xcode.
        guard FileManager.default.isExecutableFile(atPath: usual.path), try run(usual, ["--help"]).status == 0 else {
            throw XCTSkip("This Mac has no working usdchecker, so nobody checked the USDZ files here. It comes with macOS or Xcode.")
        }
        return usual
    }

    private func check(_ scene: DocumentSnapshot, _ name: String, with tool: URL, line: UInt = #line) throws {
        let data = try USDExporter.exportUSDZ(snapshot: scene, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).data
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).usdz")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        // Warnings count as well.
        let result = try run(tool, ["--strict", file.path])
        XCTAssertEqual(result.status, 0, "\(name): \(result.text.prefix(2000))", line: line)
    }

    /// Two materials on one mesh, one of them with every kind of picture.
    private func painted() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeDefault(name: "Painted")
        func picture(_ name: String, _ color: [UInt8]) throws -> ImageID {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data((0..<64).flatMap { _ in color }), width: 8, height: 8, isSRGB: name == "Color").get()
            let image = PolyCore.ImageResource(name: name, format: .png, width: 8, height: 8, encodedBytes: png)
            doc.images[image.id] = image
            return image.id
        }
        var rich = MaterialResource(name: "Rich", baseColorTexture: TextureBinding(imageID: try picture("Color", [200, 120, 60, 255])))
        rich.metallicRoughnessTexture = TextureBinding(imageID: try picture("Finish", [0, 128, 200, 255]))
        rich.normalTexture = TextureBinding(imageID: try picture("Bumps", [140, 120, 250, 255]))
        rich.emissiveTexture = TextureBinding(imageID: try picture("Glow", [20, 10, 0, 255]))
        rich.emissiveFactor = [1, 1, 1]
        let plain = MaterialResource(name: "Plain", baseColorFactor: [0.2, 0.4, 0.8, 1])
        for material in [rich, plain] { doc.materials[material.id] = material }
        let id = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil }).id
        guard case .mesh(var data) = doc.objects[id]?.kind else { throw CocoaError(.featureUnsupported) }
        let mesh = try XCTUnwrap(doc.meshes[data.meshID])
        data.materialSlots = [rich.id, plain.id]
        doc.meshes[data.meshID] = try mesh.setFaceAttributes(faceIDs: mesh.faces.prefix(2).map(\.id), materialSlot: 1).get().mesh
        doc.objects[id]?.kind = .mesh(data)
        return doc
    }

    func testApplesCheckerAcceptsWhatIsWritten() throws {
        let tool = try checker(), scene = try painted()
        let text = try USDExporter.exportUSDA(snapshot: scene, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).usdaString
        XCTAssertTrue(text.contains("GeomSubset") && text.contains("NormalTexture"), "The scene has to hold what the checker looks at.")
        try check(scene, "Pictures and two materials", with: tool)
        for path in ["glb/walker.glb", "fbx/rig.fbx", "usd/motion.usda"] {
            let file = Self.fixtures.appending(path: path), format = try XCTUnwrap(ExchangeFormat(rawValue: file.pathExtension))
            try check(ExchangeRegistry.read(format, from: file).snapshot, path, with: tool)
        }
    }

    /// Files from before are read the same way as new ones.
    func testBothWaysToNameTheCoordinatesAreRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = try USDExporter.exportUSDA(snapshot: painted(), options: .init(approvedLosses: Set(ExchangeLossCode.allCases)))
        for (path, data) in made.textures {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let older = made.usdaString.replacingOccurrences(of: "string inputs:varname", with: "token inputs:varname")
            .split(separator: "\n").filter { !$0.contains("subsetFamily") }.joined(separator: "\n")
        XCTAssertNotEqual(older, made.usdaString)
        let scenes = try [made.usdaString, older].map { text in
            let file = folder.appending(path: "scene.usda")
            try Data(text.utf8).write(to: file)
            return try ExchangeRegistry.read(.usda, from: file, authorizedRoot: folder).snapshot
        }
        func summary(_ scene: DocumentSnapshot) -> [String] {
            scene.materials.values.map { "\($0.name) \($0.baseColorTexture != nil) \($0.normalTexture != nil) \($0.metallicRoughnessTexture != nil) \($0.emissiveTexture != nil)" }.sorted()
                + scene.meshes.values.map { mesh in "\(mesh.vertexCount) \(Set(mesh.faces.map(\.materialSlot)).count)" }.sorted() + scene.images.values.map(\.sha256).sorted()
        }
        XCTAssertEqual(summary(scenes[0]), summary(scenes[1]))
        XCTAssertTrue(summary(scenes[0]).contains("Rich true true true true"))
    }
}
