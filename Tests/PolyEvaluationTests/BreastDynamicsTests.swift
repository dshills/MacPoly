import Foundation
import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class BreastDynamicsTests: XCTestCase {
    func testAnatomyMaskSamplingAndCanonicalVersions() throws {
        let original = StudioCharacter(.kai)
        let plain = try original.applyingBreastDynamicsPatch(Data("{}".utf8))
        let patch = Data(#"{"mask":[{"side":"left","x":0,"y":0,"radius":0.8,"value":0}]}"#.utf8)
        var painted = try plain.applyingBreastDynamicsPatch(patch)
        XCTAssertEqual([original.version, plain.version, painted.version], [1, 2, 3])
        let saved = try painted.encoded()
        XCTAssertEqual(try StudioCharacter.read(saved), painted)
        let first = try XCTUnwrap(painted.breastDynamics)
        XCTAssertEqual(try first.maskInfluence(left: true, x: 0, y: 0), 0)
        XCTAssertEqual(try first.maskInfluence(left: false, x: 0, y: 0), 1)
        XCTAssertEqual(try first.maskInfluence(left: true, x: 0.6, y: 0), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try first.maskInfluence(left: false, x: 1, y: 0), 0)
        XCTAssertThrowsError(try first.maskInfluence(left: true, x: .nan, y: 0))
        painted.breastDynamics?.mask?.append(.init(side: .both, x: 0.1, y: 0, radius: 0.3, value: 0.4))
        for side in [true, false] {
            XCTAssertEqual(try painted.breastDynamics!.maskInfluence(left: side, x: 0, y: 0), 0.4, accuracy: 1e-12)
        }
        let off = try painted.applyingBreastDynamicsPatch(Data(#"{"enabled":false}"#.utf8))
        XCTAssertEqual(off.version, 3)
        XCTAssertEqual(off.breastDynamics?.mask, painted.breastDynamics?.mask)
        XCTAssertEqual(try painted.applyingBreastDynamicsPatch(patch).encoded(), saved)
        let clean = try painted.applyingBreastDynamicsPatch(Data(#"{"mask":null}"#.utf8))
        XCTAssertEqual(try clean.encoded(), try plain.encoded())
        XCTAssertEqual(try painted.applyingBreastDynamicsPatch(Data("null".utf8)).encoded(), try original.encoded())
        painted.breastDynamics?.mask = nil
        XCTAssertEqual(painted.version, 2)
    }

    func testAnatomyMaskRejectsInvalidInputBeforeMutation() throws {
        var draft = StudioCharacter(.theo)
        draft.breastDynamics = .init()
        let baseline = try draft.encoded()
        let valid = #"{"side":"left","x":0,"y":0,"radius":0.8,"value":0}"#
        for field in ["[]", "42", "[null]", "[{}]", "[" + valid.replacingOccurrences(of: "left", with: "near") + "]",
                      "[" + valid.replacingOccurrences(of: "0.8", with: "0.01") + "]",
                      "[" + valid.replacingOccurrences(of: "value", with: "weigth") + "]",
                      "[" + valid.replacingOccurrences(of: #""x":0"#, with: #""x":2"#) + "]",
                      "[" + valid.dropLast() + #","unexpected":0}]"#,
                      "[" + Array(repeating: valid, count: 257).joined(separator: ",") + "]"] {
            XCTAssertThrowsError(try draft.applyingBreastDynamicsPatch(Data("{\"mask\":\(field)}".utf8)))
            XCTAssertEqual(try draft.encoded(), baseline)
        }
        var bad = try XCTUnwrap(JSONSerialization.jsonObject(with: baseline) as? [String:Any])
        bad["version"] = 3
        XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: bad)))
        draft.breastDynamics?.mask = [.init(side: .right, x: 0, y: 0, radius: 1, value: 0)]
        bad = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.encoded()) as? [String:Any])
        bad["version"] = 2
        XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: bad)))
        draft.breastDynamics?.mask = [.init(side: .right, x: 0, y: 0, radius: 1, value: .infinity)]
        XCTAssertThrowsError(try draft.validate())
    }

    func testMaskedBindingProtectsRestShapeRimAndOppositeSide() throws {
        var recipe = StudioCharacter(.kai)
        recipe.motion = .jump
        recipe.fittings.outerwear = .shirt
        let made = try recipe.make()
        let source = made.scene, body = made.bodyID
        let shirt = try XCTUnwrap(source.objects.values.first { $0.garment?.kind == .shirt }?.id)
        var settings = BreastDynamics()
        settings.shape.projection = 0.6
        let normal = try settings.prepare(recipe, in: source, body: body)
        settings.mask = [.init(side: .left, x: 0, y: 0, radius: 2, value: 0)]
        let painted = try settings.prepare(recipe, in: source, body: body)
        settings.mask = [.init(side: .both, x: 0, y: 0, radius: 2, value: 0)]
        let mirrored = try settings.prepare(recipe, in: source, body: body)
        settings.enabled = false
        let disabled = try settings.prepare(recipe, in: source, body: body)
        let rig = try XCTUnwrap(source.skeletons[made.skeletonID])
        let left = UInt16(rig.joints.count), right = left + 1
        for id in [body, shirt] {
            let meshID = try XCTUnwrap(source.objects[id]?.kind.meshData?.meshID)
            let original = try XCTUnwrap(source.objects[id]?.kind.meshData?.skinBinding)
            let expected = try XCTUnwrap(normal.scene.objects[id]?.kind.meshData?.skinBinding)
            let actual = try XCTUnwrap(painted.scene.objects[id]?.kind.meshData?.skinBinding)
            XCTAssertEqual(mirrored.scene.objects[id]?.kind.meshData?.skinBinding, original)
            XCTAssertEqual(disabled.scene.objects[id]?.kind.meshData?.skinBinding, original)
            let reference = try XCTUnwrap(normal.scene.meshes[meshID])
            let cut = try XCTUnwrap(painted.scene.meshes[meshID])
            defer { withExtendedLifetime((reference,cut)) {} }
            var pinned = 0, retained = 0
            for (v, w) in zip(reference.vertices, cut.vertices) {
                XCTAssertEqual(v.id, w.id)
                XCTAssertEqual(SIMD3<Double>(pgVec3d: v.position), SIMD3<Double>(pgVec3d: w.position))
                guard let base = expected.vertexWeights[v.id] else { continue }
                let next = try XCTUnwrap(actual.vertexWeights[v.id])
                if base.total(of: left) > 0 {
                    pinned += 1
                    XCTAssertEqual(next, original.vertexWeights[v.id])
                } else { XCTAssertEqual(next, base) }
                if base.total(of: right) > 0 { retained += 1 }
                XCTAssertEqual(next.shares.reduce(Float(0)) { $0 + $1.share }, 1, accuracy: 1e-5)
            }
            XCTAssertGreaterThan(pinned, 0)
            XCTAssertGreaterThan(retained, 0)
        }
        XCTAssertEqual(normal.controls.map(\.settings), painted.controls.map(\.settings))
        let clip = try XCTUnwrap(made.clipID)
        let a = try normal.animated([clip]), b = try painted.animated([clip])
        for f in stride(from: 0, through: source.clips[clip]!.endFrame, by: 3) {
            let p = AnimationEvaluator.evaluate(snapshot: a, clipID: clip, frame: f)
            let q = AnimationEvaluator.evaluate(snapshot: b, clipID: clip, frame: f)
            for (m,n) in zip(normal.controls, painted.controls) {
                XCTAssertEqual(p.jointTranslations[m.joint], q.jointTranslations[n.joint])
            }
        }
    }

    func testMotionPatchPreservesFittedPiecesAcrossReopen() throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .wave
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        let cut = try draft.make(animated: false).scene
        draft.breastDynamics = .init()
        // Give each piece a different small displacement on its actual cut.
        // Reading the recipe rechecks topology, positions and offset sizes.
        func fit(_ kind: Garment.Kind, byte: UInt8, animated: Bool = false) throws -> StudioCharacter.MotionFit {
            let piece = try XCTUnwrap(cut.objects.values.first { $0.garment?.kind == kind })
            let mesh = try XCTUnwrap(cut.meshes[try XCTUnwrap(piece.kind.meshData).meshID])
            var offsets = Data(count: mesh.vertexCount * 6)
            offsets[0] = byte
            var fields: [String: Any] = [
                "surface": StudioCharacter.MotionFit.stamp(mesh).base64EncodedString(),
                "offsets": offsets.base64EncodedString(), "limitMM": 8, "amount": 1
            ]
            if animated { fields["clip"] = draft.motion.rawValue }
            return try JSONDecoder().decode(StudioCharacter.MotionFit.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        draft[fit: .boots] = try fit(.boots, byte: 10)
        draft[fit: .gloves] = try fit(.gloves, byte: 20)
        draft[fit: .jacket] = try fit(.jacket, byte: 30)
        let masked = try draft.applyingBreastDynamicsPatch(Data(#"{"mask":[{"side":"both","x":0,"y":0,"radius":0.8,"value":0}]}"#.utf8))
        for kind in [Garment.Kind.jacket, .boots, .gloves] {
            XCTAssertEqual(masked[fit: kind], draft[fit: kind])
        }
        let off = try draft.applyingBreastDynamicsPatch(Data(#"{"enabled":false}"#.utf8))
        let reopened = try StudioCharacter.read(off.encoded())
        XCTAssertEqual(reopened.breastDynamics?.enabled, false)
        for kind in [Garment.Kind.jacket, .boots, .gloves] {
            XCTAssertNotNil(draft[fit: kind])
            XCTAssertEqual(reopened[fit: kind], draft[fit: kind])
        }
        draft.motionFit = try fit(.jacket, byte: 40, animated: true)
        let repainted = try draft.applyingBreastDynamicsPatch(Data(#"{"mask":[{"side":"right","x":0,"y":0,"radius":0.5,"value":0}]}"#.utf8))
        XCTAssertNil(repainted.motionFit)
        XCTAssertEqual(repainted[fit: .boots], draft[fit: .boots])
        let unchanged = try draft.applyingBreastDynamicsPatch(Data(#"{"enabled":true}"#.utf8))
        XCTAssertEqual(unchanged.motionFit, draft.motionFit)
        let changed = try draft.applyingBreastDynamicsPatch(Data(#"{"left":{"frequency":4}}"#.utf8))
        XCTAssertNil(changed.motionFit)
        XCTAssertEqual(changed[fit: .boots], draft[fit: .boots])
        XCTAssertEqual(changed[fit: .gloves], draft[fit: .gloves])
        let recut = try draft.applyingBreastDynamicsPatch(Data(#"{"shape":{"projection":0.5}}"#.utf8))
        XCTAssertFalse(recut.hasGarmentFit)
    }

    func testPartialUpdatesLinkAndClearWithoutLosingSettings() throws {
        let base = StudioCharacter(.kai)
        let unchanged = try base.encoded()
        for typo in [#"{"shape":{"projecton":0.3}}"#, #"{"left":{"typo":2}}"#, #"{"right":{"typo":2}}"#] {
            XCTAssertThrowsError(try base.applyingBreastDynamicsPatch(Data(typo.utf8)), typo)
            XCTAssertEqual(try base.encoded(), unchanged)
        }
        let first = try base.applyingBreastDynamicsPatch(Data(#"{"left":{"frequency":4},"right":{"support":0.6}}"#.utf8))
        XCTAssertEqual(first.breastDynamics?.right?.frequency, 4)
        XCTAssertEqual(first.breastDynamics?.right?.support, 0.6)
        let next = try first.applyingBreastDynamicsPatch(Data(#"{"right":null,"shape":{"projection":0.4}}"#.utf8))
        XCTAssertNil(next.breastDynamics?.right)
        XCTAssertEqual(next.breastDynamics?.left.frequency, 4)
        XCTAssertEqual(next.breastDynamics?.shape.projection, 0.4)
        for bad in [#"{"shap":{}}"#, #"{"shape":{"size":1}}"#, #"{"left":{"spring":3}}"#, #"{"armContact":0}"#, #"{"enabled":null}"#] {
            XCTAssertThrowsError(try first.applyingBreastDynamicsPatch(Data(bad.utf8)), bad)
        }
        XCTAssertEqual(try next.applyingBreastDynamicsPatch(Data("null".utf8)).encoded(), try base.encoded())
    }

    func testRecipeIsOptInAndVersioned() throws {
        var recipe = StudioCharacter(.kai)
        let legacy = try recipe.encoded()
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("breastDynamics"))
        recipe.breastDynamics = .init()
        XCTAssertEqual(recipe.version, 2)
        recipe.breastDynamics?.shape.projection = 0.6
        recipe.breastDynamics?.right = DynamicBone()
        recipe.breastDynamics?.right?.damping = 0.9
        XCTAssertEqual(try StudioCharacter.read(recipe.encoded()), recipe)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: recipe.encoded()) as? [String: Any])
        for invalid in [1, 3] {
            json["version"] = invalid
            XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: json)))
        }
        recipe.breastDynamics?.garmentSupport = 1.1
        XCTAssertThrowsError(try recipe.encoded())
        recipe.breastDynamics = nil
        XCTAssertEqual(try recipe.encoded(), legacy)
    }

    func testSupportedRunUsesTheFittedArmRadius() throws {
        var recipe = StudioCharacter(.kai)
        recipe.height = 1.76
        recipe.motion = .run
        recipe.fittings.outerwear = .shirt
        recipe.breastDynamics = .init()
        recipe.breastDynamics?.shape.projection = 0.6
        recipe.breastDynamics?.garmentSupport = 0.65
        let made = try recipe.make()
        let rig = try XCTUnwrap(made.scene.skeletons[made.skeletonID])
        let controls = try XCTUnwrap(rig.bodyDynamics)
        XCTAssertEqual(controls.count, 2)
        for control in controls {
            XCTAssertEqual(control.colliders.count, 4)
            let radius = try XCTUnwrap(control.colliders.first?.radius)
            XCTAssertGreaterThan(radius, 0.04)
            XCTAssertLessThan(radius, 0.065)
        }
    }

    func testDressedJumpBindsAndSettles() throws {
        var recipe = StudioCharacter(.kai)
        recipe.height = 1.76
        recipe.motion = .jump
        recipe.fittings.outerwear = .shirt
        recipe.fittings.ease = 0.16
        recipe.fittings.sleeves = 0.25
        let source = try recipe.make(at: [0.5,0,0.1])
        let clip = try XCTUnwrap(source.clipID)
        let original = try XCTUnwrap(source.scene.skeletons[source.skeletonID])
        let oldData = try XCTUnwrap(source.scene.objects[source.bodyID]?.kind.meshData)
        let old = try XCTUnwrap(source.scene.meshes[oldData.meshID])
        var settings = BreastDynamics()
        settings.shape.projection = 0.6
        settings.right = .init()
        settings.right?.support = 1
        settings.right?.travel.z = 0.001
        let setup = try settings.prepare(recipe, in: source.scene, body: source.bodyID)
        XCTAssertTrue(setup.protected.isEmpty)
        XCTAssertEqual(setup.influenced.count, 2)
        let scene = try setup.animated([clip])
        let rig = try XCTUnwrap(scene.skeletons[source.skeletonID])
        let controls = try XCTUnwrap(rig.bodyDynamics)
        XCTAssertEqual(controls.count, 2)
        let limit = controls[0].settings.travel
        XCTAssertGreaterThan(limit.z, 0.001)
        XCTAssertLessThan(limit.z, 0.006)
        XCTAssertEqual(limit.y, settings.left.travel.y)
        XCTAssertEqual(controls[1].settings.travel.z, 0.001)
        XCTAssertEqual(Array(rig.joints.prefix(original.joints.count)), original.joints)
        let after = try XCTUnwrap(scene.meshes[oldData.meshID])
        let skin = try XCTUnwrap(scene.objects[source.bodyID]?.kind.meshData?.skinBinding)
        XCTAssertEqual(after.vertexCount, old.vertexCount)
        var moved = 0
        for (v,w) in zip(old.vertices, after.vertices) {
            XCTAssertEqual(v.id, w.id)
            let a = SIMD3<Double>(pgVec3d: v.position), b = SIMD3<Double>(pgVec3d: w.position)
            if a == b { continue }
            moved += 1
            XCTAssertGreaterThan(a.z, 0)
            XCTAssertEqual(a.x, b.x, accuracy: 1e-8)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-8)
            let pull = try XCTUnwrap(skin.vertexWeights[w.id])
            XCTAssertEqual(pull.shares.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-5)
        }
        XCTAssertGreaterThan(moved, 0)
        let left = rig.joints[original.joints.count], right = rig.joints.last!
        var peak = 0.0
        for f in 0...scene.clips[clip]!.endFrame {
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip, frame: f)
            XCTAssertEqual(try XCTUnwrap(pose.jointTranslations[right.id]), right.restLocalTransform.translation)
            let offset = try XCTUnwrap(pose.jointTranslations[left.id]) - left.restLocalTransform.translation
            peak = max(peak, abs(offset.y))
        }
        XCTAssertGreaterThan(peak, 0.001)
        XCTAssertLessThanOrEqual(peak, settings.left.travel.y + 1e-6)
        settings.garmentSupport = 1
        let supported = try settings.prepare(recipe, in: source.scene, body: source.bodyID)
        XCTAssertTrue(supported.controls.allSatisfy { $0.settings.support == 1 })
        settings.enabled = false
        let off = try settings.prepare(recipe, in: source.scene, body: source.bodyID)
        XCTAssertEqual(off.scene.skeletons, source.scene.skeletons)
        XCTAssertEqual(off.scene.objects[source.bodyID]?.kind.meshData?.skinBinding, oldData.skinBinding)
        XCTAssertEqual(off.scene.clips, source.scene.clips)
    }
}
