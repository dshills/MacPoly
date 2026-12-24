import XCTest
import PolyCore
@testable import PolyStorage

final class CurveToolStorageTests: XCTestCase {
    private func adding(_ name: String, _ source: GeometrySource, to scene: DocumentSnapshot) throws -> (DocumentSnapshot, MeshID) {
        let id = MeshID(), object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: id)))
        return (try DocumentReducer.apply(command: .addGeometry(object: object, source: source), to: scene, selection: .init()).get().snapshot, id)
    }

    func testOnlyNewFieldsAskForTheNewReader() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let plain = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [0.1, 0.5, 0]), CurvePoint([3, 1, 0]), CurvePoint([6, 0, 0])], basis: .bezier)
        // The exact text that 1.14 wrote.
        XCTAssertEqual(String(decoding: try GeometrySource.curve(CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([1, 0, 0])])).encoded(), as: UTF8.self),
            #"{"curve":{"basis":"poly","bevelRadius":0.08,"capEnds":true,"cyclic":false,"degree":3,"fill":false,"knots":"clamped","points":[{"position":[0,0,0],"radius":1,"tilt":0,"weight":1},{"position":[1,0,0],"radius":1,"tilt":0,"weight":1}],"profileSides":12,"resolution":12,"taperEnd":1,"taperStart":1,"trimEnd":1,"trimStart":0}}"#)
        XCTAssertFalse(String(decoding: try GeometrySource.text(TextSource(text: "a", baseline: plain)).encoded(), as: UTF8.self).contains("baselineLink"))
        let (base, pathID) = try adding("Path", .curve(plain), to: .makeEmpty())
        XCTAssertEqual(try PackageWriter().write(snapshot: base, to: file).manifest.requiredFeatures, ["geometry-sources.v1"])

        var typed = plain, shaped = plain
        typed.points[1].incomingKind = .smooth
        shaped.profile = CurveProfile(.rounded)
        var followed = plain
        followed.profile = try CurveProfile(copying: plain, link: pathID, tubeRadius: 0.08)
        followed.points = [CurvePoint([0, 0, 0]), CurvePoint([0, 0, 90])]
        var baseline = TextSource(text: "abc", heightMeters: 0.3, bevelSize: 0, baseline: typed)
        let sources: [GeometrySource] = [.curve(typed), .curve(shaped), .curve(followed), .text(baseline),
            { baseline.baseline = plain; baseline.baselineLink = pathID; return .text(baseline) }(),
            .loft(LoftSource(sections: [typed, typed.translated(by: [0, 0, 2])]))]
        for source in sources {
            XCTAssertTrue(source.usesCurveTools)
            let (scene, id) = try adding("User", source, to: base)
            let written = try PackageWriter().write(snapshot: scene, to: file)
            XCTAssertEqual(written.manifest.requiredFeatures, ["curve-tools.v1", "geometry-sources.v1"])
            XCTAssertEqual(written.manifest.minimumReaderVersion, "1.16.0")
            let read = try PackageReader().read(at: file).snapshot
            XCTAssertFalse(read.isReadOnly)
            XCTAssertEqual(read.geometrySources[id], source)
            XCTAssertEqual(read.meshes[id]?.contentHashHex, scene.meshes[id]?.contentHashHex)
            XCTAssertEqual(read.semanticHash(), scene.semanticHash())
            var old = written.manifest
            old.requiredFeatures.removeAll { $0 == "curve-tools.v1" }
            XCTAssertThrowsError(try PackageFeature.validate(manifest: old, snapshot: scene, limits: .default))
        }
    }

    func testBrokenProfilesAreRefusedWhenRead() throws {
        var curve = CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([3, 1, 0])])
        curve.profile = CurveProfile(.square)
        let text = String(decoding: try GeometrySource.curve(curve).encoded(), as: UTF8.self)
        XCTAssertNoThrow(try JSONDecoder().decode(GeometrySource.self, from: Data(text.utf8)))
        for (good, bad) in [("\"scale\":1", "\"scale\":0"), ("\"scale\":1", "\"scale\":1e300"), ("\"resolution\":12,\"scale\"", "\"resolution\":999999999999,\"scale\""),
                            ("\"cyclic\":true", "\"cyclic\":7"), ("[1,1,0]", "[1,1]")] {
            XCTAssertTrue(text.contains(good), good)
            XCTAssertThrowsError(try JSONDecoder().decode(GeometrySource.self, from: Data(text.replacingOccurrences(of: good, with: bad).utf8)), bad)
        }
        let label = String(decoding: try GeometrySource.text(TextSource(text: "a", baseline: curve, baselineLink: MeshID())).encoded(), as: UTF8.self)
        let start = try XCTUnwrap(label.range(of: "\"baseline\":")), end = try XCTUnwrap(label.range(of: ",\"baselineLink\""))
        XCTAssertThrowsError(try JSONDecoder().decode(GeometrySource.self, from: Data(label.replacingCharacters(in: start.lowerBound..<label.index(after: end.lowerBound), with: "").utf8)))
    }
}
