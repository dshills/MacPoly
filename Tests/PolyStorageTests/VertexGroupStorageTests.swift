import XCTest
import PolyCore
@testable import PolyStorage

final class VertexGroupStorageTests: XCTestCase {
    private func save(_ scene: DocumentSnapshot) throws -> (URL, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("groups-\(UUID().uuidString).macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try PackageWriter().write(snapshot: scene, to: url).manifest)
    }

    func testGroupsAndLimitsSurviveSaving() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        let weights = VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, Float($0 + 1) / 11) }))
        let group = VertexGroup(name: "Worn edge", weights: weights)
        data.vertexGroups = [group]
        data.modifiers = [ModifierSpec(kind: .smooth(factor: 0.5, iterations: 2), reach: .init(.group(group.id), inverted: true), hiddenIn: [.editMode]),
                          ModifierSpec(kind: .displace(strength: 0.1, scale: 2, octaves: 2, seed: 1), reach: .init(.mask))]
        scene.objects[id]?.kind = .mesh(data)
        let (url, manifest) = try save(scene)
        XCTAssertTrue(manifest.requiredFeatures.contains("vertex-groups.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.vertexGroups, [group])
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.vertexGroups.first?.weights.values, weights.values)
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.modifiers, data.modifiers)
    }

    func testProjectsWithoutGroupsStayAsTheyWere() throws {
        let scene = DocumentSnapshot.makeDefault()
        XCTAssertFalse(try save(scene).1.requiredFeatures.contains("vertex-groups.v1"))
        let text = String(decoding: try PackageCodec.encodeScene(from: scene), as: UTF8.self)
        for word in ["vertexGroups", "reach", "hiddenIn"] { XCTAssertFalse(text.contains("\"\(word)\"")) }
    }
}
