import XCTest
import PolyCore
import PolyStorage

final class CurveModifierPackageTests: XCTestCase {
    private let curve = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [1, 0, 0]), CurvePoint([3, 2, 1], incoming: [3, 1, 0])], basis: .bezier)

    private func scene(_ kinds: (ObjectID) -> [ModifierKind]) throws -> (DocumentSnapshot, host: ObjectID, curve: ObjectID) {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        let commands = [DocumentCommand.addGeometry(object: path, source: .curve(curve))]
            + kinds(path.id).map { .addModifier(objectID: host, modifier: ModifierSpec(kind: $0)) }
        let made = try DocumentReducer.apply(command: .batch(commands: commands, label: "Set up"), to: start, selection: .init()).get().snapshot
        return (made, host, path.id)
    }

    private func write(_ scene: DocumentSnapshot) throws -> (URL, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try PackageWriter().write(snapshot: scene, to: url).manifest)
    }

    func testSettingsSurviveSaveAndReopenBehindTheirOwnFeature() throws {
        let made = try scene { id in [
            .surface(.curve(.init(target: id, axis: .z, offset: -0.25, rollDegrees: 35, stretch: true))),
            .surface(.curveArray(.init(target: id, axis: .y, spacing: .fit, count: 7, distance: 0.4, gap: -0.1, offset: 0.2, rollDegrees: 90)))] }
        let (url, manifest) = try write(made.0)
        XCTAssertTrue(manifest.requiredFeatures.contains("curve-modifiers.v1"))
        XCTAssertFalse(manifest.requiredFeatures.contains("surface-modifiers.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.13.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.objects[made.host]?.kind.meshData?.modifiers, made.0.objects[made.host]?.kind.meshData?.modifiers)
        XCTAssertEqual(opened.curveSource(for: made.curve), curve)
        XCTAssertEqual(opened.semanticHash(), made.0.semanticHash())
    }

    func testRelativeArrayRequiresSpacingSupport() throws {
        let made = try scene { _ in [
            .array(count: 4, offset: [0,0,0.25], rotationDegrees: .zero, scale: .one, relativeOffset: [-1.5,0,1])
        ] }
        let (url, manifest) = try write(made.0)
        XCTAssertTrue(manifest.requiredFeatures.contains("relative-arrays.v1"))
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.semanticHash(), made.0.semanticHash())
    }

    func testStraightArraysKeepTheirStoredFormAndReader() throws {
        let made = try scene { _ in [.array(count: 3, offset: [2.5, 0, 0], rotationDegrees: .zero, scale: .one)] }
        let (url, manifest) = try write(made.0)
        XCTAssertFalse(manifest.requiredFeatures.contains("curve-modifiers.v1"))
        XCTAssertNotEqual(manifest.minimumReaderVersion, "1.13.0")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let text = try files.filter { $0.pathExtension == "json" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        XCTAssertTrue(text.contains("\"type\":\"array\"") || text.contains("\"type\" : \"array\""))
        for word in ["curveArray", "spacing", "rollDegrees"] { XCTAssertFalse(text.contains(word), word) }
    }

    func testLibraryCopiesFollowTheirOwnCurve() throws {
        let made = try scene { [.surface(.curveArray(.init(target: $0)))] }
        var shot = DocumentSnapshot.makeEmpty()
        for mode in [LibraryImport.link, .append] {
            let plan = try LibraryService.prepare(mode, source: made.0, path: "Chain.macpoly", destination: shot)
            shot = try DocumentReducer.apply(command: plan.command(), to: shot, selection: .init()).get().snapshot
        }
        let targets = shot.objects.values.compactMap { $0.kind.meshData?.modifiers.first?.kind.targetObjectID }
        XCTAssertEqual(targets.count, 2)
        XCTAssertEqual(Set(targets).count, 2)
        for id in targets { XCTAssertNotNil(shot.curveSource(for: id)) }
        XCTAssertFalse(targets.contains(made.curve))
    }
}
