import PolyCore
import PolyAutomation
@testable import PolyStorage
import XCTest

final class HairLayerStorageTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    func testDrawnHairSurvivesSavingAndDeclaresItsFeature() throws {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let start = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        let plain = try run(start.hairCommand(HairStyle(.bob), on: hero).command, start)
        XCTAssertFalse(try PackageFeature.requirements(for: plain, limits: .default).features.contains("hair-layers.v1"))
        // The ready styles leave the band of light to the look, so this one paints it on the locks to get its material.
        var style = try start.drawnStyle(.twinBraids, on: hero)
        style.layers = style.layers?.map { var layer = $0; layer.shine = 0.9; return layer }
        let made = try start.hairCommand(style, on: hero)
        var scene = try run(made.command, start)
        // Keys that the swing laid are still known as such after saving.
        let rig = try XCTUnwrap(scene.skeletons.values.first), bone = try XCTUnwrap(rig.joints.last)
        let keys = (0..<20).map { Keyframe(tick: Int64($0) * 2000, value: .quat(Quatd(axis: [0.3, 0.2, 0.9], angleDegrees: Double($0) * 7.3))) }
        let clip = AnimationClip(name: "Swing", tracks: [AnimationTrack(target: .jointRotation(rig.id, bone.id), keyframes: keys).markedAsSwing()])
        scene = try run(.createClip(clip: clip), scene)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("hair-layers.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.objects[made.objectID]?.hair, scene.objects[made.objectID]?.hair)
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())
        XCTAssertFalse(read.isReadOnly)
        XCTAssertEqual(read.clips[clip.id]?.tracks.first?.isSwing, true)
        // Newly drawn hair uses the chosen band strength. The fixed shade belongs to legacy styles.
        let original = try XCTUnwrap(scene.materials.values.first { $0.name == "Hero Hair Shine" })
        XCTAssertEqual(original.colorLink?.shade, 1 + style.tones.shineStrength)
        XCTAssertEqual(read.materials[original.id]?.colorLink, original.colorLink)
        // The light tone outlasts the drawn hair, and older versions cannot read it.
        let bob = try run(read.hairCommand(HairStyle(.bob), on: hero, replacing: made.objectID).command, read)
        XCTAssertTrue(try PackageFeature.requirements(for: bob, limits: .default).features.contains("hair-layers.v1"))
    }

    func testLayersOutOfRangeAreRefusedOnReading() throws {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let start = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        let made = try start.drawnHairCommand(.twinBraids, on: hero)
        var scene = try run(made.command, start)
        scene.objects[made.objectID]?.hair?.layers?[0].width = 50
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try { _ = try PackageWriter().write(snapshot: scene, to: url); _ = try PackageReader().read(at: url) }())
    }
}
