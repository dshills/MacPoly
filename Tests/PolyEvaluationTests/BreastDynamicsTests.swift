import Foundation
import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class BreastDynamicsTests: XCTestCase {
    func testNaturalV1ResponseContract() throws {
        let draft = try StudioCharacter(.theo).applyingDynamicsPreset(.naturalV1)
        let chest = try XCTUnwrap(draft.breastDynamics)
        let lower = try XCTUnwrap(draft.lowerBodyDynamics)
        let upper = try XCTUnwrap(draft.upperBodyDynamics)
        XCTAssertTrue(chest.enabled && lower.enabled && upper.enabled)
        XCTAssertTrue(chest.armContact && upper.armContact)
        XCTAssertEqual(chest.shape, .init())
        XCTAssertNil(chest.mask)
        XCTAssertNil(chest.right)
        XCTAssertNil(lower.seatHeight)
        XCTAssertEqual([chest.garmentSupport, lower.garmentSupport, upper.garmentSupport], [0,0,0])
        XCTAssertEqual(upper.breathing, .followPose)
        XCTAssertEqual(upper.breathAmount, 0.55)
        let pairs = [lower.glutes, lower.thighs, upper.abdomen, upper.waist, upper.upperArms]
        XCTAssertTrue(pairs.allSatisfy { $0.enabled && $0.right == nil && $0.mask == nil })
        let bones = [chest.left] + pairs.map(\.left)
        XCTAssertEqual(bones.map(\.frequency), [3,4.2,5,4.8,5.2,5.8])
        XCTAssertEqual(bones.map(\.travel), [[0.018,0.028,0.014],[0.010,0.014,0.012],[0.008,0.010,0.009],
                                            [0.007,0.009,0.010],[0.008,0.007,0.006],[0.005,0.008,0.007]])
        for (i,bone) in bones.enumerated() {
            XCTAssertEqual(bone.inertia, 0.7)
            XCTAssertEqual(bone.support, 0)
            XCTAssertEqual(bone.damping, i == 0 ? 0.7 : 0.82)
            XCTAssertEqual(bone.gravityResponse, i == 0 ? 0.45 : 0.28)
            XCTAssertEqual(bone.tiltDegrees, i == 0 ? 9 : 3)
        }
        let figure = try draft.make()
        XCTAssertEqual(figure.scene.skeletons[figure.skeletonID]?.bodyDynamics?.count, 12)
    }

    func testNaturalV1PreservesVersionedInputsAndAuthoredOverrides() throws {
        var source = StudioCharacter(.theo)
        for version in 1...7 {
            switch version {
            case 2:
                source.breastDynamics = .init()
                source.breastDynamics?.enabled = false
                source.breastDynamics?.shape.projection = 0.4
                source.breastDynamics?.right = DynamicBone()
                source.breastDynamics?.right?.inertia = 0
            case 3: source.breastDynamics?.mask = [.init(side: .left, x: 0, y: 0, radius: 1, value: 0)]
            case 4:
                source.lowerBodyDynamics = .init()
                source.lowerBodyDynamics?.thighs.enabled = false
                source.lowerBodyDynamics?.seatHeight = 0.47
            case 5:
                source.upperBodyDynamics = .init()
                source.upperBodyDynamics?.breathAmount = 0
            case 6:
                source.layers = .layered
                source[groom: "Side Locks"].setLocked(true, guides: [0])
            case 7: source.portraitMaterials = true
            default: break
            }
            let original = try source.encoded()
            XCTAssertEqual(source.version, version)
            let before = try StudioCharacter.read(original)
            let after = try before.applyingDynamicsPreset(.naturalV1)
            XCTAssertEqual(after.version, max(5,version))
            XCTAssertFalse(after.hasMissingDynamics)
            let bytes = try after.encoded()
            XCTAssertEqual(try StudioCharacter.read(bytes), after)
            XCTAssertEqual(try after.applyingDynamicsPreset(.naturalV1).encoded(), bytes)
            var restored = after
            if before.breastDynamics == nil { restored.breastDynamics = nil }
            if before.lowerBodyDynamics == nil { restored.lowerBodyDynamics = nil }
            if before.upperBodyDynamics == nil { restored.upperBodyDynamics = nil }
            XCTAssertEqual(try restored.encoded(), original)
        }
        var invalid = StudioCharacter(.kai)
        invalid.detail = .lowPoly
        XCTAssertThrowsError(try invalid.applyingDynamicsPreset(.naturalV1))
        XCTAssertNil(invalid.breastDynamics)
    }

    func testUpperRecipeHasStrictIndependentProfilesAndCanonicalClear() throws {
        let legacy = StudioCharacter(.kai)
        let chest = try legacy.applyingBreastDynamicsPatch(Data("{}".utf8))
        let painted = try chest.applyingBreastDynamicsPatch(Data(#"{"mask":[{"side":"both","x":0,"y":0,"radius":1,"value":0}]}"#.utf8))
        let lower = try painted.applyingLowerBodyDynamicsPatch(Data("{}".utf8))
        for source in [legacy, chest, painted, lower] {
            let before = try source.encoded()
            let patch = Data(#"{"waist":{"left":{"frequency":6},"right":{"damping":1}},"breathing":"hold","upperArms":{"mask":[{"side":"left","x":0,"y":0,"radius":0.8,"value":0}]}}"#.utf8)
            let draft = try source.applyingUpperBodyDynamicsPatch(patch)
            XCTAssertEqual(draft.version, 5)
            let profile = try XCTUnwrap(draft.upperBodyDynamics)
            XCTAssertEqual(profile.waist.right?.frequency, 6)
            XCTAssertEqual(profile.waist.right?.damping, 1)
            XCTAssertEqual(profile.breathing, .hold)
            XCTAssertEqual(try profile.upperArms.maskInfluence(left: true, x: 0.5, y: 0), 0.15625)
            XCTAssertEqual(try profile.upperArms.maskInfluence(left: false, x: 0.5, y: 0), 1)
            XCTAssertEqual(try StudioCharacter.read(draft.encoded()), draft)
            let relink = Data(#"{"enabled":false,"waist":{"right":null},"upperArms":{"mask":null}}"#.utf8)
            let linked = try draft.applyingUpperBodyDynamicsPatch(relink)
            XCTAssertEqual(linked.version, 5)
            XCTAssertNil(linked.upperBodyDynamics?.waist.right)
            XCTAssertNil(linked.upperBodyDynamics?.upperArms.mask)
            XCTAssertEqual(try linked.applyingUpperBodyDynamicsPatch(Data("null".utf8)).encoded(), before)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.encoded()) as? [String: Any])
            for invalid in [source.version,6] {
                object["version"] = invalid
                XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: object)))
            }
        }
        for bad in [#"{"abdomen":{"right":{"typo":1}}}"#, #"{"waist":{"left":{"damping":0}}}"#,
                    #"{"upperArms":{"mask":[]}}"#, #"{"breathing":"loop"}"#, #"{"breathAmount":1.01}"#,
                    #"{"garmentSupport":-1}"#, #"{"armContact":4}"#, #"{"waist":null}"#] {
            XCTAssertThrowsError(try lower.applyingUpperBodyDynamicsPatch(Data(bad.utf8)))
        }
        var simple = legacy
        simple.detail = .lowPoly
        XCTAssertThrowsError(try simple.applyingUpperBodyDynamicsPatch(Data("{}".utf8)))
    }

    func testTorsoAndSleeveSharesPreserveExistingRigAndAttachments() throws {
        var recipe = StudioCharacter(.theo)
        recipe.fittings.outerwear = .shirt
        recipe.fittings.sleeves = 0.8
        recipe.outfit = .fitted
        let cut = try recipe.make(animated: false)
        recipe.breastDynamics = .init()
        recipe.lowerBodyDynamics = .init()
        let base = try XCTUnwrap(recipe.dynamicsSetup(in: cut.scene, body: cut.bodyID))
        let old = try XCTUnwrap(base.scene.skeletons[cut.skeletonID])
        let first = UInt16(old.joints.count)
        // Bind the new fields on an already fitted cut. No pose solution
        // is needed to inspect donor conservation and the fixed boundaries.
        recipe.upperBodyDynamics = .init()
        func prepare(_ draft: StudioCharacter) throws -> BreastDynamics.Setup {
            try XCTUnwrap(draft.dynamicsSetup(in: cut.scene, body: cut.bodyID))
        }
        let active = try prepare(recipe)
        let next = try XCTUnwrap(active.scene.skeletons[cut.skeletonID])
        XCTAssertEqual(Array(next.joints.prefix(old.joints.count - 6)), Array(old.joints.dropLast(6)))
        XCTAssertEqual(next.bodyDynamics?.count, 12)
        XCTAssertEqual(next.joints.suffix(6).map(\.name), ["Abdomen.L","Abdomen.R","Waist.L","Waist.R","UpperArmSoft.L","UpperArmSoft.R"])
        let top = try XCTUnwrap(cut.scene.objectOrder.first { cut.scene.objects[$0]?.garment?.kind == .shirt })
        let pin = Data(#"{"upperArms":{"mask":[{"side":"left","x":0,"y":0,"radius":2,"value":0}]}}"#.utf8)
        let pinned = try prepare(recipe.applyingUpperBodyDynamicsPatch(pin))
        let human = try HumanBones(old)
        let parents = try [human.spine!,human.left.upperArm,human.right.upperArm].map { id in
            UInt16(try XCTUnwrap(old.joints.firstIndex { $0.id == id }))
        }
        for id in [cut.bodyID,top] {
            let before = try XCTUnwrap(base.scene.objects[id]?.kind.meshData?.skinBinding?.vertexWeights)
            let after = try XCTUnwrap(active.scene.objects[id]?.kind.meshData?.skinBinding?.vertexWeights)
            let masked = try XCTUnwrap(pinned.scene.objects[id]?.kind.meshData?.skinBinding?.vertexWeights)
            var touched = Set<UInt16>()
            for (v, value) in after where value != before[v] {
                let initial = try XCTUnwrap(before[v])
                let edited = try XCTUnwrap(masked[v])
                XCTAssertEqual(value.shares.map(\.share).reduce(0,+), 1, accuracy: 1e-6)
                var returned = [Float](repeating: 0, count: 3)
                for share in value.shares where share.bone >= first {
                    touched.insert(share.bone)
                    let n = Int(share.bone - first)
                    returned[max(0,n-3)] += share.share
                    XCTAssertEqual(edited.total(of: share.bone), n == 4 ? 0 : share.share, accuracy: 1e-6)
                }
                for (i,bone) in parents.enumerated() {
                    XCTAssertEqual(value.total(of: bone) + returned[i], initial.total(of: bone), accuracy: 1e-6)
                }
                for share in initial.shares where !parents.contains(share.bone) {
                    XCTAssertEqual(value.total(of: share.bone), share.share, accuracy: 1e-6)
                }
            }
            XCTAssertEqual(touched.count, 6)
        }
        recipe.upperBodyDynamics?.enabled = false
        XCTAssertEqual(try prepare(recipe).controls.count, 6)
    }

    func testUpperBreathTracksHeavyAndBouncyPosesAcrossPreviewAndInsertion() throws {
        for style: HumanMove.Style in [.heavy, .bouncy] {
            var recipe = StudioCharacter(.theo)
            recipe.motion = .idle
            recipe.controls.style = style
            recipe.fittings.outerwear = .shirt
            recipe.fittings.sleeves = 0.72
            recipe.upperBodyDynamics = .init()
            recipe.upperBodyDynamics?.armContact = false
            recipe.upperBodyDynamics?.abdomen.left.gravityResponse = 0
            recipe.upperBodyDynamics?.abdomen.left.inertia = 0
            recipe.lowerBodyDynamics = .init()
            var preview = StudioCharacter.Preview()
            let shown = try preview.prepare(recipe, animated: true)
            let made = try StudioCharacter.read(recipe.encoded()).make()
            let clip = try XCTUnwrap(made.scene.clips[XCTUnwrap(made.clipID)])
            let rig = try XCTUnwrap(made.scene.skeletons[made.skeletonID])
            let controls = try XCTUnwrap(rig.bodyDynamics)
            let displayed = try XCTUnwrap(shown.scene.skeletons[shown.skeletonID]?.bodyDynamics)
            XCTAssertEqual(controls.count, 10)
            let rest = try XCTUnwrap(rig.joints.first { $0.id == controls[4].joint }).restLocalTransform.translation
            var values = [Double]()
            for i in 0...clip.endFrame {
                let a = AnimationEvaluator.evaluate(snapshot: made.scene, clipID: clip.id, frame: i)
                let b = AnimationEvaluator.evaluate(snapshot: shown.scene, clipID: shown.clipID, frame: i)
                for j in controls.indices {
                    let p = try XCTUnwrap(a.jointTranslations[controls[j].joint])
                    let q = try XCTUnwrap(b.jointTranslations[displayed[j].joint])
                    XCTAssertLessThan(simd_distance(p,q), 1e-6)
                    if j == 4 { values.append(simd_distance(p,rest)) }
                }
            }
            let peak = try XCTUnwrap(values.max())
            XCTAssertGreaterThan(peak, 0.003)
            let crossings = values.indices.filter { i in
                let prev = values[(i+values.count-1) % values.count]
                return prev < peak/2 && values[i] >= peak/2
            }
            XCTAssertEqual(crossings.count, style == .bouncy ? 2 : 1)
        }
    }

    func testIdleBreathIsPoseDrivenHeldOrAbsentAndNeverAddedToRun() throws {
        var recipe = StudioCharacter(.kai)
        recipe.motion = .run
        recipe.fittings.outerwear = .shirt
        let cut = try recipe.make()
        let run = try XCTUnwrap(cut.clipID)
        let idle = try XCTUnwrap(cut.scene.clips.keys.first { $0 != run })
        recipe.upperBodyDynamics = .init()
        recipe.upperBodyDynamics?.waist.enabled = false
        recipe.upperBodyDynamics?.upperArms.enabled = false
        recipe.upperBodyDynamics?.armContact = false
        recipe.upperBodyDynamics?.abdomen.left.gravityResponse = 0
        recipe.upperBodyDynamics?.abdomen.left.inertia = 0
        func samples(_ mode: UpperBodyDynamics.Breathing, clip: ClipID) throws -> [Double] {
            recipe.upperBodyDynamics?.breathing = mode
            let setup = try XCTUnwrap(recipe.dynamicsSetup(in: cut.scene, body: cut.bodyID))
            let doc = try setup.animated([clip], idle: [idle])
            let helper = try XCTUnwrap(doc.skeletons[cut.skeletonID]?.joints.suffix(2).first)
            let full = try XCTUnwrap(doc.clips[clip])
            let original = try XCTUnwrap(cut.scene.clips[clip])
            XCTAssertEqual(Array(full.tracks.prefix(original.tracks.count)), original.tracks)
            let track = try XCTUnwrap(full.tracks.first { $0.target == .jointTranslation(cut.skeletonID,helper.id) })
            return track.keyframes.compactMap { key in
                guard case let .vec3(p) = key.value else { return nil }
                return simd_distance(p,helper.restLocalTransform.translation)
            }
        }
        let follow = try samples(.followPose, clip: idle)
        XCTAssertGreaterThan(follow.max()! - follow.min()!, 0.001)
        XCTAssertEqual(follow.first!,follow.last!,accuracy:1e-6)
        let held = try samples(.hold, clip: idle)
        XCTAssertGreaterThan(held.min()!,0.001)
        XCTAssertLessThan(held.max()! - held.min()!,1e-9)
        XCTAssertLessThan(try samples(.off, clip: idle).max()!,1e-9)
        XCTAssertLessThan(try samples(.followPose, clip: run).max()!,1e-9)
        recipe.upperBodyDynamics?.garmentSupport = 1
        XCTAssertLessThan(try samples(.hold, clip: idle).max()!,1e-9)
    }

    func testLowerPatchesPreserveEarlierRecipesAndRejectUnknownSettings() throws {
        let original = StudioCharacter(.kai)
        let chest = try original.applyingBreastDynamicsPatch(Data("{}".utf8))
        let painted = try chest.applyingBreastDynamicsPatch(Data(#"{"mask":[{"side":"left","x":0,"y":0,"radius":1,"value":0}]}"#.utf8))
        let patch = Data(#"{"glutes":{"left":{"frequency":6},"right":{"support":0.2}},"thighs":{"mask":[{"side":"both","x":0,"y":0,"radius":0.8,"value":0}]},"seatHeight":0.45}"#.utf8)
        for base in [original, chest, painted] {
            let before = try base.encoded()
            let draft = try base.applyingLowerBodyDynamicsPatch(patch)
            XCTAssertEqual(draft.version, 4)
            XCTAssertEqual(draft.breastDynamics, base.breastDynamics)
            let profile = try XCTUnwrap(draft.lowerBodyDynamics)
            XCTAssertEqual(profile.glutes.right?.frequency, 6)
            XCTAssertEqual(profile.glutes.right?.support, 0.2)
            XCTAssertEqual(try profile.thighs.maskInfluence(left: true, x: 0.6, y: 0), 0.5, accuracy: 1e-12)
            XCTAssertEqual(try StudioCharacter.read(draft.encoded()), draft)
            let clear = Data(#"{"glutes":{"right":null},"thighs":{"mask":null},"seatHeight":null,"enabled":false}"#.utf8)
            let linked = try draft.applyingLowerBodyDynamicsPatch(clear)
            XCTAssertNil(linked.lowerBodyDynamics?.glutes.right)
            XCTAssertNil(linked.lowerBodyDynamics?.thighs.mask)
            XCTAssertNil(linked.lowerBodyDynamics?.seatHeight)
            XCTAssertEqual(linked.version, 4)
            XCTAssertEqual(try linked.applyingLowerBodyDynamicsPatch(Data("null".utf8)).encoded(), before)
            for bad in [#"{"typo":0}"#, #"{"thighs":{"right":{"typo":2}}}"#, #"{"glutes":{"mask":[]}}"#,
                        #"{"seatHeight":-1}"#, #"{"thighs":{"left":{"frequency":17}}}"#, #"{"glutes":null}"#] {
                XCTAssertThrowsError(try base.applyingLowerBodyDynamicsPatch(Data(bad.utf8)))
            }
            XCTAssertEqual(try base.encoded(), before)
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.encoded()) as? [String: Any])
            for wrong in [1,2,3,5] {
                json["version"] = wrong
                XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: json)))
            }
        }
    }

    func testLowerBindingPartitionsWeightsAndMirrorsIndependently() throws {
        var recipe = StudioCharacter(.kai)
        recipe.outfit = .fitted
        recipe.motion = .jump
        let made = try recipe.make()
        let body = made.bodyID, source = made.scene, rig = try XCTUnwrap(source.skeletons[made.skeletonID])
        let cut = try XCTUnwrap(source.objects[body]?.kind.meshData)
        let mesh = try XCTUnwrap(source.meshes[cut.meshID])
        let bones = try HumanBones(rig)
        let first = UInt16(rig.joints.count)
        let donors = try [bones.hips, bones.hips, bones.left.thigh, bones.right.thigh].map { id in
            UInt16(try XCTUnwrap(rig.joints.firstIndex { $0.id == id }))
        }
        recipe.lowerBodyDynamics = .init()
        func setup() throws -> BreastDynamics.Setup {
            try XCTUnwrap(recipe.dynamicsSetup(in: source, body: body))
        }
        let bound = try setup()
        XCTAssertTrue(bound.protected.isEmpty)
        let animated = try bound.animated([XCTUnwrap(made.clipID)])
        let rigged = try XCTUnwrap(animated.skeletons[rig.id])
        XCTAssertEqual(rigged.joints.suffix(4).map(\.name), ["Glute.L","Glute.R","UpperThigh.L","UpperThigh.R"])
        XCTAssertEqual(Array(rigged.joints.prefix(rig.joints.count)), rig.joints)
        let pants = try source.dressCommand([Garment(.trousers)], on: body).command
        let separate = try DocumentReducer.apply(command: pants, to: source, selection: .init()).get().snapshot
        let transfer = try XCTUnwrap(recipe.dynamicsSetup(in: separate, body: body))
        let garment = try XCTUnwrap(separate.objectOrder.first { separate.objects[$0]?.garment?.kind == .trousers })
        XCTAssertGreaterThan(transfer.influenced[garment] ?? 0, 0)
        let w = try XCTUnwrap(animated.objects[body]?.kind.meshData?.skinBinding?.vertexWeights)
        var counts = [Int](repeating: 0, count: 4)
        var overlap = 0
        defer { withExtendedLifetime(mesh) {} }
        for v in mesh.vertices {
            let old = try XCTUnwrap(cut.skinBinding?.vertexWeights[v.id])
            let weights = try XCTUnwrap(w[v.id])
            let p = SIMD3<Double>(pgVec3d: v.position)
            if p.y > recipe.height * (recipe.legs + 0.023) || p.y < recipe.height * recipe.legs * 0.6 {
                XCTAssertEqual(old, weights)
            }
            if old == weights { continue }
            XCTAssertEqual(weights.shares.map(\.share).reduce(0,+), 1, accuracy: 1e-6)
            var affected = 0
            for i in 0..<4 {
                let share = weights.total(of: first + UInt16(i))
                if share == 0 { continue }
                XCTAssertEqual(i.isMultiple(of: 2), p.x > 0)
                XCTAssertEqual(weights.total(of: donors[i]) + share, old.total(of: donors[i]), accuracy: 1e-6)
                counts[i] += 1
                affected += 1
            }
            if affected == 2 { overlap += 1 }
        }
        XCTAssertTrue(counts.allSatisfy { $0 > 0 })
        XCTAssertGreaterThan(overlap, 0)
        for side: AnatomyMask.Side in [.left, .both] {
            let mask = [AnatomyMask.Stamp(side: side, x: 0, y: 0, radius: 2, value: 0)]
            recipe.lowerBodyDynamics?.glutes.mask = mask
            recipe.lowerBodyDynamics?.thighs.mask = mask
            let pinned = try XCTUnwrap(setup().scene.objects[body]?.kind.meshData?.skinBinding?.vertexWeights)
            for v in mesh.vertices {
                let left = SIMD3<Double>(pgVec3d: v.position).x > 0
                XCTAssertEqual(pinned[v.id], left || side == .both ? cut.skinBinding?.vertexWeights[v.id] : w[v.id])
            }
        }
        recipe.lowerBodyDynamics?.enabled = false
        XCTAssertNil(try recipe.dynamicsSetup(in: source, body: body))
    }

    func testLowerCoverageDoesNotChangeTheOtherRegionsOrAuthoredSettings() throws {
        var recipe = StudioCharacter(.theo)
        recipe.outfit = .fitted
        recipe.motion = .run
        let made = try recipe.make()
        recipe.lowerBodyDynamics = .init()
        let left = try XCTUnwrap(recipe.lowerBodyDynamics?.thighs.left)
        recipe.lowerBodyDynamics?.thighs.right = left
        recipe.lowerBodyDynamics?.thighs.right?.travel.z = 0.001
        func setup(_ r: StudioCharacter) throws -> BreastDynamics.Setup {
            try XCTUnwrap(r.dynamicsSetup(in: made.scene, body: made.bodyID))
        }
        let free = try setup(recipe)
        let first = UInt16(try XCTUnwrap(made.scene.skeletons[made.skeletonID]).joints.count)
        let unmasked = try XCTUnwrap(free.scene.objects[made.bodyID]?.kind.meshData?.skinBinding)
        let upperLimit = try XCTUnwrap(free.controls.last?.settings.travel.z)
        XCTAssertEqual(upperLimit, 0.001)
        for support in [0.0, 0.5, 1.0] {
            recipe.lowerBodyDynamics?.garmentSupport = support
            let supported = try setup(recipe)
            XCTAssertTrue(supported.controls.allSatisfy { $0.settings.support == support })
            XCTAssertEqual(supported.scene.objects[made.bodyID]?.kind.meshData?.skinBinding?.vertexWeights, unmasked.vertexWeights)
        }
        recipe.outfit = .layered
        let skirt = try setup(recipe)
        XCTAssertTrue(skirt.controls.allSatisfy { $0.settings.support == 0 })
        XCTAssertEqual(recipe.lowerBodyDynamics?.garmentSupport, 1)
        let covered = try XCTUnwrap(skirt.scene.objects[made.bodyID]?.kind.meshData?.skinBinding)
        for (id, old) in unmasked.vertexWeights {
            let value = try XCTUnwrap(covered.vertexWeights[id])
            for helper in first..<(first+4) where old.total(of: helper) > 0 {
                XCTAssertEqual(value.total(of: helper), old.total(of: helper) * 0.2, accuracy: 1e-6)
            }
        }
    }

    func testLowerPreviewReuseSeatAndCombinedControls() throws {
        var recipe = StudioCharacter(.theo)
        recipe.outfit = .fitted
        recipe.motion = .jump
        recipe.breastDynamics = .init()
        recipe.lowerBodyDynamics = .init()
        var preview = StudioCharacter.Preview()
        let free = try preview.prepare(recipe, animated: true)
        let rig = try XCTUnwrap(free.scene.skeletons[free.skeletonID])
        XCTAssertEqual(rig.bodyDynamics?.count, 6)
        recipe.skin.x *= 0.9
        let color = try preview.prepare(recipe, animated: true)
        XCTAssertEqual(color.scene.skeletons[rig.id]?.bodyDynamics, rig.bodyDynamics)
        recipe.lowerBodyDynamics?.seatHeight = 1.5
        let seated = try preview.prepare(recipe, animated: true)
        let constrained = try XCTUnwrap(seated.scene.skeletons[rig.id])
        XCTAssertNotEqual(constrained.bodyDynamics, rig.bodyDynamics)
        let clip = try XCTUnwrap(seated.scene.renderSettings.activeClipID)
        let pose = AnimationEvaluator.evaluate(snapshot: seated.scene, clipID: clip, frame: 8)
        let matrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: seated.scene, pose: pose)
        let solved = SkinningEvaluator.evaluateSkeleton(constrained, pose: pose, objectWorldMatrices: matrices)
        for bone in constrained.joints.suffix(4) {
            let parent = try XCTUnwrap(solved.jointWorldMatrices[XCTUnwrap(bone.parentJointID)])
            let point = try XCTUnwrap(solved.jointWorldMatrices[bone.id]).transformPoint(.zero)
            XCTAssertLessThan(simd_distance(point, parent.transformPoint(bone.restLocalTransform.translation)), 1e-6)
        }
        recipe.lowerBodyDynamics?.glutes.enabled = false
        let partial = try recipe.make(animated: false)
        XCTAssertEqual(partial.scene.skeletons[partial.skeletonID]?.bodyDynamics?.count, 4)
    }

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
        var neutral = draft
        neutral.breastDynamics = nil
        let natural = try neutral.applyingDynamicsPreset(.naturalV1)
        XCTAssertTrue(natural.sameCut(as: neutral))
        let reread = try StudioCharacter.read(natural.encoded())
        for kind in [Garment.Kind.jacket, .boots, .gloves] {
            XCTAssertEqual(reread[fit: kind], neutral[fit: kind])
        }
        neutral.motionFit = try fit(.jacket, byte: 40, animated: true)
        let updated = try neutral.applyingDynamicsPreset(.naturalV1)
        XCTAssertNil(updated.motionFit)
        XCTAssertEqual(updated[fit: .boots], neutral[fit: .boots])
        XCTAssertEqual(updated[fit: .gloves], neutral[fit: .gloves])
        var fitted = updated
        fitted.motionFit = neutral.motionFit
        XCTAssertEqual(try fitted.applyingDynamicsPreset(.naturalV1), fitted)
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
