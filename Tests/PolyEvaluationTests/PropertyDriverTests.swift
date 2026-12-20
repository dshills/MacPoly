import XCTest
import simd
import PolyCore
import PolyEvaluation

final class PropertyDriverTests: XCTestCase {
    func testQ20StripTimingCorrectiveAndMaterialLightProperties() throws {
        var doc = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        var data = try XCTUnwrap(doc.objects[host]?.kind.meshData)
        let mesh = try XCTUnwrap(doc.meshes[data.meshID])
        let vertex = mesh.vertices[0]
        let shape = ShapeKey(name: "Corrective", vertexDeltas: [vertex.id: SIMD3(0.1,0,0)])
        data.shapeKeys = [shape]
        let material = MaterialResource()
        doc.materials[material.id] = material
        data.materialSlots = [material.id]
        doc.objects[host]?.kind = .mesh(data)
        let light = try XCTUnwrap(doc.objects.values.first { if case .light = $0.kind { return true }; return false })
        let lamp = AnimatedPath(light.id.rawValue, .lightIntensity)
        let rough = AnimatedPath(material.id.rawValue, .roughness)
        let weight = AnimatedPath(host.rawValue, .shapeWeight, element: shape.id.rawValue)
        let gain = CustomProperty(objectID: host, key: "gain", value: 2)
        let source = AnimationClip(name: "Source", endFrame: 24)
        let bias = AnimationClip(name: "Offset", endFrame: 24)
        let rate = try RationalRate(24000, 1001)
        let hour = 3600 * TimeClock.ticksPerSecond
        let reverse = ActionStrip(clip: source, start: 0, end: hour, repeats: 60, reversed: true)
        let add = ActionStrip(clip: bias, start: 0, end: hour, mix: .add, influence: 0.5)
        let clip = AnimationClip(name: "Master", endFrame: 86_314, action: ActionSettings(frameRate: rate, layers: [
            ActionLayer(name: "Backwards", strips: [reverse]), ActionLayer(name: "Add", strips: [add])
        ]))
        doc.clips = [source.id: source, bias.id: bias, clip.id: clip]
        let channelID = TrackID()
        doc.propertyAnimation = PropertyAnimation(curves: [
            .init(clipID: source.id, target: rough, keys: [
                .init(tick: 0, value: .scalar(0.2)), .init(tick: source.endTick, value: .scalar(0.6))]),
            .init(clipID: bias.id, target: rough, keys: [.init(tick: 0, value: .scalar(0.2))]),
            .init(id: channelID, clipID: source.id, target: lamp, keys: [
                .init(tick: 0, value: .scalar(0)), .init(tick: source.endTick, value: .scalar(5))],
                channel: .init(trackID: channelID, modifiers: [.affine(scale: 2, offset: 1)]))
        ], drivers: [
            .init(target: weight, expression: "clamp((l - 1) / 10, 0, 1)", variables: ["l": lamp]),
            .init(target: .init(material.id.rawValue, .emissionBlue), expression: "gain * w",
                  variables: ["w": weight, "gain": gain.path])
        ], custom: [gain])
        let original = doc.semanticHash()
        let evaluator = SceneEvaluator()
        for tick in [0, hour, hour / 60, hour / 120, hour * 59 / 60, hour / 240, 0] {
            let packet = evaluator.evaluate(snapshot: doc, clipID: clip.id, tick: tick)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let phase = tick == hour ? 0 : 1 - Double(tick % (hour/60)) / Double(hour/60)
            XCTAssertEqual(try XCTUnwrap(packet.materials[material.id]?.roughnessFactor), 0.3 + 0.4 * phase, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(packet.materials[material.id]?.emissiveFactor.z), 2 * phase, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(packet.lights.first(where: { $0.objectID == light.id })?.intensity),
                           1 + phase * 10, accuracy: 1e-9)
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == host })
            let output = try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
            XCTAssertEqual(output.vertices[0].position.x, vertex.position.x + 0.1 * phase, accuracy: 1e-6)
            let reference = SceneEvaluator(mode: .reference).evaluate(snapshot: doc, clipID: clip.id, tick: tick)
            XCTAssertTrue(packet.differences(from: reference).isEmpty)
        }
        for frame in stride(from: 0, through: 86_313, by: 127) {
            let tick = clip.tick(atFrame: frame)
            let exact = Double(frame) * (Double(TimeClock.ticksPerSecond) * 1001 / 24_000)
            XCTAssertLessThanOrEqual(abs(Double(tick) - exact), 0.500001)
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: tick)
            let phase = 1 - Double(tick % (hour/60)) / Double(hour/60)
            XCTAssertEqual(try XCTUnwrap(pose.shapeKeyWeights[shape.id]), phase, accuracy: 0.51 / Double(TimeClock.ticksPerSecond))
        }
        XCTAssertEqual(doc.semanticHash(), original)
    }

    func testInvalidArithmeticAndCyclesReturnNoPartialPose() throws {
        var doc = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID).rawValue
        let x = AnimatedPath(owner, .locationX), y = AnimatedPath(owner, .locationY)
        let a = PropertyDriver(target: x, expression: "a + 1", variables: ["a": y])
        let b = PropertyDriver(target: y, expression: "b", variables: ["b": x])
        doc.propertyAnimation = .init(drivers: [a,b])
        let cycle = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: nil, tick: 0)
        XCTAssertTrue(cycle.hasErrors)
        XCTAssertTrue(cycle.diagnostics.contains { $0.message.contains(x.description) && $0.message.contains(y.description) })
        doc.propertyAnimation = .init(drivers: [a,.init(target: y, expression: "1 / time")])
        let failed = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: nil, tick: 0)
        XCTAssertTrue(failed.diagnostics.contains { $0.message.contains(y.description) && $0.message.contains("zero") })
        XCTAssertTrue(failed.pose.propertyValues.isEmpty)
        let valid = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: nil, tick: TimeClock.ticksPerSecond)
        XCTAssertFalse(valid.hasErrors)
        XCTAssertEqual(valid.pose.objectTransforms[ObjectID(rawValue: owner)]?.translation.x, 2)
    }

    func testJointRotationInputAndSlotRetarget() throws {
        var doc = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let other = try XCTUnwrap(doc.objects.keys.first(where: { $0 != host }))
        let bone = JointNode(name: "Elbow")
        let rig = SkeletonResource(joints: [bone], poseOverrides: [bone.id: Transform(rotation: .init(axis: SIMD3(0,0,1), angleDegrees: 90))])
        doc.skeletons[rig.id] = rig
        let angle = AnimatedPath(rig.id.rawValue, .jointAngle, element: bone.id.rawValue)
        let source = AnimationClip(name: "Source")
        let strip = ActionStrip(clip: source, slot: ActionSlot(source: host, target: other))
        let master = AnimationClip(name: "Master", action: ActionSettings(layers: [.init(name: "Slot", strips: [strip])]))
        doc.clips = [master.id: master, source.id: source]
        doc.propertyAnimation = .init(curves: [
            .init(clipID: source.id, target: .init(host.rawValue, .locationX), keys: [.init(tick: 0, value: .scalar(42))])
        ], drivers: [.init(target: .init(host.rawValue, .locationZ), expression: "a / pi", variables: ["a": angle])])
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: master.id, tick: 0)
        XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[host]?.translation.z), 0.5, accuracy: 1e-12)
        XCTAssertEqual(pose.objectTransforms[other]?.translation.x, 42)
        XCTAssertNotEqual(pose.objectTransforms[host]?.translation.x, 42)
    }
}

extension PropertyDriverTests {
    func testProceduralAndShaderInputsInvalidateOnlyEvaluatedValues() throws {
        var doc = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        var data = try XCTUnwrap(doc.objects[host]?.kind.meshData)
        let sphere = GeometryNode(name: "Globe", kind: .primitiveSphere, parameters: ["radius": .float(1)])
        let output = GeometryNode(name: "Result", kind: .groupOutput)
        data.geometryGraph = .init(nodes: [sphere, output], links: [
            .init(fromNodeID: sphere.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
        let material = MaterialResource(shaderGraph: MaterialPreset.anisotropy.graph())
        doc.materials[material.id] = material
        data.materialSlots = [material.id]
        doc.objects[host]?.kind = .mesh(data)
        let radius = AnimatedPath(host.rawValue, .geometryInput, element: sphere.id.rawValue, key: "radius")
        let strength = AnimatedPath(material.id.rawValue, .shaderInput, key: "strength")
        doc.propertyAnimation = .init(drivers: [
            .init(target: strength, expression: "r / 4", variables: ["r": radius]),
            .init(target: radius, expression: "time + 1")
        ])
        let scene = SceneEvaluator()
        for second in [1, 0, 2, 1] {
            let packet = scene.evaluate(snapshot: doc, tick: Int64(second) * TimeClock.ticksPerSecond)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let instance = try XCTUnwrap(packet.instances.first(where: { $0.objectID == host }))
            let geometry = try XCTUnwrap(packet.meshes[instance.contentKey])
            XCTAssertEqual(geometry.localBounds.max.x, Double(second+1), accuracy: 1e-6)
            let resolved = try XCTUnwrap(packet.materials[material.id])
            let closure = try MaterialIR.compile(material: resolved).evaluate(uv: .zero)
            XCTAssertEqual(closure.anisotropy, Double(second+1) * 0.2, accuracy: 1e-9)
        }
        XCTAssertEqual(doc.objects[host]?.kind.meshData?.geometryGraph, data.geometryGraph)
        XCTAssertEqual(doc.materials[material.id], material)
    }
}
