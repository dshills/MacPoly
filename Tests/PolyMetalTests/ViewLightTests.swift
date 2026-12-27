import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

final class ViewLightTests: XCTestCase {
    func testLightsASceneWithoutLightsOfItsOwn() throws {
        let scene = DocumentSnapshot.makeDefault()
        XCTAssertTrue(ViewLight.suits(scene))
        for name in ViewLight.names {
            let lit = try XCTUnwrap(ViewLight.lit(scene, named: name))
            let lamps = lit.objects.values.filter { $0.renderVisible && $0.kind.lightData != nil }
            XCTAssertEqual(lamps.count, 1, name)
            let image = try XCTUnwrap(lit.environment.hdriImageID.flatMap { lit.images[$0] })
            let decoded = try HDRILoader.decodeRadianceHDR(data: image.encodedBytes)
            XCTAssertEqual(decoded.width, 512)
            XCTAssertTrue(lit.environment.hdriVisibleInBackground)
            // A stopped render goes on only if the scene is the same again.
            XCTAssertEqual(lit.objects.keys.sorted { $0.uuidString < $1.uuidString }, ViewLight.lit(scene, named: name)?.objects.keys.sorted { $0.uuidString < $1.uuidString })
        }
        XCTAssertNil(ViewLight.lit(scene, named: "disco"))
    }

    /// The wider sun of a new project is not the artist's choice. Its finished pictures stay in the light of the window.
    func testANewProjectKeepsTheLightOfTheView() throws {
        let scene = DocumentSnapshot.makeDefault().asNewScene()
        XCTAssertTrue(ViewLight.suits(scene))
        let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
        XCTAssertEqual(lit.objects.values.filter(\.renderVisible).compactMap { $0.kind.lightData?.shaping.sunAngleDegrees }, [LightShaping.newSunAngle])
        var shaped = scene
        for (id, object) in shaped.objects {
            guard var light = object.kind.lightData else { continue }
            light.shaping.sunAngleDegrees = 6
            shaped.objects[id]?.kind = .light(light)
        }
        XCTAssertFalse(ViewLight.suits(shaped))
    }

    private func assertKeepsLamp(_ scene: DocumentSnapshot, _ reason: String, line: UInt = #line) throws {
        XCTAssertFalse(ViewLight.suits(scene), reason, line: line)
        let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"), line: line)
        XCTAssertEqual(lit, scene, reason, line: line)
    }

    func testGoldenHourPreservesEditsUntilTheStarterIsRestored() throws {
        var start = DocumentSnapshot.makeDefault().asNewScene()
        start.renderSettings.viewLight = true
        let lamp = try XCTUnwrap(start.objects.values.first { $0.kind.lightData != nil })
        let original = try XCTUnwrap(lamp.kind.lightData)
        var scene = start
        func edit(_ reason: String, _ change: (inout LightData) -> Void) throws {
            var data = original
            change(&data)
            scene.objects[lamp.id]?.kind = .light(data)
            try assertKeepsLamp(scene, reason)
        }
        try edit("intensity") { $0.intensity = 0 }
        try edit("color") { $0.color.z = 0.2 }
        try edit("shadows") { $0.castsShadows = false }
        try edit("range") { $0.range = 8 }
        try edit("shaping") { $0.shaping.exposureStops = 1 }
        scene.objects[lamp.id]?.kind = .light(original)
        scene.objects[lamp.id]?.transform.rotation = .identity
        try assertKeepsLamp(scene, "direction")
        scene.objects[lamp.id]?.transform = lamp.transform
        scene.objects[lamp.id]?.transform.translation.x += 1
        try assertKeepsLamp(scene, "position")
        scene.objects[lamp.id]?.transform = lamp.transform
        scene.objects[lamp.id]?.transform.scale.y = 2
        try assertKeepsLamp(scene, "scale")

        scene.objects[lamp.id]?.transform = lamp.transform
        XCTAssertTrue(ViewLight.suits(scene))
        let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
        XCTAssertEqual(lit.objects[lamp.id]?.renderVisible, false)
        XCTAssertNotNil(lit.environment.hdriImageID)
        XCTAssertEqual(scene, start)
    }

    func testNoLampUsesTheViewButAReplacementKeepsItsLight() throws {
        var scene = DocumentSnapshot.makeDefault()
        let lamp = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil })
        scene.objects[lamp.id] = nil
        scene.objectOrder.removeAll { $0 == lamp.id }
        scene.collections[scene.rootCollectionID]?.objectIDs.removeAll { $0 == lamp.id }
        XCTAssertTrue(ViewLight.suits(scene))
        let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
        XCTAssertNotNil(lit.environment.hdriImageID)
        XCTAssertEqual(lit.objects.values.filter(\.renderVisible).compactMap { $0.kind.lightData }.count, 1)
        XCTAssertNil(scene.environment.hdriImageID)

        let own = SceneObject(name: lamp.name, collectionID: scene.rootCollectionID, childOrder: lamp.childOrder,
                              transform: lamp.transform, kind: .light(LightData(kind: .directional)))
        scene.objects[own.id] = own
        scene.objectOrder.append(own.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(own.id)
        try assertKeepsLamp(scene, "same name and transform, different directional light")
        scene.objects[own.id]?.name = "Sun"
        scene.objects[own.id]?.kind = lamp.kind
        try assertKeepsLamp(scene, "custom sun with starter settings")
    }

    func testGoldenHourRespectsTheLampsParentPlacementAndConstraints() throws {
        let start = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(start.objects.values.first { $0.kind.lightData != nil }?.id)
        let box = try XCTUnwrap(start.defaultInitialSelection.activeObjectID)
        var scene = start
        scene.objects[id]?.parentID = box
        try assertKeepsLamp(scene, "parent")
        scene = start
        scene.objects[id]?.constraints = [.init(kind: .copyRotation(targetObjectID: box, useX: true, useY: true, useZ: true))]
        try assertKeepsLamp(scene, "constraint")
        scene = start
        var layout = scene.editableSceneLayout()
        layout.updateScene { $0.placements[start.rootCollectionID] = Transform(translation: [0, 1, 0]) }
        scene.sceneLayout = layout
        try assertKeepsLamp(scene, "collection placement")
    }

    func testLampAnimationWinsEvenWhenTheRestValuesMatch() throws {
        var scene = DocumentSnapshot.makeDefault().asNewScene()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil }?.id)
        let box = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        var clip = AnimationClip(name: "Shot", tracks: [
            .init(target: .objectRotation(id), keyframes: [.init(tick: 0, value: .quat(.identity))])
        ])
        scene.clips[clip.id] = clip
        try assertKeepsLamp(scene, "rotation track")
        clip.tracks = [.init(target: .lightIntensity(id), keyframes: [.init(tick: 0, value: .scalar(12))])]
        scene.clips[clip.id] = clip
        try assertKeepsLamp(scene, "intensity track")
        let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
        let packet = SceneEvaluator().evaluate(snapshot: lit, clipID: clip.id, frame: 0, quality: .full)
        XCTAssertEqual(packet.lights.filter(\.renderVisible).map(\.intensity), [12])

        scene.clips[clip.id]?.tracks = []
        scene.propertyAnimation = PropertyAnimation(curves: [
            .init(clipID: clip.id, target: .init(id.rawValue, .lightGreen), keys: [.init(tick: 0, value: .scalar(0.1))])
        ])
        try assertKeepsLamp(scene, "color curve")
        scene.propertyAnimation = PropertyAnimation(drivers: [.init(target: .init(id.rawValue, .lightIntensity), expression: "8")])
        try assertKeepsLamp(scene, "driver")
        scene.clips[clip.id]?.tracks = [.init(target: .objectRotation(box), keyframes: [.init(tick: 0, value: .quat(.identity))])]
        scene.propertyAnimation = PropertyAnimation(drivers: [.init(target: .init(box.rawValue, .locationX), expression: "2")])
        XCTAssertTrue(ViewLight.suits(scene), "Animation on the cube leaves the starter alone")
    }

    private func lampsForStrip() throws -> (DocumentSnapshot, ObjectID, ObjectID, ObjectID) {
        var scene = DocumentSnapshot.makeDefault().asNewScene()
        scene.renderSettings.viewLight = true
        let key = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil }?.id)
        func hiddenLamp(_ name: String) -> ObjectID {
            let lamp = SceneObject(name: name, collectionID: scene.rootCollectionID, childOrder: scene.objectOrder.count,
                                   renderVisible: false, kind: .light(LightData()))
            scene.objects[lamp.id] = lamp
            scene.objectOrder.append(lamp.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(lamp.id)
            return lamp.id
        }
        let source = hiddenLamp("Source"), spare = hiddenLamp("Spare")
        return (scene, key, source, spare)
    }

    func testStripsCanPlayAnotherLampsKeysOnTheStarter() throws {
        let (start, key, source, spare) = try lampsForStrip()
        var scene = start
        let tracks = [
            AnimationTrack(target: .objectRotation(source), keyframes: [.init(tick: 0, value: .quat(.identity))]),
            AnimationTrack(target: .lightIntensity(source), keyframes: [.init(tick: 0, value: .scalar(17))])
        ]
        for track in tracks {
            let action = AnimationClip(name: "Source", tracks: [track])
            func bind(_ from: ObjectID, to target: ObjectID, muted: Bool = false) throws {
                let strip = ActionStrip(clip: action, muted: muted, slot: .init(source: from, target: target))
                let shot = AnimationClip(name: "Shot", action: .init(layers: [.init(name: "Layer", strips: [strip])]))
                scene.clips = [action.id: action, shot.id: shot]
                scene.renderSettings.activeClipID = shot.id
                try scene.validateActions()
            }
            try bind(source, to: spare)
            XCTAssertTrue(ViewLight.suits(scene), "The strip plays on the spare")
            try bind(spare, to: key)
            XCTAssertTrue(ViewLight.suits(scene), "The spare has no keys to play on the starter")
            try bind(source, to: key, muted: true)
            try assertKeepsLamp(scene, "Muted strips still own their destination")

            try bind(source, to: key)
            try assertKeepsLamp(scene, "Retargeted \(track.target)")
            let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
            let packet = SceneEvaluator().evaluate(snapshot: lit, frame: 0, quality: .full)
            let visible = packet.lights.filter(\.renderVisible)
            XCTAssertEqual(visible.map(\.objectID), [key])
            let lamp = try XCTUnwrap(visible.first)
            if case .objectRotation = track.target {
                XCTAssertEqual(lamp.worldDirection, [0, 0, -1])
            } else {
                XCTAssertEqual(lamp.intensity, 17)
            }
        }
    }

    func testStripRemapsPropertyCurvesWithoutTracks() throws {
        let (start, key, source, spare) = try lampsForStrip()
        let action = AnimationClip(name: "Properties", endFrame: 24)
        let other = AnimationClip(name: "Unrelated")
        let channels: [(AnimatedChannel, Double, Double)] = [
            (.lightRed, 1, 0.1), (.lightGreen, 0.98, 0.1), (.lightBlue, 0.95, 0.1), (.lightIntensity, 5, 17)
        ]
        for (channel, rest, end) in channels {
            func bound(_ from: ObjectID, to target: ObjectID, playing clip: AnimationClip, muted: Bool = false) throws -> DocumentSnapshot {
                var scene = start
                let strip = ActionStrip(clip: clip, muted: muted, slot: .init(source: from, target: target))
                let shot = AnimationClip(name: "Shot", action: .init(layers: [.init(name: "Layer", strips: [strip])]))
                scene.clips = [action.id: action, other.id: other, shot.id: shot]
                scene.renderSettings.activeClipID = shot.id
                scene.propertyAnimation = PropertyAnimation(curves: [
                    .init(clipID: action.id, target: .init(source.rawValue, channel), keys: [
                        .init(tick: 0, value: .scalar(rest)), .init(tick: action.endTick, value: .scalar(end))
                    ])
                ])
                try scene.validateActions()
                try scene.propertyAnimation?.validate(in: scene)
                return scene
            }

            XCTAssertTrue(ViewLight.suits(try bound(source, to: spare, playing: action)))
            XCTAssertTrue(ViewLight.suits(try bound(spare, to: key, playing: action)))
            XCTAssertTrue(ViewLight.suits(try bound(source, to: key, playing: other)))
            try assertKeepsLamp(bound(source, to: key, playing: action, muted: true), "Muted \(channel)")
            let scene = try bound(source, to: key, playing: action)
            try assertKeepsLamp(scene, "Retargeted \(channel)")
            let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
            for (frame, expected) in [(0, rest), (12, (rest + end) / 2)] {
                let packet = SceneEvaluator().evaluate(snapshot: lit, frame: frame, quality: .full)
                let visible = packet.lights.filter(\.renderVisible)
                XCTAssertEqual(visible.map(\.objectID), [key])
                let lamp = try XCTUnwrap(visible.first)
                let value = channel == .lightIntensity ? lamp.intensity : lamp.linearColor[channel.component]
                XCTAssertEqual(value, expected, accuracy: 1e-12, "\(channel) at frame \(frame)")
            }
        }
    }

    func testLeavesTheArtistsLightAlone() {
        var sky = DocumentSnapshot.makeDefault()
        sky.environment.hdriVisibleInBackground = true
        var fog = DocumentSnapshot.makeDefault()
        fog.environment.atmosphere.fogDensity = 0.1
        var lamp = DocumentSnapshot.makeDefault()
        let light = SceneObject(name: "Lamp", collectionID: lamp.rootCollectionID, kind: .light(LightData(kind: .point, intensity: 40)))
        lamp.objects[light.id] = light
        lamp.objectOrder.append(light.id)
        lamp.collections[lamp.rootCollectionID]?.objectIDs.append(light.id)
        for scene in [sky, fog, lamp] {
            XCTAssertFalse(ViewLight.suits(scene))
            XCTAssertEqual(ViewLight.lit(scene, named: "goldenHour")?.objects.count, scene.objects.count)
        }
    }

    /// A calculated sky and the sun that follows it come into the pictures untouched, whether the sky can be seen or only lights the scene.
    func testTheCalculatedSunAndSkyComeAlong() throws {
        let sky = SunSky(placement: .angles(elevation: 12, azimuth: 250), haze: 0.6)
        for isVisible in [true, false] {
            let start = DocumentSnapshot.makeDefault()
            var scene = try DocumentReducer.apply(command: start.commandToUse(sky), to: start, selection: SelectionState()).get().snapshot
            scene.environment.hdriVisibleInBackground = isVisible
            scene.renderSettings.viewLight = true
            let sun = try XCTUnwrap(scene.environment.sunSky?.sunLightID)
            XCTAssertFalse(ViewLight.suits(scene))
            for name in ViewLight.names {
                let shown = try XCTUnwrap(ViewLight.lit(scene, named: name))
                XCTAssertEqual(shown, scene, name)
                let packet = SceneEvaluator().evaluate(snapshot: shown, aspectRatio: 1)
                XCTAssertEqual(packet.environment.sunSky, scene.environment.sunSky)
                let light = try XCTUnwrap(packet.lights.first { $0.objectID == sun })
                XCTAssertLessThan(simd_distance(light.worldDirection, -sky.directionToSun), 1e-9, "The sun shines from where it stands in the sky")
                XCTAssertGreaterThan(light.linearColor.x, light.linearColor.z, "A low sun is warm")
            }
        }
    }

    func testAKeyLightWithSettingsOfItsOwnStays() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil }?.id)
        guard var light = scene.objects[id]?.kind.lightData else { return XCTFail("No light") }
        light.shaping.temperatureKelvin = 3200
        scene.objects[id]?.kind = .light(light)
        XCTAssertFalse(ViewLight.suits(scene))
        XCTAssertEqual(ViewLight.lit(scene, named: "goldenHour"), scene)
    }
}
