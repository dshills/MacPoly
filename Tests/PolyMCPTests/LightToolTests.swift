import PolyCore
@testable import PolyMCP
import XCTest

final class LightToolTests: XCTestCase {
    private func call(_ host: InMemoryMCPDocumentHost, _ settings: [String: JSONValue]) async throws -> (isError: Bool, text: String) {
        let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: "light_edit", arguments: settings)
        guard case .text(let text) = result.content.first else { throw CocoaError(.coderInvalidValue) }
        return (result.isError, text)
    }

    func testShapesALightAndRefusesWhatDoesNotFit() async throws {
        let host = InMemoryMCPDocumentHost()
        var scene = await host.readSnapshot()
        let mesh = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        _ = try await host.applyCommand(.addObject(object: SceneObject(name: "Lantern", collectionID: scene.rootCollectionID,
                                                                      kind: .light(LightData(kind: .point)))), label: "Add")
        let done = try await call(host, ["action": .string("set"), "light": .string("Lantern"), "size": .double(0.4), "temperature": .int(2700),
                                         "exposure": .int(1), "onlyObjects": .array([.string(mesh.name)]), "group": .string("Lanterns")])
        XCTAssertFalse(done.isError, done.text)
        XCTAssertTrue(done.text.contains(mesh.name))
        scene = await host.readSnapshot()
        let light = try XCTUnwrap(scene.objects.values.first { $0.name == "Lantern" }?.kind.lightData)
        XCTAssertEqual(light.shaping, LightShaping(sourceRadius: 0.2, temperatureKelvin: 2700, exposureStops: 1, reach: .only([mesh.id]), group: "Lanterns"))

        for bad: [String: JSONValue] in [["sunAngle": .int(1)], ["width": .int(1)], ["innerCone": .int(5)], ["temperature": .int(50)], ["softness": .int(1)],
                                         ["onlyObjects": .array([]), "exceptObjects": .array([])], ["onlyObjects": .array([.string("Nobody")])], [:]] {
            let reply = try await call(host, bad.merging(["action": .string("set"), "light": .string("Lantern")]) { a, _ in a })
            XCTAssertTrue(reply.isError, "\(bad)")
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, scene.revision)
        _ = try await call(host, ["action": .string("set"), "light": .string("Lantern"), "temperature": .null, "group": .null, "exceptObjects": .array([])])
        let end = await host.readSnapshot()
        XCTAssertEqual(end.objects.values.first { $0.name == "Lantern" }?.kind.lightData?.shaping, LightShaping(sourceRadius: 0.2, exposureStops: 1))
    }

    func testDescriptionsAreShort() {
        for schema in MCPToolRegistry.lightSchemas {
            for (name, value) in schema.inputSchema["properties"]?.objectValue ?? [:] {
                let text = value["description"]?.stringValue ?? ""
                XCTAssertTrue((1...200).contains(text.count), name)
            }
        }
    }
}
