import Foundation
import PolyCore
@testable import PolyEvaluation
import PolyExchange
import PolyStorage
import simd
import XCTest

final class StudioPoseClothingTests: XCTestCase {
    func testRangeCoverageUsesProjectedJointKeysAndOnlyPlayableFrames() throws {
        typealias Mode = StudioClothingRange.Coverage
        var figure = StudioCharacter(.theo)
        figure.motion = .wave
        let original = try figure.encoded()
        XCTAssertEqual(Mode.keys.frames(in: figure, anchor: 5, last: 72), [5])
        for region: StudioCharacter.PoseRegion in [.leftLeg, .leftFoot, .rightWrist] {
            for frame in [12, 36, 48] {
                try figure.editPose(.add(.init()), region: region, frame: frame, last: 72)
            }
        }
        try figure.editPose(.add(.init()), region: .head, frame: 18, last: 72)
        XCTAssertEqual(Mode.keys.frames(in: figure, anchor: 36, last: 72), [12, 18, 36, 48])
        XCTAssertEqual(Mode.keys.frames(in: figure, anchor: 8, last: 36), [6, 8, 9, 18, 24])
        XCTAssertEqual(Mode.sampled.frames(in: figure, anchor: 36, last: 72), [0, 9, 12, 18, 27, 36, 45, 48, 54, 63, 72])
        XCTAssertEqual(Mode.all.frames(in: figure, anchor: 36, last: 73), Array(0...73))
        XCTAssertTrue(Mode.all.frames(in: figure, anchor: 74, last: 73).isEmpty)
        figure.motion = .idle
        XCTAssertEqual(Mode.keys.frames(in: figure, anchor: 5, last: 72), [5])
        XCTAssertEqual(Mode.sampled.frames(in: figure, anchor: 2, last: 3), [0, 1, 2, 3])
        XCTAssertEqual(try StudioCharacter.read(original).keyedPoses, [])
    }

    func testInteriorCrossingWithoutInsideVerticesAndTouchExclusions() throws {
        let a = StudioTriangle([0,0,0], [2,0,0], [0,2,0])
        let b = StudioTriangle([-1,0.5,-1], [3,0.5,-1], [1,0.5,1])
        let hit = try XCTUnwrap(a.crosses(b))
        XCTAssertEqual(hit.length, 1.5, accuracy: 1e-10)
        XCTAssertLessThan(simd_distance(hit.point, [0.75,0.5,0]), 1e-10)
        XCTAssertEqual(try XCTUnwrap(b.crosses(a)).length, hit.length, accuracy: 1e-10)
        XCTAssertNil(a.crosses(a))
        XCTAssertNil(a.crosses(.init([0,0,0.001], [2,0,0.001], [0,2,0.001])))
        XCTAssertNil(a.crosses(.init([0,0,0], [1,0,0], [0,0,1])))
        XCTAssertNil(a.crosses(.init([0.3,0.3,0], [1,0,1], [0,1,1])))
        XCTAssertNil(a.crosses(.init([0,0,0], [0,0,0], [0,0,1])))
        XCTAssertNil(a.crosses(.init([3,0,-1], [3,0,1], [0,3,0])))
    }

    func testKeyedArmAndLegRemeasureTheSavedCut() throws {
        var draft = StudioCharacter(.mira), preview = StudioCharacter.Preview()
        draft.wearsHair = false
        draft.motion = .wave
        draft.fittings.outerwear = .shirt
        draft.fittings.ease = 0.23
        let source = try preview.prepare(draft, animated: true)
        let last = try XCTUnwrap(source.scene.clips[try XCTUnwrap(source.clipID)]).endFrame
        let f = last / 2
        var arm = StudioCharacter.PoseCue(), leg = StudioCharacter.PoseCue()
        arm[.lift] = 24; arm[.swing] = 12; arm[.elbow] = -35
        leg[.raise] = 18; leg[.stride] = 18; leg[.outward] = 6
        try draft.editPose(.add(arm), region: .leftArm, frame: f, last: last)
        try draft.editPose(.add(leg), region: .leftLeg, frame: f, last: last)
        let saved = try draft.encoded()
        let check = try preview.clothing(draft, frame: f, adjusting: .shirt)
        XCTAssertEqual(try draft.encoded(), saved)
        let a = try XCTUnwrap(check.pieces.first), b = try XCTUnwrap(check.trial)
        XCTAssertEqual(a.crossed, a.regions.values.reduce(0) { $0 + $1.count })
        XCTAssertGreaterThan(a.crossed, b.crossed)
        XCTAssertLessThanOrEqual(b.lengthMM, a.lengthMM)
        XCTAssertLessThanOrEqual(b.trim.crossed, a.trim.crossed)
        for region in StudioCharacter.Clearance.Region.allCases {
            XCTAssertLessThanOrEqual(b.regions[region]?.count ?? 0, a.regions[region]?.count ?? 0)
        }
        XCTAssertLessThanOrEqual(check.maximumMM, 6.02)
        XCTAssertGreaterThan(check.moved, 0)
        let range = try StudioClothingRange(model: preview, recipe: draft, kind: .shirt, trial: check.replacement)
        let anchor = try range.measure(f)
        XCTAssertEqual(anchor.source.fabric, a.fabric)
        XCTAssertEqual(anchor.source.trim, a.trim)
        XCTAssertEqual(anchor.adjusted?.fabric, b.fabric)
        XCTAssertEqual(anchor.adjusted?.trim, b.trim)
        XCTAssertLessThan(anchor.change(.crossed), 0)
        XCTAssertThrowsError(try range.measure(last + 1))
        XCTAssertThrowsError(try range.measure(-1))
        var table = StudioClothingRange.Table(anchor, last: last)
        // Reverse the measured pair to create equal regressions. Ties must
        // be stable even when the scan started in the middle of a clip.
        for frame in [last, 0, last, f] {
            table.record(.init(number: frame, source: b, adjusted: a))
        }
        XCTAssertEqual(table.rows.map(\.number), [0, f, last])
        XCTAssertEqual(table.worse(.crossed).map(\.number), [0, last])
        XCTAssertEqual(table.worse(.length).map(\.number), [0, last])
        XCTAssertEqual(table.peak(.crossed, adjusted: true)?.number, 0)
        XCTAssertEqual(table.peak(.crossed, adjusted: false)?.number, f)
        XCTAssertEqual(table.pending([0, 1, 2, f, last]), [1, 2])
        let sourceRange = try StudioClothingRange(model: preview, recipe: draft, kind: .shirt, trial: nil)
        let raw = try sourceRange.measure(f - 1)
        XCTAssertNil(raw.adjusted)
        XCTAssertEqual(raw.change(.crossed), 0)
        XCTAssertEqual(raw.source.fabric, try range.measure(f - 1).source.fabric)
        XCTAssertEqual(try draft.encoded(), saved)
        draft.motionFit = try XCTUnwrap(check.replacement)
        let copy = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(draft, copy)
        let after = try XCTUnwrap(preview.clothing(copy, frame: f).pieces.first)
        XCTAssertEqual(after.fabric, b.fabric)
        XCTAssertEqual(after.trim, b.trim)
        let changed = try preview.prepare(copy, animated: true)
        XCTAssertEqual(source.skeletonID, changed.skeletonID)
        let id = try XCTUnwrap(source.scene.garments(on: source.bodyID).first)
        let data = try XCTUnwrap(source.scene.objects[id]?.kind.meshData)
        XCTAssertEqual(data.skinBinding, changed.scene.objects[id]?.kind.meshData?.skinBinding)
        XCTAssertEqual(source.scene.meshes[data.meshID]?.faceCount, changed.scene.meshes[data.meshID]?.faceCount)
        draft.clearGarmentFits()
        XCTAssertEqual(try draft.encoded(), saved)
        XCTAssertEqual(try preview.clothing(draft, frame: f).pieces.first?.fabric, a.fabric)
        XCTAssertThrowsError(try preview.clothing(draft, frame: last + 1))
        XCTAssertThrowsError(try preview.clothing(draft, frame: f, adjusting: .shirt, budgetMM: .nan))
    }

    func testSeparateGloveBootAndJacketMeasurements() throws {
        var draft = StudioCharacter(.theo), preview = StudioCharacter.Preview()
        draft.motion = .wave
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.fittings.leftHand = .fist
        let before = try preview.clothing(draft, frame: 36)
        XCTAssertEqual(Set(before.pieces.map(\.kind)), [.jacket, .boots, .gloves])
        for piece in before.pieces {
            XCTAssertTrue(piece.fabric.minimumMM.isFinite)
            XCTAssertLessThanOrEqual(piece.crossed, piece.fabric.pairs + piece.trim.pairs)
        }
        let review = try preview.clothing(draft, frame: 36, adjusting: .jacket, region: .left)
        XCTAssertEqual(review.pieces.count, 3)
        if let fit = review.replacement {
            draft[fit: .jacket] = fit
            let updated = try preview.clothing(draft, frame: 36)
            for other in before.pieces where other.kind != .jacket {
                let piece = try XCTUnwrap(updated.pieces.first { $0.kind == other.kind })
                XCTAssertEqual(piece.fabric, other.fabric)
                XCTAssertEqual(piece.trim, other.trim)
            }
            draft[fit: .boots] = fit
            XCTAssertThrowsError(try preview.prepare(draft, animated: true))
            draft.fittings.boots = false
            XCTAssertThrowsError(try draft.validate())
        }
    }
}

final class StudioArmClearanceTests: XCTestCase {
    func testClipOffsetKeepsAnimationOnBothSidesAndUsesExistingKeys() throws {
        for left in [true, false] {
            var d = StudioCharacter(left ? .mira : .theo)
            let arm: StudioCharacter.PoseRegion = left ? .leftArm : .rightArm
            let wrist: StudioCharacter.PoseRegion = left ? .leftWrist : .rightWrist
            var a = StudioCharacter.PoseCue(), b = StudioCharacter.PoseCue()
            a[.lift] = -3; a[.swing] = 13; a[.elbow] = 26
            b[.bend] = -17; b[.roll] = 16
            d.motion = .idle
            try d.editPose(.add(a), region: arm, frame: 15, last: 60)
            var offset = StudioCharacter.ArmAdjustment()
            offset.left = left
            offset.lift = 5
            offset.bend = 2.5
            let loop = try d.adjustingArm(offset, last: 60)
            XCTAssertEqual(loop.poseKeys(arm, last: 60).map(\.frame), [0, 15])
            XCTAssertEqual(loop.poseOffset(arm, frame: 61, last: 60), loop.poseOffset(arm, frame: 0, last: 60))
            d.motion = .wave
            try d.editPose(.add(a), region: arm, frame: 24, last: 72)
            for side in [true, false] {
                try d.editPose(.add(b), region: side ? .leftWrist : .rightWrist, frame: 36, last: 72)
                try d.editHand(.add(.init(.fist)), left: side, frame: 25, last: 72)
            }
            XCTAssertEqual(try d.adjustingArm(.init(), last: 72), d)
            let edited = try d.adjustingArm(offset, last: 36)
            XCTAssertEqual(try StudioCharacter.read(edited.encoded()), edited)
            XCTAssertEqual(edited.poseKeys(arm, last: 72).map(\.frame), [0,24,72])
            for last in [36,72] {
                for f in 0...last {
                    for region in [arm, wrist] {
                        for axis in region.axes {
                            let delta = axis == .lift ? offset.lift : axis == .bend ? offset.bend : 0
                            XCTAssertEqual(edited.poseOffset(region, frame: f, last: last)[axis],
                                           d.poseOffset(region, frame: f, last: last)[axis] + delta, accuracy: 1e-9)
                        }
                    }
                }
            }
            var reverted = edited
            try reverted.editPose(.clear, region: arm, frame: 0, last: 72)
            try reverted.editPose(.add(a), region: arm, frame: 24, last: 72)
            try reverted.editPose(.clear, region: wrist, frame: 0, last: 72)
            try reverted.editPose(.add(b), region: wrist, frame: 36, last: 72)
            XCTAssertEqual(reverted, d)
        }
    }

    func testFittedWaveReviewMeasuresTheActualClipMorphAndNeighboringFrames() throws {
        guard let root = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_ARM_INPUT"] else {
            throw XCTSkip("Set MACPOLY_STUDIO_ARM_INPUT to the fitted Wave replay folder.")
        }
        for name in ["Mira", "Theo"] {
            let file = URL(fileURLWithPath: root).appendingPathComponent(name + ".mpcharacter")
            let original = try Data(contentsOf: file)
            let fitted = try StudioCharacter.read(original)
            let fit = try XCTUnwrap(fitted.motionFit)
            XCTAssertEqual(fit.clip, .wave)
            var cache = StudioCharacter.Preview()
            let source = try cache.prepare(fitted, animated: true)
            let clip = try XCTUnwrap(source.scene.clips[try XCTUnwrap(source.clipID)])
            let last = clip.endFrame
            var unfitted = fitted
            unfitted.motionFit = nil
            let cloth = try unfitted.reviewWear(model: cache, limitMM: fit.limitMM, allFrames: true)
            XCTAssertEqual(cloth.fit, fit)
            var arm = StudioCharacter.ArmAdjustment()
            arm.lift = 8
            let poses = try fitted.reviewArm(model: cache, adjustment: arm, last: last)
            XCTAssertEqual(poses.rows.map(\.number), Array(0...last))
            XCTAssertTrue(poses.warnings.isEmpty)
            XCTAssertEqual(poses.rows.count, cloth.rows.count)
            for (a, b) in zip(cloth.rows, poses.rows) {
                let note = "\(name) frame \(a.number)"
                XCTAssertEqual(a.after.fabric, b.before.fabric, note)
                XCTAssertEqual(a.after.trim, b.before.trim, note)
                XCTAssertEqual(a.after.exposed, b.before.exposed, note)
                XCTAssertEqual(a.after.near, b.before.near, note)
                XCTAssertEqual(a.after.lengthMM, b.before.lengthMM, accuracy: 1e-6, note)
                XCTAssertGreaterThan(b.before.arm, 0, note)
                XCTAssertEqual(b.after.arm, 0, note)
                let before = try XCTUnwrap(b.before.focus)
                let after = try XCTUnwrap(b.after.focus)
                XCTAssertGreaterThan(after.x - before.x, 0.065, note)
            }
            let adjusted = try fitted.adjustingArm(arm, last: last)
            XCTAssertEqual(adjusted.motionFit, fit)
            var cleared = try StudioCharacter.read(adjusted.encoded())
            try cleared.editPose(.clear, region: .leftArm, frame: 0, last: last)
            XCTAssertEqual(cleared, fitted)

            // A bend on the already keyed waving wrist must carry its roll,
            // pose neighbors and digit animation through the whole clip.
            var wrist = StudioCharacter.ArmAdjustment()
            wrist.left = false
            wrist.bend = 5
            let flex = try fitted.adjustingArm(wrist, last: last)
            let next = try cache.prepare(flex, animated: true)
            let skeleton = try XCTUnwrap(source.scene.skeletons[source.skeletonID])
            let hand = try HumanBones(skeleton).right.hand
            for f in 0...last {
                let a = AnimationEvaluator.evaluate(snapshot: source.scene, clipID: source.clipID, frame: f)
                let b = AnimationEvaluator.evaluate(snapshot: next.scene, clipID: next.clipID, frame: f)
                XCTAssertEqual(a.jointRotations.filter { $0.key != hand }, b.jointRotations.filter { $0.key != hand })
                let angle = try XCTUnwrap(a.jointRotations[hand]).angularDistanceRadians(to: XCTUnwrap(b.jointRotations[hand]))
                XCTAssertEqual(angle * 180 / .pi, 5, accuracy: 1e-5, "\(name) F\(f)")
            }
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    }

    func testRejectsClippingOrOverwritingAuthoredKeys() throws {
        var d = StudioCharacter(.theo)
        d.motion = .wave
        var offset = StudioCharacter.ArmAdjustment()
        offset.lift = 4; offset.bend = 5
        var b = StudioCharacter.PoseCue()
        b[.bend] = 52
        try d.editPose(.add(b), region: .leftWrist, frame: 24, last: 72)
        XCTAssertThrowsError(try d.adjustingArm(offset, last: 72))
        offset.bend = 0
        for f in 1...7 { try d.editPose(.add(.init()), region: .leftArm, frame: f, last: 72) }
        XCTAssertThrowsError(try d.adjustingArm(offset, last: 72))
        try d.editPose(.delete, region: .leftArm, frame: 7, last: 72)
        XCTAssertThrowsError(try d.adjustingArm(offset, last: 6))
        XCTAssertThrowsError(try d.adjustingArm(offset, last: 0))
        offset.lift = .nan
        XCTAssertThrowsError(try d.adjustingArm(offset, last: 72))
    }
}

final class StudioWearTests: XCTestCase {
    func testCoverageAndMotionInvalidation() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var d = StudioCharacter(preset)
            d.motion = .wave
            d[shape: .hipDepth] = 0.625
            let bytes = try d.encoded()
            let old = try StudioCharacter.read(bytes)
            XCTAssertEqual(try old.encoded(), bytes)
            XCTAssertEqual(old, d)
            XCTAssertTrue(old.sameFitMotion(as: d))
            d.smile = 0.45
            XCTAssertTrue(old.sameFitMotion(as: d))
            d.speed = 1.3
            XCTAssertFalse(old.sameFitMotion(as: d))
            d = old
            try d.editPose(.add(.init()), region: .leftLeg, frame: 36, last: 72)
            XCTAssertFalse(old.sameFitMotion(as: d))
            d = old
            d.motion = .idle
            XCTAssertFalse(old.sameFitMotion(as: d))
            XCTAssertThrowsError(try d.reviewWear(model: .init(), limitMM: 18, allFrames: false))
        }
    }

    func testDressedWaveKeepsTheRestCutAndAddsOnlyOneClipMorph() throws {
        guard let root = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_WEAR_INPUT"] else {
            throw XCTSkip("Set MACPOLY_STUDIO_WEAR_INPUT to the native profile replay folder.")
        }
        for tag in ["Mira", "Theo"] {
            let file = URL(fileURLWithPath: root).appendingPathComponent(tag + ".mpcharacter")
            let original = try Data(contentsOf: file)
            let d = try StudioCharacter.read(original)
            var cache = StudioCharacter.Preview()
            let rest = try cache.prepare(d, animated: false)
            let review = try d.reviewWear(model: cache, limitMM: 14, allFrames: false)
            XCTAssertEqual(review.rows.map(\.number), review.training)
            XCTAssertLessThan(review.rows.count, review.last + 1)
            XCTAssertTrue(review.training.contains(36))
            let fit = try XCTUnwrap(review.fit)
            XCTAssertEqual(fit.clip, .wave)
            XCTAssertLessThanOrEqual(review.maximumMM, fit.limitMM)
            XCTAssertGreaterThan(review.moved, 0)
            XCTAssertLessThan(review.rows.reduce(0) { $0 + $1.after.crossed - $1.before.crossed }, 0)
            for row in review.rows {
                XCTAssertLessThanOrEqual(row.before.exposed, row.before.crossed)
                XCTAssertLessThanOrEqual(row.after.exposed, row.after.crossed)
            }
            var fixed = d
            fixed.motionFit = fit
            XCTAssertEqual(try StudioCharacter.read(fixed.encoded()), fixed)
            let neutral = try cache.prepare(fixed, animated: false)
            let shirt = try XCTUnwrap(rest.scene.garments(on: rest.bodyID).first(where: {
                let k = rest.scene.objects[$0]?.garment?.kind
                return k == .shirt || k == .jacket
            }))
            for id in [rest.bodyID, shirt] {
                let data = try XCTUnwrap(rest.scene.objects[id]?.kind.meshData)
                let actual = try XCTUnwrap(neutral.scene.objects[id]?.kind.meshData)
                XCTAssertEqual(actual.modifiers, data.modifiers)
                XCTAssertEqual(actual.skinBinding, data.skinBinding)
                XCTAssertEqual(neutral.scene.meshes[actual.meshID]?.contentHashHex, rest.scene.meshes[data.meshID]?.contentHashHex)
            }
            let active = try cache.prepare(fixed, animated: true)
            let key = try XCTUnwrap(active.scene.objects[shirt]?.kind.meshData?.shapeKeys.first { $0.name == "Studio fit Wave" })
            XCTAssertEqual(key.weight, 0)
            XCTAssertEqual(key.vertexDeltas.count, review.moved)
            XCTAssertEqual(review.trimMM, 0)
            let data = try XCTUnwrap(active.scene.objects[shirt]?.kind.meshData)
            let base = try XCTUnwrap(active.scene.meshes[data.meshID])
            let corners = base.corners
            for face in base.faces where face.materialSlot > 0 {
                for j in 0..<Int(face.cornerCount) {
                    XCTAssertNil(key.vertexDeltas[corners[Int(face.cornerStart) + j].vertexID])
                }
            }
            XCTAssertTrue(review.rows.allSatisfy { $0.before.trim == $0.after.trim })
            XCTAssertTrue(key.vertexDeltas.values.allSatisfy { $0.y == 0 })
            for frame in [0, 15, 36, review.last] {
                let pose = AnimationEvaluator.evaluate(snapshot: active.scene, clipID: active.clipID, frame: frame)
                XCTAssertEqual(pose.shapeKeyWeights[key.id], 1)
            }
            var stale = fixed
            stale[shape: .waistDepth] = 0.4
            XCTAssertThrowsError(try StudioCharacter.read(stale.encoded()))
            fixed.motion = .idle
            XCTAssertThrowsError(try fixed.encoded())
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    }
}

final class StudioBodyProfileTests: XCTestCase {
    typealias V = SIMD3<Double>
    typealias Part = StudioCharacter.BodyFeature
    typealias Source = StudioCharacter.Preview.FrameSource

    func testOldRecipeResetAndBounds() throws {
        for preset in StudioCharacter.Preset.allCases {
            var d = StudioCharacter(preset)
            d[contour: false].jaw = -0.4
            d[contour: true].cheek = 0.8
            let bytes = try d.encoded()
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("profileDepths"))
            let legacy = try StudioCharacter.read(bytes)
            d[shape: .hipDepth] = 0.5
            d[shape: .chestDepth] = -0.75
            d[shape: .waistDepth] = 0.125
            XCTAssertFalse(d.sameCut(as: legacy))
            XCTAssertEqual(try StudioCharacter.read(d.encoded()), d)
            d[shape: .hipDepth] = 0
            XCTAssertEqual(d[shape: .waistDepth], 0.125)
            XCTAssertEqual(d[shape: .chestDepth], -0.75)
            for part in Part.profile { d[shape: part] = 0 }
            XCTAssertEqual(try d.encoded(), bytes)
            XCTAssertTrue(d.sameCut(as: legacy))
            d.bodyProfile = [1.1, 0, 0]
            XCTAssertThrowsError(try StudioCharacter.read(JSONEncoder().encode(d)))
        }
    }

    private func mesh(_ source: Source, _ id: ObjectID) throws -> MeshHandle {
        let data = try XCTUnwrap(source.scene.objects[id]?.kind.meshData)
        return try XCTUnwrap(source.scene.meshes[data.meshID])
    }

    private func points(_ m: MeshHandle) -> [V] {
        defer { withExtendedLifetime(m) {} }
        return m.vertices.map { V(pgVec3d: $0.position) }
    }

    func testInnerHemDoesNotChangeCoverageOrOuterRows() throws {
        for preset in [StudioCharacter.Preset.theo, .mira] {
            var original = StudioCharacter(preset)
            original.wearsHair = false
            original.motion = .wave
            original.fittings.outerwear = preset == .mira ? .shirt : .jacket
            original[shape: .hips] = preset == .mira ? -0.66 : -0.75
            original[shape: .waist] = 0.5
            original[shape: .hipDepth] = 0.625
            original[contour: true].cheek = 0.35
            original.controls.left[.ring, axis: 0] = 20
            original.controls.right[.thumb, axis: 0] = 42
            let legacy = try original.encoded()
            XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("hemAllowance"))
            var recipe = try StudioCharacter.read(legacy)
            var model = StudioCharacter.Preview()
            let base = try model.prepare(original, animated: true)
            let id = try XCTUnwrap(base.scene.garments(on: base.bodyID).first)
            let rest = try mesh(base, id)
            defer { withExtendedLifetime(rest) {} }
            let p = points(rest), body = try points(mesh(base, base.bodyID))
            // The garment generator emits four quads per edge around each
            // rolled opening. Only the inner two rows may be touched.
            var outer = Set<UInt64>(), trim = Set<UInt64>()
            let corners = rest.corners
            for face in rest.faces {
                for corner in 0..<Int(face.cornerCount) {
                    let vertex = corners[Int(face.cornerStart) + corner].vertexID
                    if face.materialSlot == 1 { trim.insert(vertex) } else { outer.insert(vertex) }
                }
            }
            recipe.hemRoomMM = preset == .mira ? 2 : 6
            XCTAssertFalse(recipe.sameCut(as: original))
            let edited = try StudioCharacter.read(recipe.encoded())
            XCTAssertEqual(edited, recipe)
            let changed = try model.prepare(edited, animated: true)
            XCTAssertEqual(base.bodyID, changed.bodyID)
            XCTAssertTrue(try points(mesh(changed, changed.bodyID)) == body)
            XCTAssertEqual(changed.scene.objects[base.bodyID]?.kind.meshData?.modifiers,
                           base.scene.objects[base.bodyID]?.kind.meshData?.modifiers)
            XCTAssertEqual(changed.scene.objects[id]?.kind.meshData?.skinBinding,
                           base.scene.objects[id]?.kind.meshData?.skinBinding)
            let q = try points(mesh(changed, id))
            let minimum = try XCTUnwrap(p.map(\.y).min())
            var count = 0
            for (i, v) in rest.vertices.enumerated() where p[i] != q[i] {
                XCTAssertTrue(trim.contains(v.id) && !outer.contains(v.id))
                XCTAssertLessThan(p[i].y - minimum, original.height * 0.09)
                XCTAssertEqual(p[i].y, q[i].y)
                XCTAssertLessThanOrEqual(simd_distance(p[i],q[i]) * 1000, Double(recipe.hemRoomMM) + 1e-7)
                count += 1
            }
            XCTAssertGreaterThan(count, 0)
            XCTAssertLessThan(count, trim.count / 2)
            let row = try edited.compareHem(in: changed, model: model, frame: 36, original: 0, adjusted: recipe.hemRoomMM)
            XCTAssertEqual(row.number, 36)
            let fromBase = try original.compareHem(in: base, model: model, frame: 36, original: 0, adjusted: recipe.hemRoomMM)
            XCTAssertEqual(fromBase.before.trim, row.before.trim)
            XCTAssertEqual(fromBase.after.trim, row.after.trim)
            XCTAssertThrowsError(try original.compareHem(in: base, model: model, frame: -1, original: 0, adjusted: 2))
            recipe.hemRoomMM = 0
            XCTAssertEqual(try recipe.encoded(), legacy)
            let reset = try model.prepare(recipe, animated: true)
            XCTAssertTrue(try points(mesh(reset, id)) == p)
            recipe.hemRoomMM = StudioCharacter.hemRange.upperBound + 1
            XCTAssertThrowsError(try StudioCharacter.read(JSONEncoder().encode(recipe)))
        }
    }

    func testFigureEndpointsAndDressedDraftAreIndependentOfPreviousDragSamples() throws {
        for preset in [StudioCharacter.Preset.mira, .theo] {
            var d = StudioCharacter(preset)
            d.fittings.outerwear = preset == .mira ? .shirt : .jacket
            d[shape: .chest] = 0.42
            d[shape: .waistDepth] = -0.33
            d[contour: true].jaw = 0.32
            var cache = StudioCharacter.Preview()
            let base = try cache.prepare(d, animated: false)
            let cloth = try XCTUnwrap(base.scene.garments(on: base.bodyID).first)
            let body = try mesh(base, base.bodyID)
            defer { withExtendedLifetime(body) {} }
            let vertices = Dictionary(uniqueKeysWithValues: body.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
            let measurements = d.bodyMeasurements(in: base.scene, bodyID: base.bodyID)
            XCTAssertEqual(measurements.metres, d.bodyDimensions(in: base.scene, bodyID: base.bodyID))
            let packet = SceneEvaluator().evaluate(snapshot: base.scene, frame: 0, quality: .full)
            let posed = measurements.posedEndpoints(in: base.scene, bodyID: base.bodyID, packet: packet)
            for part in Part.figure {
                let ends = try XCTUnwrap(measurements.endpoints[part])
                let left = try XCTUnwrap(vertices[ends.x]), right = try XCTUnwrap(vertices[ends.y])
                XCTAssertLessThan(left.x, 0)
                XCTAssertGreaterThan(right.x, 0)
                XCTAssertEqual(right.x - left.x, try XCTUnwrap(measurements.metres[part]), accuracy: 1e-10)
                XCTAssertNotNil(posed[ends.x])
                XCTAssertNotNil(posed[ends.y])
            }
            var wide = d
            wide[shape: .waist] = 0.8
            let before = try points(mesh(base, cloth))
            let first = try base.previewWidths(from: d, to: wide)
            let fabric = try points(mesh(first, cloth))
            XCTAssertNotEqual(before, fabric)
            XCTAssertNotEqual(points(body), try points(mesh(first, base.bodyID)))
            let returned = try base.previewWidths(from: d, to: d)
            XCTAssertEqual(before, try points(mesh(returned, cloth)))
            XCTAssertEqual(before, try points(mesh(base, cloth)))
            let repeated = try base.previewWidths(from: d, to: wide)
            XCTAssertEqual(fabric, try points(mesh(repeated, cloth)))
            let final = try cache.prepare(StudioCharacter.read(wide.encoded()), animated: false)
            let result = wide.bodyDimensions(in: final.scene, bodyID: final.bodyID)
            XCTAssertGreaterThan(try XCTUnwrap(result[.waist]), try XCTUnwrap(measurements.metres[.waist]))
            XCTAssertFalse(final.scene.garments(on: final.bodyID).isEmpty)
        }
    }

    func testIsolatedRestDepthAndFittedSurfacesOnBothStyles() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var d = StudioCharacter(preset)
            d.wearsHair = false
            d.fittings.outerwear = preset == .mira ? .shirt : .jacket
            d[shape: .chest] = 0.4
            d[shape: .waist] = -0.3
            d[shape: .hips] = 0.2
            d[contour: true].jaw = 0.7
            d[contour: false].cheek = -0.6
            d.motion = .wave
            var cache = StudioCharacter.Preview()
            let source = try cache.prepare(d, animated: false)
            let original = d.bodyDimensions(in: source.scene, bodyID: source.bodyID)
            let cloth = try XCTUnwrap(source.scene.garments(on: source.bodyID).first)
            let skin = try mesh(source, source.bodyID)
            let body = points(skin), fabric = try points(mesh(source, cloth))
            let span = d.height * (1 - d.head - d.legs - 0.022)
            let bands: [Part: ClosedRange<Double>] = [.chestDepth: 0.58...0.68, .waistDepth: 0.26...0.36, .hipDepth: -0.04...0.06]
            for part in Part.profile {
                for amount in [-1.0, 1.0] {
                    var edited = d
                    edited[shape: part] = amount
                    let result = try cache.prepare(edited, animated: false)
                    XCTAssertEqual(result.bodyID, source.bodyID)
                    let dimensions = edited.bodyDimensions(in: result.scene, bodyID: result.bodyID)
                    for other in Part.allCases where other != part {
                        XCTAssertEqual(try XCTUnwrap(dimensions[other]), try XCTUnwrap(original[other]), accuracy: 1e-9)
                    }
                    let before = try XCTUnwrap(original[part]), after = try XCTUnwrap(dimensions[part])
                    XCTAssertGreaterThan((after - before) * amount, 0.008)
                    let bodyNow = try points(mesh(result, result.bodyID))
                    let clothNow = try points(mesh(result, cloth))
                    var moved = [Int]()
                    for (first, last) in [(body, bodyNow), (fabric, clothNow)] {
                        XCTAssertEqual(first.count, last.count)
                        var offAxis = 0, samples = 0, worst = 0.0, outside = 0
                        for (a,b) in zip(first, last) {
                            if a.x != b.x || a.y != b.y { offAxis += 1 }
                            let y = (a.y - d.height * d.legs) / span
                            if (y > 0.93 || y < -0.29) && a != b { outside += 1 }
                            if bands[part]!.contains(y), abs(a.x) < d.height * 0.052, abs(a.z) > 0.025 {
                                worst = max(worst, abs(b.z - a.z * (1 + 0.18 * amount)))
                                samples += 1
                            }
                        }
                        XCTAssertEqual(offAxis, 0)
                        XCTAssertEqual(outside, 0)
                        XCTAssertLessThan(worst, 1e-10)
                        moved.append(zip(first, last).filter { $0.0 != $0.1 }.count)
                        if samples == 0 && part != .hipDepth { XCTFail("Missing central \(part) samples") }
                    }
                    print("DEPTH \(preset) \(part) \(amount) \(before*100) → \(after*100) cm moved skin/cloth \(moved)")
                    XCTAssertTrue(moved.allSatisfy { $0 > 0 })
                    XCTAssertEqual(result.scene.objects[source.bodyID]?.kind.meshData?.modifiers,
                                   source.scene.objects[source.bodyID]?.kind.meshData?.modifiers)
                }
            }
            let reset = try cache.prepare(d, animated: false)
            XCTAssertTrue(try points(mesh(reset, reset.bodyID)) == body)
            XCTAssertTrue(try points(mesh(reset, cloth)) == fabric)
        }
    }

    func testProfileWithZeroJawAndBrowKeysKeepsPackageDigest() throws {
        var recipe = StudioCharacter(.mira)
        recipe.wearsHair = false
        recipe.motion = .wave
        recipe[shape: .chestDepth] = 0.75
        recipe[contour: false].jaw = -0.3
        var pose = recipe.baseFacePose
        pose.jaw = 0
        pose.browL = 0
        pose.browR = 0
        try recipe.editFace(.add(pose), frame: 9, last: 72)
        pose.jaw = 0.65
        pose.lidL = 1
        pose.browL = 0.2
        pose.browR = -0.2
        try recipe.editFace(.add(pose), frame: 15, last: 72)
        try recipe.editFace(.add(recipe.baseFacePose), frame: 21, last: 72)
        try recipe.editEye(.add(.init(gaze: [0,-0.2], squint: 0.4)), left: false, frame: 15, last: 72)
        let scene = try recipe.make().scene
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let restored = try PackageReader().read(at: url).snapshot
        let animation = try XCTUnwrap(scene.propertyAnimation)
        XCTAssertEqual(try animation.encoded(), try XCTUnwrap(restored.propertyAnimation).encoded())
        XCTAssertEqual(scene.semanticHash(), restored.semanticHash())
    }

    func testProfileSurvivesPlacementAndAnimatedClothingInspection() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var d = StudioCharacter(preset)
            d.wearsHair = false
            d.motion = .wave
            d.fittings.outerwear = preset == .mira ? .shirt : .jacket
            d.outfit = preset == .mira ? .pleated : .layered
            d[shape: .chestDepth] = 0.75
            d[shape: .waistDepth] = -0.5625
            d[shape: .hipDepth] = 0.625
            let saved = try d.encoded()
            var cache = StudioCharacter.Preview()
            let first = try cache.prepare(d, animated: true)
            let placed = try StudioCharacter.read(saved).make(at: [1.3,0.2,-2])
            let expected = d.bodyDimensions(in: first.scene, bodyID: first.bodyID)
            let actual = d.bodyDimensions(in: placed.scene, bodyID: placed.bodyID)
            for part in Part.profile {
                XCTAssertEqual(try XCTUnwrap(expected[part]), try XCTUnwrap(actual[part]), accuracy: 1e-8)
            }
            var neutral = d
            for part in Part.profile { neutral[shape: part] = 0 }
            let base = try cache.prepare(neutral, animated: true)
            let ids = base.scene.objectOrder.filter { id in
                guard let obj = base.scene.objects[id] else { return false }
                return obj.parentID == base.bodyID && obj.kind.meshData?.skinBinding != nil
            }
            let moved = try ids.filter { id in
                try points(mesh(base, id)) != points(mesh(first, id))
            }
            XCTAssertGreaterThanOrEqual(moved.count, 2, "Both outerwear and skirt follow the torso")
            for frame in [0, 15, 36] {
                let review = try cache.clothing(d, frame: frame)
                let item = try XCTUnwrap(review.pieces.first)
                XCTAssertTrue(item.fabric.minimumMM.isFinite)
                XCTAssertEqual(item.crossed, item.regions.values.reduce(0) { $0 + $1.count })
                print("PROFILE \(preset) Wave \(frame) \(item.name) fabric \(item.fabric.crossed) trim \(item.trim.crossed)")
            }
            XCTAssertEqual(try d.encoded(), saved)
        }
    }
}

final class StudioBodyShapingTests: XCTestCase {
    func testShapeSharesLegacyFieldsAndClampsWithoutPersistingEditorState() throws {
        var draft = StudioCharacter()
        let before = try draft.encoded()
        draft = try StudioCharacter.read(before)
        for part in StudioCharacter.BodyFeature.allCases {
            XCTAssertEqual(draft[shape: part], part.neutral)
            draft[shape: part] = 40
            XCTAssertEqual(draft[shape: part], part.range.upperBound)
            draft[shape: part] = .nan
            XCTAssertEqual(draft[shape: part], part.range.upperBound)
            draft[shape: part] = -40
            XCTAssertEqual(draft[shape: part], part.range.lowerBound)
            XCTAssertEqual(try StudioCharacter.read(draft.encoded()), draft)
            draft[shape: part] = part.neutral
        }
        XCTAssertEqual(try draft.encoded(), before)
        draft[shape: .knee] = 0.513
        draft[shape: .chest] = 0.525
        XCTAssertEqual(draft.controls.knee, 0.513)
        XCTAssertEqual(draft.fittings.chest, 0.525)
        XCTAssertFalse(draft.sameCut(as: try StudioCharacter.read(before)))
    }

    func testMeasuredBodySpansAndBothLimbsOnDressedFigures() throws {
        for preset in [StudioCharacter.Preset.mira, .theo] {
            var d = StudioCharacter(preset)
            d.wearsHair = false
            d.fittings.outerwear = preset == .mira ? .shirt : .jacket
            d.motion = .wave
            d.fittings.leftHand = .point
            d.fittings.rightHand = .fist
            d.controls.left[.index, axis: 0] = 24
            d.controls.right[.thumb, axis: 0] = 40
            var expression = d.baseFacePose
            expression.lidL = 1
            try d.editFace(.add(expression), frame: 15, last: 72)
            let base = try d.make(animated: false)
            let prior = d.bodyDimensions(in: base.scene, bodyID: base.bodyID)
            let initial = d
            for part in StudioCharacter.BodyFeature.allCases {
                d[shape: part] = part.neutral + 0.55 * (part.range.upperBound - part.neutral)
            }
            let copy = try StudioCharacter.read(d.encoded())
            XCTAssertEqual(initial.faceKeys(last: 72), copy.faceKeys(last: 72))
            XCTAssertEqual(initial.controls.left, copy.controls.left)
            XCTAssertEqual(initial.controls.right, copy.controls.right)
            let place = SIMD3<Double>(1.8, 0.37, -2.5)
            let made = try copy.make(at: place)
            let s = made.scene, rig = try XCTUnwrap(s.skeletons[made.skeletonID])
            let after = copy.bodyDimensions(in: s, bodyID: made.bodyID)
            XCTAssertTrue(s.objects.values.contains { $0.garment != nil })
            let bones = try HumanBones(rig), rest = rig.restWorldMatrices()
            func p(_ id: JointID) throws -> SIMD3<Double> { try XCTUnwrap(rest[id]).transformPoint(.zero) }
            for side in [bones.left, bones.right] {
                let shoulder = try p(side.upperArm), elbow = try p(side.forearm), wrist = try p(side.hand)
                XCTAssertEqual(try XCTUnwrap(after[.upperArm]), simd_distance(shoulder, elbow), accuracy: 1e-7)
                XCTAssertEqual(try XCTUnwrap(after[.forearm]), simd_distance(elbow, wrist), accuracy: 1e-7)
                XCTAssertEqual(try XCTUnwrap(after[.knee]), try p(side.shin).y - place.y, accuracy: 0.0001)
            }
            for part in StudioCharacter.BodyFeature.allCases {
                let start = try XCTUnwrap(prior[part]), end = try XCTUnwrap(after[part])
                XCTAssertGreaterThan(end, start, "\(preset) \(part)")
                XCTAssertLessThan(end, copy.height * 0.5, "\(part) included an arm or the wrong coordinate space")
            }
            let wave = try XCTUnwrap(made.clipID)
            let data = try XCTUnwrap(s.objects[made.bodyID]?.kind.meshData)
            let blink = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeBlinkLeft" })
            // The key was saved at 15/72. This motion runs at normal speed.
            let end = try XCTUnwrap(s.clips[wave]?.endFrame)
            let peak = Int((15.0 * Double(end) / 72).rounded())
            XCTAssertEqual(copy.faceKeys(last: end).first?.frame, peak)
            XCTAssertEqual(AnimationEvaluator.evaluate(snapshot: s, clipID: wave, frame: peak).shapeKeyWeights[blink.id] ?? 0,
                           1, accuracy: 0.0001)
            XCTAssertEqual(AnimationEvaluator.evaluate(snapshot: s, clipID: wave, frame: peak - 1).shapeKeyWeights[blink.id] ?? 0,
                           Double(peak - 1) / Double(peak), accuracy: 0.0001)
        }
    }
}

final class StudioContourTests: XCTestCase {
    typealias V = SIMD3<Double>
    typealias Source = StudioCharacter.Preview.FrameSource

    func testDefaultEncodingResetAndInvalidOffsets() throws {
        for preset in StudioCharacter.Preset.allCases {
            var recipe = StudioCharacter(preset)
            let prior = try recipe.encoded()
            XCTAssertFalse(String(decoding: prior, as: UTF8.self).contains("\"contours\""))
            recipe = try StudioCharacter.read(prior)
            recipe[contour: true].cheek = 0.75
            recipe[contour: false].jaw = -1
            XCTAssertEqual(try StudioCharacter.read(recipe.encoded()), recipe)
            recipe[contour: true] = .init()
            XCTAssertEqual(recipe[contour: false].jaw, -1)
            recipe[contour: false] = .init()
            XCTAssertEqual(try recipe.encoded(), prior)
            recipe[contour: true].jaw = .nan
            XCTAssertThrowsError(try recipe.validate())
            recipe[contour: true] = .init()
            recipe[contour: false].cheek = -1.01
            XCTAssertThrowsError(try StudioCharacter.read(JSONEncoder().encode(recipe)))
        }
    }

    private func mesh(_ source: Source, at frame: Int? = nil) throws -> MeshHandle {
        let data = try XCTUnwrap(source.scene.objects[source.bodyID]?.kind.meshData)
        let mesh = try XCTUnwrap(source.scene.meshes[data.meshID])
        guard let frame else { return mesh }
        let pose = AnimationEvaluator.evaluate(snapshot: source.scene, clipID: source.clipID, frame: frame)
        return SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
            shapeKeys: data.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: pose)
    }

    private func points(_ mesh: MeshHandle) -> [UInt64: V] {
        defer { withExtendedLifetime(mesh) {} }
        return Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
    }

    func testPortraitHandlesFollowTheSameSkinThroughSideEdits() throws {
        typealias Pin = StudioCharacter.FacePin
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var cache = StudioCharacter.Preview()
            XCTAssertTrue(cache.contourVertices().isEmpty)
            let original = StudioCharacter(preset)
            let first = try cache.prepare(original, animated: false)
            let markers = cache.contourVertices()
            let rest = points(try mesh(first))
            XCTAssertEqual(markers.count, 4)
            XCTAssertEqual(Set(markers.values.compactMap { $0.first }).count, 4)
            let unit = original.height * original.head
            for pin in Pin.allCases where !pin.profile {
                let tip = try XCTUnwrap(markers[pin]?.first)
                let start = try XCTUnwrap(rest[tip])
                XCTAssertEqual(start.x > 0, pin.left)
                XCTAssertGreaterThan(start.z, 0.09 * unit)
                var draft = original
                if pin.cheek { draft[contour: pin.left].cheek = 0.8 }
                else { draft[contour: pin.left].jaw = 0.8 }
                let after = try cache.prepare(draft, animated: false)
                XCTAssertEqual(cache.contourVertices(), markers)
                let changed = points(try mesh(after))
                let result = try XCTUnwrap(changed[tip])
                XCTAssertGreaterThan(abs(result.x) - abs(start.x), 0.001)
                XCTAssertEqual(result.y, start.y)
                for other in Pin.allCases where !other.profile && other.left != pin.left {
                    for id in try XCTUnwrap(markers[other]) { XCTAssertEqual(rest[id], changed[id]) }
                }
                let reopened = try StudioCharacter.read(draft.encoded())
                XCTAssertEqual(reopened, draft)
            }
            var linked = original
            linked.face[.jaw] = -0.4
            let relinked = try cache.prepare(linked, animated: false)
            let current = points(try mesh(relinked))
            XCTAssertEqual(cache.contourVertices().count, 4)
            for ids in cache.contourVertices().values {
                XCTAssertTrue(ids.allSatisfy { current[$0] != nil })
            }
        }
    }

    func testProfileDepthOnlyMovesItsFeatureAndPreservesTheBase() throws {
        for preset in StudioCharacter.Preset.allCases {
            var draft = StudioCharacter(preset)
            draft[contour: false].cheek = 0.45
            draft[contour: true].jaw = -0.6
            let legacy = try draft.encoded()
            XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("profileSculpt"))
            let original = try StudioCharacter.read(legacy)
            let unit = original.height * original.head
            let mouth = 1 - FaceLandmarks.project(original.face, height: 1).mouthLeft.y
            var cache = StudioCharacter.Preview()
            let base = try cache.prepare(original, animated: false)
            let rest = try mesh(base)
            let pointsBefore = points(rest)
            let triangles = try StudioTriangle.triangles(rest, world: matrix_identity_double4x4)
            let pins = cache.contourVertices(profile: true)
            XCTAssertEqual(pins.count, 2)
            for pin in [StudioCharacter.FacePin.nose, .chin] {
                let tip = try XCTUnwrap(pins[pin]?.first)
                for amount in [-1.0, 1.0] {
                    draft = original
                    if pin == .nose { draft.faceDepth.nose = amount }
                    else { draft.faceDepth.chin = amount }
                    XCTAssertEqual(try StudioCharacter.read(draft.encoded()), draft)
                    XCTAssertTrue(draft.sameCut(as: original))
                    let frame = try cache.prepare(draft, animated: false)
                    XCTAssertEqual(frame.bodyID, base.bodyID)
                    XCTAssertEqual(cache.contourVertices(profile: true), pins)
                    let changed = points(try mesh(frame))
                    XCTAssertEqual(changed.keys, pointsBefore.keys)
                    var moved = 0, flipped = 0
                    for (id, before) in pointsBefore {
                        let delta = try XCTUnwrap(changed[id]) - before
                        if delta == .zero { continue }
                        moved += 1
                        XCTAssertEqual(delta.x, 0)
                        XCTAssertEqual(delta.y, 0)
                        XCTAssertGreaterThan(delta.z * amount, 0)
                        XCTAssertLessThan(abs(before.x), 0.105 * unit)
                        XCTAssertEqual((before.y - original.height + unit) / unit > mouth, pin == .nose)
                    }
                    for t in triangles {
                        let a = try XCTUnwrap(changed[t.ids.x])
                        let b = try XCTUnwrap(changed[t.ids.y])
                        let c = try XCTUnwrap(changed[t.ids.z])
                        if a == t.a && b == t.b && c == t.c { continue }
                        let n = simd_cross(t.b - t.a, t.c - t.a)
                        if simd_length(n) > 1e-13 && simd_dot(n, simd_cross(b - a, c - a)) <= 0 { flipped += 1 }
                    }
                    let dz = try XCTUnwrap(changed[tip]).z - XCTUnwrap(pointsBefore[tip]).z
                    print("PROFILE \(preset) \(pin) \(amount) moved \(moved) tip \(dz * 1000) mm flipped \(flipped)")
                    XCTAssertGreaterThan(dz * amount, 0.003)
                    XCTAssertGreaterThan(moved, 2)
                    XCTAssertEqual(flipped, 0)
                    draft.faceDepth = .init()
                    XCTAssertEqual(try draft.encoded(), legacy)
                }
            }
            draft.faceDepth.nose = 1.001
            XCTAssertThrowsError(try StudioCharacter.read(JSONEncoder().encode(draft)))
            draft.faceDepth.nose = 0
            draft.faceDepth.chin = .nan
            XCTAssertThrowsError(try draft.validate())
        }
    }

    func testRestLandmarksAreLocalAndKeepTheCenterAndWinding() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            let original = StudioCharacter(preset)
            let unit = original.height * original.head
            let chin = original.height - unit
            let pins = FaceLandmarks.project(original.face, height: 1)
            let cheekY = 1 - (try XCTUnwrap(pins.cheek)).y
            let jawY = 1 - (try XCTUnwrap(pins.jaw)).y
            var cache = StudioCharacter.Preview()
            let base = try cache.prepare(original, animated: false)
            let rest = try mesh(base)
            let reference = points(rest)
            let triangles = try StudioTriangle.triangles(rest, world: matrix_identity_double4x4)
            for left in [true, false] {
                for cheek in [true, false] {
                    for amount in [-1.0, 1.0] {
                        var recipe = original
                        if cheek { recipe[contour: left].cheek = amount }
                        else { recipe[contour: left].jaw = amount }
                        let sample = try cache.prepare(recipe, animated: false)
                        XCTAssertEqual(sample.bodyID, base.bodyID)
                        let edited = points(try mesh(sample))
                        XCTAssertTrue(edited.keys == reference.keys)
                        var moved = 0, wrongSide = 0, flipped = 0, peak = 0.0, depth = 0.0
                        for (id, p) in reference {
                            let d = try XCTUnwrap(edited[id]) - p
                            guard d != .zero else { continue }
                            moved += 1
                            if (p.x > 0) != left || abs(p.x) <= unit * 0.105 { wrongSide += 1 }
                            XCTAssertEqual(d.y, 0)
                            let y = (p.y - chin) / unit
                            XCTAssertLessThan(abs(y - (cheek ? cheekY : jawY)), 0.131)
                            peak = max(peak, d.x * amount * (left ? 1 : -1))
                            depth = max(depth, d.z * amount)
                        }
                        for t in triangles {
                            let a = try XCTUnwrap(edited[t.ids.x])
                            let b = try XCTUnwrap(edited[t.ids.y])
                            let c = try XCTUnwrap(edited[t.ids.z])
                            if a == t.a && b == t.b && c == t.c { continue }
                            let n = simd_cross(t.b - t.a, t.c - t.a)
                            if simd_length(n) > 1e-13 && simd_dot(n, simd_cross(b - a, c - a)) <= 0 { flipped += 1 }
                        }
                        print("REST \(preset) \(left ? "L" : "R") \(cheek ? "cheek" : "jaw") \(amount) moved \(moved) lateral \(peak*1000) mm depth \(depth*1000) mm wrong \(wrongSide) flipped \(flipped)")
                        XCTAssertGreaterThan(moved, 15)
                        XCTAssertGreaterThan(peak, 0.004)
                        if cheek { XCTAssertGreaterThan(depth, 0.002) } else { XCTAssertEqual(depth, 0) }
                        XCTAssertEqual(wrongSide, 0)
                        XCTAssertEqual(flipped, 0)
                    }
                }
            }
            let reset = try cache.prepare(original, animated: false)
            XCTAssertTrue(try points(mesh(reset)) == reference)
        }
    }

    func testSmileAndBlinkKeepTheirDeltasAndReopenedMeshInScene() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var recipe = StudioCharacter(preset)
            recipe.motion = .wave
            recipe.autoBlink = true
            recipe.teeth = true
            var pose = recipe.baseFacePose
            try recipe.editFace(.add(pose), frame: 9, last: 72)
            pose.smileL = 1
            pose.smileR = 0.4
            pose.lidL = 1
            pose.lidR = 0.9
            pose.jaw = 0.6
            try recipe.editFace(.add(pose), frame: 15, last: 72)
            try recipe.editFace(.add(recipe.baseFacePose), frame: 21, last: 72)
            var cache = StudioCharacter.Preview()
            let base = try cache.prepare(recipe, animated: true)
            recipe[contour: true].cheek = 0.875
            recipe[contour: true].jaw = 0.75
            recipe[contour: false].cheek = -0.8125
            recipe[contour: false].jaw = -0.875
            recipe.faceDepth.nose = 0.85
            recipe.faceDepth.chin = -0.75
            let saved = try StudioCharacter.read(recipe.encoded())
            let edited = try cache.prepare(saved, animated: true)
            let a = points(try mesh(base)), b = points(try mesh(edited))
            XCTAssertTrue(a != b)
            let empty = DocumentSnapshot.makeEmpty()
            let made = try saved.make(in: empty)
            let scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
            let data = try XCTUnwrap(scene.objects[made.bodyID]?.kind.meshData)
            let inserted = try XCTUnwrap(scene.meshes[data.meshID])
            let live = try mesh(edited)
            XCTAssertTrue(inserted.vertices.map { V(pgVec3d: $0.position) } == live.vertices.map { V(pgVec3d: $0.position) })
            withExtendedLifetime(live) {}
            // GLB splits vertices at material and shading seams. Match by the
            // actual sculpted bind position at the interchange precision.
            let output = try StudioDelivery.export(scene, bodyID: made.bodyID)
            let copy = try GLBImporter.importGLB(data: output.data).snapshot
            let wave = try XCTUnwrap(copy.clips.values.first { $0.name.hasSuffix(" Wave") })
            let skin = try XCTUnwrap(copy.objects.values.compactMap { $0.kind.meshData }.first {
                $0.shapeKeys.contains { $0.name == "eyeBlinkLeft" }
            })
            // Verify that delivery preserves the native companion motion too.
            let idle = try XCTUnwrap(scene.clips.values.first { $0.name.hasSuffix(" Idle") })
            let baked = try XCTUnwrap(copy.clips.values.first { $0.name == idle.name })
            XCTAssertEqual(idle.endFrame, baked.endFrame)
            let blink = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeBlinkLeft" })
            let imported = try XCTUnwrap(skin.shapeKeys.first { $0.name == blink.name })
            var peak = 0.0
            for frame in 0...idle.endFrame {
                let native = AnimationEvaluator.evaluate(snapshot: scene, clipID: idle.id, frame: frame)
                let delivered = AnimationEvaluator.evaluate(snapshot: copy, clipID: baked.id, frame: frame)
                let amount = native.shapeKeyWeights[blink.id] ?? blink.weight
                peak = max(peak, amount)
                XCTAssertEqual(amount, delivered.shapeKeyWeights[imported.id] ?? imported.weight, accuracy: 1e-5)
            }
            XCTAssertEqual(peak, 1, accuracy: 1e-5)
            let surface = try XCTUnwrap(copy.meshes[skin.meshID])
            let chin = recipe.height * (1 - recipe.head)
            let face = b.filter { $0.value.y >= chin }
            let index = Dictionary(grouping: face.keys, by: { SIMD3<Float>(face[$0]!) })
            var match = [UInt64: [UInt64]]()
            for v in surface.vertices {
                match[v.id] = index[SIMD3<Float>(V(pgVec3d: v.position))]
            }
            XCTAssertTrue(Set(match.values.joined()) == Set(face.keys))
            var glb = 0.0
            var worst = 0.0, eye = 0.0, mouth = 0.0
            let origin = points(try mesh(base, at: 9))
            let unit = recipe.head * recipe.height
            for frame in [0,9,12,15,18,21] {
                let before = points(try mesh(base, at: frame)), after = points(try mesh(edited, at: frame))
                let sample = AnimationEvaluator.evaluate(snapshot: copy, clipID: wave.id, frame: frame)
                let morphs = SkinningEvaluator.deformMesh(baseMesh: surface, meshWorldMatrix: matrix_identity_double4x4,
                    shapeKeys: skin.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: sample)
                for v in morphs.vertices {
                    guard let ids = match[v.id] else { continue }
                    let xyz = V(pgVec3d: v.position)
                    glb = max(glb, try XCTUnwrap(ids.compactMap { after[$0] }.map { simd_distance(xyz, $0) }.min()))
                }
                withExtendedLifetime(morphs) {}
                for (id, p) in a {
                    let d = try XCTUnwrap(after[id]) - (try XCTUnwrap(b[id]))
                    let r = try XCTUnwrap(before[id]) - p
                    worst = max(worst, simd_distance(d, r))
                    if frame == 15 {
                        let change = try simd_distance(XCTUnwrap(origin[id]), XCTUnwrap(before[id]))
                        let y = (p.y - recipe.height + unit) / unit
                        if (0.4...0.6).contains(y) { eye = max(eye, change) }
                        if (0.1...0.3).contains(y) { mouth = max(mouth, change) }
                    }
                }
            }
            print("CONTOUR \(preset) GLB \(match.count) head vertices max morph error \(glb*1000) mm")
            XCTAssertLessThan(glb, 1e-6)
            print("CONTOUR \(preset) blink \(eye*1000) mm smile/jaw \(mouth*1000) mm max delta error \(worst*1000) mm")
            XCTAssertGreaterThan(eye, 0.001)
            XCTAssertGreaterThan(mouth, 0.001)
            XCTAssertLessThan(worst, 1e-9)
        }
    }
}

final class StudioCombTests: XCTestCase {
    typealias Point = SIMD3<Double>
    let lockLayer = "Side Locks"

    private func length(_ line: [Point]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }

    func testGuideLocksProtectBothSidesAndRestoreEveryOlderVersion() throws {
        var source = StudioCharacter(.mira)
        source[groom: lockLayer][tip: 0] = [0.03, 0, 0]
        source[groom: lockLayer].comb([0], side: .left, mirror: true, sweep: [0.2, 0, 0])
        for version in 1...5 {
            switch version {
            case 2: source.breastDynamics = .init()
            case 3: source.breastDynamics?.mask = [.init(side: .both, x: 0, y: 0, radius: 1, value: 0)]
            case 4: source.lowerBodyDynamics = .init()
            case 5: source.upperBodyDynamics = .init()
            default: break
            }
            let old = try source.encoded()
            XCTAssertEqual(source.version, version)
            var draft = source
            draft[groom: lockLayer].setLocked(true, guides: [2, 0])
            XCTAssertEqual(draft.version, 6)
            let saved = try draft.encoded()
            draft = try StudioCharacter.read(saved)
            XCTAssertEqual(draft[groom: lockLayer].lockedGuides, [0, 2])
            draft[groom: lockLayer][tip: 0] = .zero
            draft[groom: lockLayer][guide: 0, side: .right, bend: true] = [0.1, 0, 0]
            draft[groom: lockLayer].comb([0, 1], side: .right, mirror: true, length: 0.2)
            draft[groom: lockLayer].comb([0], side: .left, mirror: true, reset: true)
            XCTAssertEqual(try draft.encoded(), saved)
            draft.layers = nil
            XCTAssertEqual(try StudioCharacter.read(draft.encoded()).version, 6)
            draft.layers = .layered
            draft[groom: lockLayer].setLocked(false, guides: [2])
            XCTAssertEqual(draft.version, 6)
            draft[groom: lockLayer].setLocked(false, guides: [0])
            XCTAssertEqual(try draft.encoded(), old)
        }
        source[groom: lockLayer].setLocked(true, guides: [0])
        let json = String(decoding: try source.encoded(), as: UTF8.self)
        for list in ["[]", "[0,0]", "[-1]", "[1,0]", "[3]"] {
            let invalid = json.replacingOccurrences(of: #""lockedGuides"\s*:\s*\[\s*0\s*\]"#, with: "\"lockedGuides\": " + list, options: .regularExpression)
            XCTAssertNotEqual(invalid, json)
            XCTAssertThrowsError(try StudioCharacter.read(Data(invalid.utf8)))
        }
    }

    func testGroupSweepPreservesLengthsAndOldAsymmetryAcrossCuts() throws {
        var recipe = StudioCharacter()
        recipe[groom: lockLayer][tip: 2] = [0.02,0.03,0.02]
        recipe[groom: lockLayer][guide: 0, side: .left, bend: true] = [0.06,0.04,0]
        recipe[groom: lockLayer][guide: 1, side: .right, bend: false] = [-0.04,0.05,0.02]
        let original = try recipe.encoded()
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("strokes"))
        let layer = try XCTUnwrap(recipe.layers?.validationLayers.first { $0.name == lockLayer })
        let old = recipe[groom: lockLayer]
        let left = old.lines(in: layer, side: .left), right = old.lines(in: layer, side: .right)
        recipe[groom: lockLayer].comb([0,1], side: .left, sweep: [0.23,-0.1,0.18])
        let swept = recipe[groom: lockLayer].lines(in: layer, side: .left)
        XCTAssertEqual(recipe[groom: lockLayer].lines(in: layer, side: .right), right)
        XCTAssertEqual(left[2], swept[2])
        for i in 0...1 {
            XCTAssertEqual(left[i][0], swept[i][0])
            XCTAssertNotEqual(left[i].last, swept[i].last)
            for k in left[i].indices.dropFirst() {
                let a = simd_distance(left[i][k], left[i][k-1])
                let b = simd_distance(swept[i][k], swept[i][k-1])
                XCTAssertEqual(a, b, accuracy: 1e-12)
            }
        }
        recipe[groom: lockLayer].comb([0,1], side: .left, length: 0.2)
        recipe[groom: lockLayer].comb([0,1], side: .right, mirror: true, sweep: [-0.18,0.05,0.1], length: -0.05)
        let read = try StudioCharacter.read(recipe.encoded())
        XCTAssertEqual(read, recipe)
        let both = read[groom: lockLayer]
        for i in 0...1 {
            XCTAssertEqual(length(both.lines(in: layer, side: .left)[i]), length(left[i]) * 1.15, accuracy: 1e-12)
            XCTAssertEqual(length(both.lines(in: layer, side: .right)[i]), length(right[i]) * 0.95, accuracy: 1e-12)
        }
        var mirrored = StudioCharacter.Groom()
        mirrored.comb([0,1], side: .right, mirror: true, sweep: [-0.4,0.14,-0.15], length: 0.19)
        let reflect = mirrored.lines(in: layer, side: .left).map { $0.map { Point(-$0.x, $0.y, $0.z) } }
        XCTAssertEqual(mirrored.lines(in: layer, side: .right), reflect)
        recipe.layers = .flowing
        XCTAssertEqual(recipe[groom: lockLayer], .init())
        recipe.layers = .layered
        XCTAssertEqual(recipe[groom: lockLayer], both)
        recipe[groom: lockLayer].comb([0,1], side: .right, mirror: true, reset: true)
        XCTAssertEqual(try recipe.encoded(), original)
    }

    func testFringeLimitsAndInvalidSelections() throws {
        let fringe = "Fringe"
        var draft = StudioCharacter()
        let layer = try XCTUnwrap(draft.layers?.validationLayers.first { $0.name == fringe })
        let original = try draft.encoded()
        draft[groom: fringe].comb([0,3], side: .linked, length: 2)
        draft[groom: fringe].comb([1], side: .linked, length: -2)
        let first = draft[groom: fringe]
        XCTAssertEqual(first.lengthScale(0, side: .linked), 1.45)
        XCTAssertEqual(first.lengthScale(1, side: .linked), 0.65)
        let lines = first.lines(in: layer, side: .linked)
        XCTAssertEqual(lines[2], layer.guides[2])
        XCTAssertEqual(length(lines[3]), 1.45 * length(layer.guides[3]), accuracy: 1e-12)
        draft[groom: fringe].comb([0], side: .linked, sweep: [.nan,0,0])
        XCTAssertEqual(first, draft[groom: fringe])
        let saved = try draft.encoded()
        var json = try XCTUnwrap(String(data: saved, encoding: .utf8))
        XCTAssertTrue(json.contains("1.45"))
        json = json.replacingOccurrences(of: "1.45", with: "4.00")
        XCTAssertThrowsError(try StudioCharacter.read(Data(json.utf8)))
        for (target, side, index): (String, StudioCharacter.Groom.Side, Int) in
            [(fringe, .right, 0), (fringe, .linked, 10), (lockLayer, .linked, 0), (lockLayer, .left, -1)] {
            var copy = draft
            copy[groom: target].comb([index], side: side, sweep: [0.5,0,0])
            XCTAssertThrowsError(try copy.encoded())
        }
        draft[groom: fringe].comb([0,1,3], side: .linked, reset: true)
        XCTAssertEqual(try draft.encoded(), original)
    }

    func testGeneratedLocksMatchDiagramAndPreserveOppositeMesh() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var recipe = StudioCharacter(preset)
            recipe.layers = .layered
            recipe.motion = .wave
            recipe[groom: lockLayer][guide: 0, side: .right, bend: false] = [-0.08,-0.02,0.01]
            var cache = StudioCharacter.Preview()
            let initial = try cache.prepare(recipe, animated: false)
            let old = try XCTUnwrap(initial.fittedLayers.first { $0.name == lockLayer })
            func vertices(_ frame: StudioCharacter.Preview.FrameSource) throws -> [Point] {
                let data = try XCTUnwrap(frame.scene.objects.values.first { $0.hair != nil }?.kind.meshData)
                let mesh = try XCTUnwrap(frame.scene.meshes[data.meshID])
                return mesh.vertices.map { Point(pgVec3d: $0.position) }
            }
            let a = try vertices(initial)
            recipe[groom: lockLayer].comb([0,1], side: .left, sweep: [0.28,-0.05,0.14], length: 0.2)
            let read = try StudioCharacter.read(recipe.encoded())
            let preview = try cache.prepare(read, animated: true)
            let b = try vertices(preview)
            let diff = Set(a).symmetricDifference(Set(b))
            XCTAssertGreaterThan(diff.count, 10)
            XCTAssertTrue(diff.allSatisfy { $0.x > 0 })
            XCTAssertGreaterThan(a.filter { $0.x < 0 }.count, 100)
            print("COMB \(preset) changed unique positions \(diff.count), unchanged opposite points \(a.filter { $0.x < 0 }.count)")
            let empty = DocumentSnapshot.makeEmpty()
            let built = try read.make(in: empty)
            let inserted = try DocumentReducer.apply(command: built.command, to: empty, selection: .init()).get().snapshot
            let hair = try XCTUnwrap(inserted.objects.values.first { $0.hair != nil })
            let layers = try XCTUnwrap(hair.hair?.layers)
            let left = try XCTUnwrap(layers.first { $0.name == lockLayer })
            let right = try XCTUnwrap(layers.first { $0.name == lockLayer + " · R" })
            XCTAssertEqual(left.guides, read[groom: lockLayer].lines(in: old, side: .left))
            XCTAssertEqual(right.guides, read[groom: lockLayer].lines(in: old, side: .right))
            XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, built.skeletonID)
            let file = try StudioDelivery.export(inserted, bodyID: built.bodyID)
            let imported = try GLBImporter.importGLB(data: file.data).snapshot
            let result = try XCTUnwrap(imported.objects.values.first { $0.name == hair.name }?.kind.meshData)
            XCTAssertNotNil(result.skinBinding)
            let mesh = try XCTUnwrap(imported.meshes[result.meshID])
            let delivery = Set(mesh.vertices.map { SIMD3<Float>(Point(pgVec3d: $0.position)) })
            let source = try XCTUnwrap(inserted.meshes[try XCTUnwrap(hair.kind.meshData?.meshID)])
            let reference = Set(source.vertices.map { SIMD3<Float>(Point(pgVec3d: $0.position)) })
            XCTAssertEqual(delivery.symmetricDifference(reference).count, 0)
        }
    }
}

private func studioLids(_ scene: DocumentSnapshot, clipID: ClipID?) throws -> [SIMD2<Double>] {
    let clip = try XCTUnwrap(clipID.flatMap { scene.clips[$0] })
    let keys = try XCTUnwrap(scene.objects.values.compactMap { $0.kind.meshData?.shapeKeys }
        .first { $0.contains { $0.name == "eyeBlinkLeft" } })
    let left = try XCTUnwrap(keys.first { $0.name == "eyeBlinkLeft" })
    let right = try XCTUnwrap(keys.first { $0.name == "eyeBlinkRight" })
    return (clip.startFrame...clip.endFrame).map { frame in
        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
        return [pose.shapeKeyWeights[left.id] ?? left.weight, pose.shapeKeyWeights[right.id] ?? right.weight]
    }
}

final class StudioEyeAnimationTests: XCTestCase {
    private func checkPortraitObjects(_ portrait: DocumentSnapshot, _ source: DocumentSnapshot) throws {
        var objects = portrait.objects
        for id in portrait.grooms.keys where source.grooms[id] == nil {
            var data = try XCTUnwrap(objects[id]?.kind.meshData)
            let original = try XCTUnwrap(source.objects[id]?.kind.meshData)
            XCTAssertEqual(data.materialSlots.count, 2)
            guard data.materialSlots.count == 2 else { return }
            let emitter = try XCTUnwrap(data.materialSlots[0].flatMap { portrait.materials[$0] })
            let fibers = try XCTUnwrap(data.materialSlots[1].flatMap { portrait.materials[$0] })
            XCTAssertEqual(emitter.alphaMode, .mask(cutoff: 0.5))
            XCTAssertEqual(emitter.baseColorFactor.w, 0)
            XCTAssertEqual(fibers.hairRoughness, 0.34)
            XCTAssertEqual(portrait.grooms[id]?.materialSlot, 1)
            data.materialSlots = original.materialSlots
            objects[id]?.kind = .mesh(data)
        }
        let body = try XCTUnwrap(source.objects.values.first { $0.figure != nil })
        let original = try XCTUnwrap(body.kind.meshData)
        var data = try XCTUnwrap(objects[body.id]?.kind.meshData)
        let old = try XCTUnwrap(source.meshes[original.meshID])
        let new = try XCTUnwrap(portrait.meshes[data.meshID])
        defer { withExtendedLifetime((old, new)) {} }
        let added = Set(new.vertices.dropFirst(old.vertexCount).map(\.id))
        XCTAssertEqual(added.count, 112 * 18)
        XCTAssertEqual(new.faceCount, old.faceCount + 112 * 30)
        XCTAssertEqual(new.vertices.prefix(old.vertexCount).map(\.id), old.vertices.map(\.id))
        XCTAssertEqual(new.edges.prefix(old.edges.count).map(\.id), old.edges.map(\.id))
        XCTAssertEqual(new.faces.prefix(old.faceCount).map(\.id), old.faces.map(\.id))
        XCTAssertEqual(new.corners.prefix(old.corners.count).map(\.id), old.corners.map(\.id))
        XCTAssertEqual(data.materialSlots.count, original.materialSlots.count + 1)
        let finish = try XCTUnwrap(data.materialSlots.last.flatMap { $0 }.flatMap { portrait.materials[$0] })
        XCTAssertTrue(finish.name.hasSuffix(" Lid lashes"))
        data.materialSlots.removeLast()
        var binding = try XCTUnwrap(data.skinBinding)
        let rig = try XCTUnwrap(portrait.skeletons[binding.skeletonID])
        let head = try HumanBones(rig).head
        let index = try XCTUnwrap(rig.joints.firstIndex { $0.id == head })
        XCTAssertTrue(added.allSatisfy { binding.vertexWeights[$0]?.total(of: UInt16(index)) == 1 })
        binding.vertexWeights = binding.vertexWeights.filter { !added.contains($0.key) }
        data.skinBinding = binding
        for i in data.shapeKeys.indices {
            data.shapeKeys[i].vertexDeltas = data.shapeKeys[i].vertexDeltas.filter { !added.contains($0.key) }
        }
        objects[body.id]?.kind = .mesh(data)
        XCTAssertTrue(objects == source.objects, "Only appended lashes and fitted hair slots should change the objects")
    }

    func testLashRefitFollowsEditedLidsAfterMaterialRename() throws {
        var recipe = StudioCharacter(.theo)
        recipe.portraitMaterials = true
        recipe.motion = .jump
        let made = try recipe.make()
        let id = made.bodyID
        var scene = made.scene
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let lash = try XCTUnwrap(data.materialSlots.last ?? nil)
        let skin = try XCTUnwrap(data.materialSlots.first ?? nil)
        scene.materials[skin]?.name = "Artist Lid lashes"
        scene.materials[lash]?.name = "Mascara"
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        defer { withExtendedLifetime(mesh) {} }
        let ids = mesh.vertices.suffix(112 * 18).map(\.id)
        XCTAssertTrue(mesh.faces.suffix(112 * 30).allSatisfy { Int($0.materialSlot) == data.materialSlots.count - 1 })
        let history = TransactionHistory(initialSnapshot: scene)
        var shape = try XCTUnwrap(scene.objects[id]?.figure?.face)
        shape[.eyeSpacing] = 0.4
        shape[.eyeHeight] = 0.27
        let command = try scene.faceCommand(shape, on: id)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let edited = history.committedSnapshot
        let changed = try XCTUnwrap(edited.meshes[data.meshID])
        defer { withExtendedLifetime(changed) {} }
        let after = try XCTUnwrap(edited.objects[id]?.kind.meshData)
        XCTAssertTrue(after.skinBinding == data.skinBinding)
        XCTAssertEqual(after.shapeKeys.map(\.id), data.shapeKeys.map(\.id))
        XCTAssertEqual(edited.materials[lash]?.name, "Mascara")
        let moved = zip(mesh.vertices.suffix(ids.count), changed.vertices.suffix(ids.count)).map {
            SIMD3<Double>(pgVec3d: $1.position) - SIMD3<Double>(pgVec3d: $0.position)
        }
        XCTAssertGreaterThan(moved.map { simd_length($0) }.max() ?? 0, 0.0001)
        for start in stride(from: 0, to: ids.count, by: 18) {
            XCTAssertTrue(moved[start..<(start + 18)].allSatisfy { simd_distance($0, moved[start]) < 1e-12 })
        }
        for side in ["Left", "Right"] {
            let key = try XCTUnwrap(after.shapeKeys.first { $0.name == "eyeBlink" + side })
            let was = try XCTUnwrap(data.shapeKeys.first { $0.id == key.id })
            XCTAssertTrue(ids.contains { key.vertexDeltas[$0] != nil && key.vertexDeltas[$0] != was.vertexDeltas[$0] })
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), scene.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), edited.semanticHash())
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: edited, to: url)
        let saved = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(saved.semanticHash(), edited.semanticHash())
        let exported = try StudioDelivery.export(saved, bodyID: id)
        let copy = try GLBImporter.importGLB(data: exported.data).snapshot
        let part = try XCTUnwrap(copy.objects.values.compactMap { $0.kind.meshData }.first { !$0.shapeKeys.isEmpty })
        let slot = try XCTUnwrap(part.materialSlots.firstIndex { $0.flatMap { copy.materials[$0] }?.name == "Mascara" })
        let delivered = try XCTUnwrap(copy.meshes[part.meshID])
        XCTAssertEqual(delivered.faces.filter { Int($0.materialSlot) == slot }.count, 112 * 30)
    }

    func testPortraitRecipeRestoresEarlierSettings() throws {
        var draft = StudioCharacter(.theo)
        for version in 1...6 {
            switch version {
            case 2: draft.breastDynamics = .init()
            case 3: draft.breastDynamics?.mask = [.init(side: .both, x: 0, y: 0, radius: 1, value: 0)]
            case 4: draft.lowerBodyDynamics = .init()
            case 5: draft.upperBodyDynamics = .init()
            case 6:
                draft.layers = .layered
                draft[groom: "Side Locks"].setLocked(true, guides: [0])
            default: break
            }
            let initial = try draft.encoded()
            XCTAssertEqual(draft.version, version)
            draft.portraitMaterials = true
            XCTAssertEqual(draft.version, 7)
            let saved = try draft.encoded()
            draft = try StudioCharacter.read(saved)
            XCTAssertEqual(draft.portraitMaterials, true)
            draft.portraitMaterials = false
            XCTAssertEqual(try draft.encoded(), initial)
        }
        var drawn = StudioCharacter(.aya)
        drawn.portraitMaterials = true
        XCTAssertThrowsError(try drawn.encoded())
    }

    func testSavedPortraitMovesAndSurvivesSceneEditAndDelivery() throws {
        var recipe = StudioCharacter(.theo)
        recipe.motion = .jump
        recipe.face = .init()
        recipe.wearsHair = true
        recipe.layers = nil
        recipe.cut = .short
        recipe.portraitMaterials = true
        let draft = try StudioCharacter.read(recipe.encoded())
        var preview = StudioCharacter.Preview()
        let animated = try preview.prepare(draft, animated: true)
        XCTAssertNotNil(animated.clipID)
        let first = try XCTUnwrap(animated.scene.hair(on: animated.bodyID).first)
        XCTAssertNotNil(animated.scene.grooms[first])
        let base = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot: base)
        let made = try draft.make(in: base, at: [0.5, 0, 0])
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        let inserted = history.committedSnapshot
        XCTAssertEqual(inserted.semanticHash(), made.scene.semanticHash())
        let hair = try XCTUnwrap(inserted.hair(on: made.bodyID).first)
        XCTAssertNotNil(inserted.grooms[hair])
        XCTAssertEqual(Set(inserted.images.values.map(\.sha256)), Set(animated.scene.images.values.map(\.sha256)))
        let eyes = try XCTUnwrap(inserted.materials.values.first { $0.name.hasSuffix(" Eyes") })
        XCTAssertEqual(eyes.normalTexture.flatMap { inserted.images[$0.imageID]?.name }, "Corneal slope")
        let image = try XCTUnwrap(eyes.baseColorTexture.flatMap { inserted.images[$0.imageID] })
        let edit = try inserted.faceCommand(FaceShape(.natural, [.jaw: 0.18]), on: made.bodyID)
        XCTAssertTrue(history.commit(command: edit).isCommitted)
        XCTAssertEqual(history.committedSnapshot.materials[eyes.id], eyes)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), inserted.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), base.semanticHash())
        _ = try history.redo().get()
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: history.committedSnapshot, to: url)
        let saved = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(saved.semanticHash(), inserted.semanticHash())
        XCTAssertEqual(saved.grooms, inserted.grooms)
        let file = try StudioDelivery.export(saved, bodyID: made.bodyID)
        XCTAssertTrue(file.report.contains("Attached strands"))
        XCTAssertTrue(file.report.contains("Portrait textures"))
        let delivered = try GLBImporter.importGLB(data: file.data).snapshot
        XCTAssertTrue(delivered.grooms.isEmpty)
        let cap = try XCTUnwrap(delivered.objects.values.first { $0.name == saved.objects[hair]?.name }?.kind.meshData)
        XCTAssertNotNil(cap.skinBinding)
        let color = try XCTUnwrap(cap.materialSlots.compactMap { $0.flatMap { delivered.materials[$0] } }.first)
        XCTAssertEqual(color.baseColorFactor.w, 1)
        XCTAssertTrue(delivered.images.values.contains { $0.sha256 == image.sha256 })
        XCTAssertEqual(delivered.clips.count, saved.clips.count)
        XCTAssertEqual(saved.semanticHash(), inserted.semanticHash())
    }

    func testColdTheoPreviewOnWorker() async throws {
        // Studio builds the standing figure and its performance on a cooperative
        // worker. A synchronous XCTest on the main thread hides Debug stack overflows.
        let frame = try await Task.detached {
            var model = StudioCharacter.Preview()
            var recipe = StudioCharacter(.theo)
            recipe.motion = .jump
            return try model.prepare(recipe, animated: true)
        }.value
        XCTAssertNotNil(frame.clipID)
        XCTAssertNotNil(frame.scene.skeletons[frame.skeletonID])
        XCTAssertNotNil(frame.scene.objects[frame.bodyID]?.kind.meshData)
    }

    func testPortraitFibersStayOnTheFittedCut() throws {
        var model = StudioCharacter.Preview()
        var recipe = StudioCharacter(.theo)
        recipe.motion = .jump
        for cut in [HairStyle.Cut.short, .swept, .curly] {
            recipe.cut = cut
            let frame = try model.prepare(recipe, animated: true)
            let hair = try XCTUnwrap(frame.scene.hair(on: frame.bodyID).first)
            let data = try XCTUnwrap(frame.scene.objects[hair]?.kind.meshData)
            let original = try XCTUnwrap(frame.scene.meshes[data.meshID])
            let portrait = try frame.withPortraitMaterials().scene
            let locks = try XCTUnwrap(portrait.meshes[data.meshID])
            defer { withExtendedLifetime((original, locks)) {} }
            try checkPortraitObjects(portrait, frame.scene)
            XCTAssertEqual(portrait.clips, frame.scene.clips)
            XCTAssertEqual(portrait.skeletons, frame.scene.skeletons)
            XCTAssertEqual(locks.vertices.map(\.id), original.vertices.map(\.id))
            XCTAssertNil(frame.scene.grooms[hair])
            let material = try XCTUnwrap(data.materialSlots.first ?? nil)
            let finish = try XCTUnwrap(portrait.materials[material])
            XCTAssertEqual(finish.roughnessFactor, frame.scene.materials[material]?.roughnessFactor)
            XCTAssertEqual(finish, frame.scene.materials[material])
            let groom = try XCTUnwrap(portrait.grooms[hair])
            XCTAssertEqual(groom, try frame.portraitScene().grooms[hair])
            XCTAssertGreaterThan(groom.guides.count, 1200)
            XCTAssertLessThanOrEqual(groom.segmentCount, LiveHair.pieces)
            let packet = SceneEvaluator().evaluate(snapshot: portrait, frame: 9, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors)
            XCTAssertTrue(packet.instanceBatches.contains { $0.prototype.objectID == hair })
            let key = try XCTUnwrap(packet.instances.first { $0.objectID == hair }?.contentKey)
            let moving = try XCTUnwrap(packet.meshes[key]?.meshHandle)
            XCTAssertEqual(try groom.deformed(on: moving).count, groom.guides.count * (groom.children + 1))
        }
    }

    func testPortraitIsAReversibleViewOfTheSamePerformance() throws {
        var model = StudioCharacter.Preview()
        var recipe = StudioCharacter(.theo)
        recipe.motion = .wave
        for animated in [false, true] {
            // The dynamics path retains a response across requests. Without dynamics
            // a new prepare can allocate fresh animation IDs for the same motion.
            if animated { recipe.breastDynamics = .init() }
            let frame = try model.prepare(recipe, animated: animated)
            let source = frame.scene
            let before = source.semanticHash()
            let portrait = try frame.portraitScene()
            try checkPortraitObjects(portrait, source)
            XCTAssertEqual(portrait.clips, source.clips)
            XCTAssertEqual(portrait.skeletons, source.skeletons)
            let body = try XCTUnwrap(source.objects[frame.bodyID])
            let meshID = try XCTUnwrap(body.kind.meshData?.meshID)
            let mesh = try XCTUnwrap(source.meshes[meshID])
            let enhanced = try XCTUnwrap(portrait.meshes[meshID])
            defer { withExtendedLifetime((mesh, enhanced)) {} }
            let eyes = try XCTUnwrap(portrait.materials.values.first { $0.name == body.name + " Eyes" })
            let skin = try XCTUnwrap(portrait.materials.values.first { $0.name == body.name + " Skin" })
            XCTAssertNotNil(skin.skinProfile)
            let complexion = try XCTUnwrap(skin.baseColorTexture)
            let normal = try XCTUnwrap(skin.normalTexture)
            XCTAssertNotNil(portrait.images[complexion.imageID])
            XCTAssertNotNil(portrait.images[normal.imageID])
            let map = try XCTUnwrap(complexion.uvLayerID)
            XCTAssertEqual(normal.uvLayerID, map)
            let moisture = try XCTUnwrap(skin.metallicRoughnessTexture)
            XCTAssertEqual(moisture.uvLayerID, map)
            XCTAssertNotNil(portrait.images[moisture.imageID])
            let whites = try XCTUnwrap(portrait.materials.values.first { $0.name == body.name + " Eye Whites" })
            let tint = try XCTUnwrap(whites.baseColorTexture)
            XCTAssertEqual(tint.uvLayerID, map)
            XCTAssertNotNil(portrait.images[tint.imageID])
            XCTAssertNil(portrait.grooms[frame.bodyID])
            XCTAssertNotEqual(map, mesh.renderUVLayerID)
            XCTAssertEqual(mesh.renderUVLayerID, enhanced.renderUVLayerID)
            XCTAssertEqual(mesh.activeUVLayerID, enhanced.activeUVLayerID)
            XCTAssertEqual(enhanced.uvCoordinates(layerID: map)?.count, enhanced.corners.count)
            XCTAssertNil(source.materials[skin.id]?.baseColorTexture)
            XCTAssertNil(source.materials[eyes.id]?.baseColorTexture)
            XCTAssertNotNil(eyes.baseColorTexture.flatMap { portrait.images[$0.imageID] })
            XCTAssertEqual(eyes.baseColorFactor, source.materials[eyes.id]?.baseColorFactor)
            let slots = try XCTUnwrap(body.kind.meshData?.materialSlots)
            let iris = try XCTUnwrap(slots.firstIndex(of: eyes.id))
            var mapped = 0
            for face in mesh.faces {
                for j in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                    let a = mesh.corners[Int(j)], b = enhanced.corners[Int(j)]
                    XCTAssertEqual(a.vertexID, b.vertexID)
                    if face.materialSlot == iris {
                        XCTAssertTrue((0...1).contains(b.uv.x) && (0...1).contains(b.uv.y))
                        if a.uv.x != b.uv.x || a.uv.y != b.uv.y { mapped += 1 }
                    } else {
                        XCTAssertEqual(a.uv.x, b.uv.x)
                        XCTAssertEqual(a.uv.y, b.uv.y)
                    }
                }
            }
            XCTAssertGreaterThan(mapped, 0)
            XCTAssertEqual(before, frame.scene.semanticHash())
            XCTAssertEqual(before, try model.prepare(recipe, animated: animated).scene.semanticHash())
        }
        let illustrated = try model.prepare(StudioCharacter(.aya), animated: false)
        let original = illustrated.scene.semanticHash()
        XCTAssertThrowsError(try illustrated.portraitScene())
        XCTAssertEqual(original, illustrated.scene.semanticHash())
    }

    func testAutomaticBlinkMatchesReopenedDraftAndDeliveredWave() throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .wave
        draft.wearsHair = false
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.fittings.leftHand = .fist
        var preview = StudioCharacter.Preview(), fresh = StudioCharacter.Preview()
        let approved = try preview.prepare(draft, animated: true)
        let expected = try studioLids(approved.scene, clipID: approved.clipID)
        XCTAssertEqual(expected.count, 81)
        XCTAssertTrue(expected.contains([1, 1]))
        XCTAssertEqual(expected.first, .zero)
        XCTAssertEqual(expected.last, .zero)

        let bytes = try draft.encoded()
        let reopened = try StudioCharacter.read(bytes)
        let other = try fresh.prepare(reopened, animated: true)
        XCTAssertNotEqual(approved.bodyID, other.bodyID)
        XCTAssertEqual(try studioLids(other.scene, clipID: other.clipID), expected)
        let made = try reopened.make()
        XCTAssertNotEqual(approved.bodyID, made.bodyID)
        XCTAssertEqual(try studioLids(made.scene, clipID: made.clipID), expected)
        let output = try StudioDelivery.export(made.scene, bodyID: made.bodyID)
        let copy = try GLBImporter.importGLB(data: output.data).snapshot
        let wave = try XCTUnwrap(copy.clips.values.first { $0.name.hasSuffix(" Wave") })
        let delivered = try studioLids(copy, clipID: wave.id)
        XCTAssertEqual(delivered.count, expected.count)
        for (a, b) in zip(delivered, expected) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-6)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
        }
        XCTAssertEqual(try reopened.encoded(), bytes)
    }

    func testIndependentKeysUseBaseAndProjectOntoEachMotion() throws {
        var d = StudioCharacter(.theo)
        d.gaze = 0.2
        d[.squint, left: false] = 0.34
        d.motion = .wave
        let original = try d.encoded()
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("eyeTracks"))
        let high = StudioCharacter.EyeCue(gaze: [0.6,1], squint: 0.8)
        let low = StudioCharacter.EyeCue(gaze: [-0.4,-1], squint: 0.2)
        try d.editEye(.add(high), left: true, frame: 9, last: 72)
        try d.editEye(.add(low), left: true, frame: 21, last: 72)
        XCTAssertTrue(d.eyeKeys(left: false, last: 72).isEmpty)
        let mid = d.eyeSample(left: true, frame: 15, last: 72)
        XCTAssertEqual(mid.gaze.x, 0.1, accuracy: 1e-12)
        XCTAssertEqual(mid.gaze.y, 0)
        XCTAssertEqual(mid.squint, 0.5, accuracy: 1e-12)
        for frame in [0,72] {
            XCTAssertEqual(d.eyeSample(left: true, frame: frame, last: 72), d.baseEye(left: true))
        }
        try d.editEye(.add(low), left: false, frame: 15, last: 72)
        XCTAssertEqual(d.eyeKeys(left: true, last: 144).map(\.frame), [18,42])
        XCTAssertEqual(d.eyeSample(left: true, frame: 15, last: 72), mid)
        let saved = try d.encoded()
        XCTAssertThrowsError(try d.editEye(.replace(frame: 9, with: high), left: true, frame: 21, last: 72))
        XCTAssertThrowsError(try d.editEye(.add(.init(gaze: [.nan,0])), left: false, frame: 13, last: 72))
        XCTAssertThrowsError(try d.editEye(.add(.init(squint: -0.1)), left: false, frame: 13, last: 72))
        XCTAssertEqual(try d.encoded(), saved)
        d.motion = .idle
        XCTAssertTrue(d.eyeKeys(left: true, last: 71).isEmpty)
        try d.editEye(.add(low), left: true, frame: 0, last: 71)
        try d.editEye(.add(high), left: true, frame: 36, last: 71)
        XCTAssertEqual(d.eyeSample(left: true, frame: 72, last: 71), low)
        XCTAssertEqual(d.eyeSample(left: true, frame: 54, last: 71).squint, 0.5, accuracy: 1e-10)
        try d.editEye(.clear, left: true, frame: 36, last: 71)
        d.motion = .wave
        XCTAssertEqual(try d.encoded(), saved)
        try d.editEye(.clear, left: true, frame: 0, last: 72)
        try d.editEye(.delete, left: false, frame: 15, last: 72)
        XCTAssertEqual(try d.encoded(), original)
    }

    func testAutoBlinkAndLoopKeepTheStaticEye() throws {
        var recipe = StudioCharacter(.theo)
        recipe.autoBlink = true
        recipe.motion = .idle
        recipe.look([-0.3,0.4])
        recipe[.squint, left: true] = 0.3
        recipe[.squint, left: false] = 0.2
        var cache = StudioCharacter.Preview()
        let before = try cache.prepare(recipe, animated: true)
        let idle = try XCTUnwrap(before.clipID.flatMap { before.scene.clips[$0] })
        let end = try XCTUnwrap(idle.terminalKeyFrame)
        try recipe.editEye(.add(.init(gaze: [-1,0.8], squint: 0.98)), left: true, frame: 0, last: idle.endFrame)
        try recipe.editEye(.add(.init(gaze: [1,-1], squint: 0.9)), left: true, frame: end/2, last: idle.endFrame)
        let after = try cache.prepare(recipe, animated: true)
        XCTAssertEqual(after.bodyID, before.bodyID)
        let data = try XCTUnwrap(after.scene.objects[after.bodyID]?.kind.meshData)
        let a = try XCTUnwrap(before.scene.objects[before.bodyID]?.kind.meshData)
        let lid = try XCTUnwrap(a.shapeKeys.first { $0.name == "eyeBlinkLeft" })
        XCTAssertEqual(data.shapeKeys.count, a.shapeKeys.count + 4)
        let squint = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeSquintLeft" })
        var peak = 0.0
        var samples = [[Double]]()
        for frame in 0...end {
            let p = AnimationEvaluator.evaluate(snapshot: before.scene, clipID: idle.id, frame: frame)
            let q = AnimationEvaluator.evaluate(snapshot: after.scene, clipID: idle.id, frame: frame)
            for key in a.shapeKeys where key.name.hasSuffix("Right") || key.name == "eyeBlinkLeft" {
                XCTAssertEqual(p.shapeKeyWeights[key.id] ?? key.weight, q.shapeKeyWeights[key.id] ?? key.weight, accuracy: 1e-6)
            }
            let closed = p.shapeKeyWeights[lid.id] ?? lid.weight
            peak = max(peak, closed)
            let amount = recipe.eyeSample(left: true, frame: frame, last: idle.endFrame).squint
            XCTAssertEqual(q.shapeKeyWeights[squint.id] ?? 0, amount * (1 - closed) + 0.3 * closed, accuracy: 1e-5)
            samples.append(data.shapeKeys.map { q.shapeKeyWeights[$0.id] ?? $0.weight })
        }
        XCTAssertEqual(peak, 1, accuracy: 1e-6)
        for (start, finish) in zip(samples[0], samples[end]) { XCTAssertEqual(start, finish, accuracy: 1e-6) }
    }

    func testTimedMeshMatchesDirectLookAtIntermediateAndClosedFrames() throws {
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            var recipe = StudioCharacter(preset)
            recipe.motion = .wave
            recipe.speed = 1.1
            recipe.autoBlink = false
            recipe.teeth = true
            recipe.look([0.55,-0.31])
            recipe.look([-0.25,0.20], left: false)
            recipe[.squint, left: true] = 0.35
            recipe[.squint, left: false] = 0.17
            recipe.jaw = 0.18
            recipe.brows = 0.27
            recipe[.smile, left: false] = 0.6
            var cache = StudioCharacter.Preview()
            let baseMotion = try cache.prepare(recipe, animated: true)
            let last = try XCTUnwrap(baseMotion.clipID.flatMap { baseMotion.scene.clips[$0]?.endFrame })
            var closed = recipe.baseFacePose
            closed.lidL = 1; closed.lidR = 1
            try recipe.editFace(.add(recipe.baseFacePose), frame: 6, last: last)
            try recipe.editFace(.add(closed), frame: 15, last: last)
            try recipe.editFace(.add(recipe.baseFacePose), frame: 24, last: last)
            let base = recipe
            try recipe.editEye(.add(.init(gaze: [1,1], squint: 0.8)), left: true, frame: 6, last: last)
            try recipe.editEye(.add(.init(gaze: [-1,-1], squint: 1)), left: true, frame: 15, last: last)
            try recipe.editEye(.add(.init(gaze: [-0.6,0.42], squint: 0)), left: true, frame: 24, last: last)
            try recipe.editEye(.add(.init(gaze: [-1,1], squint: 0.1)), left: false, frame: 9, last: last)
            try recipe.editEye(.add(.init(gaze: [1,-1], squint: 0.9)), left: false, frame: 21, last: last)
            let saved = try StudioCharacter.read(recipe.encoded())
            XCTAssertEqual(recipe, saved)
            let empty = DocumentSnapshot.makeEmpty()
            let made = try saved.make(in: empty)
            let inserted = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
            let output = try StudioDelivery.export(inserted, bodyID: made.bodyID)
            let copy = try GLBImporter.importGLB(data: output.data).snapshot
            let moving = try cache.prepare(saved, animated: true)
            let neutral = try cache.prepare(base, animated: false)
            XCTAssertEqual(neutral.bodyID, moving.bodyID)
            let datum = try XCTUnwrap(neutral.scene.objects[neutral.bodyID]?.kind.meshData)
            let mesh = try XCTUnwrap(neutral.scene.meshes[datum.meshID])
            let affected = Set(datum.shapeKeys.filter { $0.name.hasPrefix("eye") }.flatMap { $0.vertexDeltas.keys })
            XCTAssertGreaterThan(affected.count, 100)
            var bind = [SIMD3<Float>: [UInt64]]()
            for vertex in mesh.vertices where affected.contains(vertex.id) {
                bind[SIMD3<Float>(SIMD3<Double>(pgVec3d: vertex.position)), default: []].append(vertex.id)
            }
            let frames = [0,6,9,12,14,15,16,18,21,24,41,last]
            var reference = [Int: [UInt64: SIMD3<Double>]]()
            // A separately posed static mesh is the oracle for the animated basis.
            for frame in frames {
                var direct = base
                let lids = saved.facePose(frame: frame, last: last)
                direct[.eyelid, left: true] = lids.lidL
                direct[.eyelid, left: false] = lids.lidR
                for left in [true, false] {
                    let eye = saved.eyeSample(left: left, frame: frame, last: last)
                    direct.look(eye.gaze, left: left)
                    direct[.squint, left: left] = eye.squint
                }
                let still = try cache.prepare(direct, animated: false)
                let data = try XCTUnwrap(still.scene.objects[still.bodyID]?.kind.meshData)
                let pose = AnimationEvaluator.evaluate(snapshot: still.scene, clipID: nil, frame: 0)
                let bent = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
                    shapeKeys: data.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: pose)
                var coords = [UInt64: SIMD3<Double>]()
                for v in bent.vertices where affected.contains(v.id) { coords[v.id] = SIMD3(pgVec3d: v.position) }
                reference[frame] = coords
            }
            for (stage, snapshot) in [("preview", moving.scene), ("inserted", inserted), ("GLB", copy)] {
                let data = try XCTUnwrap(snapshot.objects.values.compactMap { $0.kind.meshData }.first {
                    $0.shapeKeys.contains { $0.name == "eyeArcUpXLeft" }
                })
                let wave = try XCTUnwrap(snapshot.clips.values.first { $0.name.hasSuffix(" Wave") })
                XCTAssertEqual(wave.endFrame, last)
                let surface = try XCTUnwrap(snapshot.meshes[data.meshID])
                var map = [UInt64: [UInt64]]()
                for v in surface.vertices { map[v.id] = bind[SIMD3<Float>(SIMD3<Double>(pgVec3d: v.position))] }
                XCTAssertEqual(Set(map.values.flatMap { $0 }), affected)
                var worst = 0.0, count = 0
                for frame in frames {
                    let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: wave.id, frame: frame)
                    let bent = SkinningEvaluator.deformMesh(baseMesh: surface, meshWorldMatrix: matrix_identity_double4x4,
                        shapeKeys: data.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: pose)
                    for v in bent.vertices {
                        guard let ids = map[v.id] else { continue }
                        let p = SIMD3<Double>(pgVec3d: v.position)
                        let error = ids.map { simd_distance(p, reference[frame]![$0]!) }.min()!
                        worst = max(worst, error)
                        count += 1
                    }
                }
                print("EYE MESH \(preset) \(stage) \(frames.count) frames \(count) points max mm \(worst * 1000)")
                XCTAssertGreaterThanOrEqual(count, affected.count * frames.count)
                XCTAssertLessThan(worst, 1e-6, "\(preset) \(stage)")
            }
        }
    }
}

final class StudioPerformanceTests: XCTestCase {
    func testEditsRetimeWithoutCollisionsAndLegacyEncodingRoundTrips() throws {
        var draft = StudioCharacter()
        let original = try draft.encoded()
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("faceTracks"))
        draft = try StudioCharacter.read(original)
        let base = draft.baseFacePose
        var pose = base
        pose.lidL = 1
        try draft.editFace(.add(pose), frame: 11, last: 71)
        let one = try draft.encoded()
        XCTAssertThrowsError(try draft.editFace(.add(base), frame: 11, last: 71))
        XCTAssertThrowsError(try draft.editFace(.replace(base), frame: 10, last: 71))
        XCTAssertThrowsError(try draft.editFace(.delete, frame: 72, last: 71))
        pose.jaw = 1.1
        XCTAssertThrowsError(try draft.editFace(.replace(pose), frame: 11, last: 71))
        XCTAssertEqual(try draft.encoded(), one)
        let duplicate = String(decoding: one, as: UTF8.self).replacingOccurrences(of: "\"frame\" : 11", with: "\"frame\" : 110")
        XCTAssertThrowsError(try StudioCharacter.read(Data(duplicate.utf8)))
        try draft.editFace(.delete, frame: 11, last: 71)
        XCTAssertEqual(try draft.encoded(), original)
        for frame in [5, 42] { try draft.editFace(.add(base), frame: frame, last: 71) }
        let beforeRetime = try draft.encoded()
        var revised = base
        revised.lidR = 1
        try draft.editFace(.replace(revised), frame: 21, last: 35)
        draft = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(draft.faceKeys(last: 71).map(\.frame), [5, 42])
        try draft.editFace(.replace(base), frame: 21, last: 35)
        XCTAssertEqual(try draft.encoded(), beforeRetime)
        draft = try StudioCharacter.read(original)
        for frame in 61...68 {
            var face = base
            face.smileL = Double(frame - 60) / 10
            try draft.editFace(.add(face), frame: frame, last: 71)
        }
        XCTAssertThrowsError(try draft.editFace(.add(base), frame: 4, last: 71))
        let short = draft.faceKeys(last: 11)
        XCTAssertEqual(short.count, 8)
        XCTAssertEqual(Set(short.map(\.frame)).count, 8)
        XCTAssertEqual(short.map(\.pose), draft.faceKeys(last: 71).map(\.pose))
        let faceKeys = draft.faceKeys(last: 71)
        draft.motion = .wave
        XCTAssertTrue(draft.faceKeys(last: 71).isEmpty)
        try draft.editFace(.add(base), frame: 20, last: 72)
        draft = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(draft.keyedMotions, [.idle, .wave])
        draft.motion = .idle
        XCTAssertEqual(draft.faceKeys(last: 71), faceKeys)
        XCTAssertEqual(draft.baseFacePose, base)
    }

    func testEyePadsPreserveLegacyRecipesAndFacialPerformance() throws {
        for preset: StudioCharacter.Preset in [.theo, .mira] {
            var draft = StudioCharacter(preset)
            draft.gaze = -0.43
            draft.fittings.lookUp = 0.51
            draft.jaw = 0.3
            draft.brows = -0.7
            draft[.smile, left: false] = 0.58
            draft[.eyelid, left: true] = 0.26
            draft[.squint, left: false] = 0.29
            try draft.editFace(.add(draft.baseFacePose), frame: 17, last: 71)
            let legacy = try draft.encoded()
            XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("rightLook"))
            var saved = try StudioCharacter.read(legacy)
            XCTAssertEqual(saved.look(left: false), [-0.43, 0.51])
            saved.look([0.37,-0.21], left: true)
            XCTAssertEqual(saved.look(left: false), [-0.43, 0.51])
            XCTAssertEqual(saved.look(left: true), [0.37,-0.21])
            saved[.squint, left: true] = 1
            XCTAssertEqual(try StudioCharacter.read(saved.encoded()), saved)
            XCTAssertEqual(saved.baseFacePose, draft.baseFacePose)
            saved.resetEyes(left: true)
            XCTAssertEqual(saved[.squint, left: false], 0.29, accuracy: 1e-12)
            XCTAssertEqual(saved.look(left: false), [-0.43, 0.51])
            saved.resetEyes()
            draft.resetEyes()
            XCTAssertEqual(saved, draft)
            saved.look([1.01, 0], left: false)
            XCTAssertThrowsError(try saved.encoded())
        }
    }

    func testGazeAndSquintMoveRealVerticesAndRespectClosedLids() throws {
        for preset: StudioCharacter.Preset in [.theo, .mira] {
            var draft = StudioCharacter(preset)
            draft.autoBlink = false
            if preset == .theo {
                draft.face[.eyeWidth] = 0.8
                draft.face[.eyeHeight] = -0.55
                draft.face[.eyeTilt] = 0.5
                draft.face[.eyeSpacing] = -0.6
            }
            var preview = StudioCharacter.Preview()
            let plain = try preview.prepare(draft, animated: false)
            let data = try XCTUnwrap(plain.scene.objects[plain.bodyID]?.kind.meshData)
            let mesh = try XCTUnwrap(plain.scene.meshes[data.meshID])
            let corners = mesh.corners
            func vertices(_ part: CharacterBody.Part) throws -> Set<UInt64> {
                let slot = try XCTUnwrap(data.materialSlots.firstIndex { id in
                    id.flatMap { plain.scene.materials[$0] }?.name.hasSuffix(" " + part.title) == true
                })
                var ids = Set<UInt64>()
                for face in mesh.faces where Int(face.materialSlot) == slot {
                    for i in 0..<Int(face.cornerCount) { ids.insert(corners[Int(face.cornerStart) + i].vertexID) }
                }
                XCTAssertFalse(ids.isEmpty)
                return ids
            }
            let pupil = try vertices(.pupils), iris = try vertices(.eyes), white = try vertices(.eyeWhites)
            let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            func shaped(_ recipe: StudioCharacter) throws -> [UInt64: SIMD3<Double>] {
                let figure = try preview.prepare(recipe, animated: false)
                XCTAssertEqual(figure.bodyID, plain.bodyID)
                let current = try XCTUnwrap(figure.scene.objects[figure.bodyID]?.kind.meshData)
                let pose = AnimationEvaluator.evaluate(snapshot: figure.scene, clipID: nil, frame: 0)
                let bent = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
                    shapeKeys: current.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: pose)
                return Dictionary(uniqueKeysWithValues: bent.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            }
            let base = try shaped(draft)
            for left in [true, false] {
                let side = left ? "Left" : "Right"
                let blink = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeBlink" + side })
                let squint = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeSquint" + side })
                var closed = draft
                closed[.eyelid, left: left] = 1
                let limit = try shaped(closed)
                closed[.squint, left: left] = 1
                let both = try shaped(closed)
                closed[.eyelid, left: left] = 0
                let narrowed = try shaped(closed)
                let affected = Set(blink.vertexDeltas.keys).union(squint.vertexDeltas.keys)
                XCTAssertGreaterThan(affected.count, 10)
                let error = affected.map { simd_distance(both[$0]!, limit[$0]!) }.max()!
                XCTAssertLessThan(error, 1e-7, "A squint must not push the blink beyond closure.")
                let tighten = affected.map { simd_distance(narrowed[$0]!, base[$0]!) }.max()!
                XCTAssertGreaterThan(tighten, 0.001)
                closed[.eyelid, left: left] = 0.5
                let halfway = try shaped(closed)
                XCTAssertLessThan(affected.map { simd_distance(halfway[$0]!, (narrowed[$0]! + limit[$0]!) * 0.5) }.max()!, 1e-7)
                let own: (UInt64) -> Bool = { (points[$0]!.x > 0) == left }
                let cap = pupil.filter(own)
                let disc = iris.filter(own)
                for direction: SIMD2<Double> in [[1,1], [-1,-1], [0.42,-0.61], [0.7,0.42], [-0.5,0], [0,0.5]] {
                    var turn = draft
                    turn.look(direction, left: left)
                    let moved = try shaped(turn)
                    func center(_ ids: Set<UInt64>, _ values: [UInt64: SIMD3<Double>]) -> SIMD3<Double> {
                        ids.reduce(SIMD3<Double>.zero) { $0 + values[$1]! } / Double(ids.count)
                    }
                    let delta = center(cap, moved) - center(cap, base)
                    if direction.x != 0 { XCTAssertGreaterThan(delta.x * direction.x, 0.0003) }
                    if direction.y != 0 { XCTAssertGreaterThan(delta.y * direction.y, 0.0003) }
                    let opposite = pupil.union(iris).union(white).filter { !own($0) }
                    XCTAssertTrue(opposite.allSatisfy { moved[$0] == base[$0] })
                    let irisShift = center(disc, moved) - center(disc, base)
                    XCTAssertGreaterThan(simd_dot(delta, irisShift), 0)
                    if draft.face.style == .natural {
                        // The two seams are shared rings. Neither may tear,
                        // stretch excessively or turn over during diagonal gaze.
                        XCTAssertFalse(cap.isDisjoint(with: disc))
                        XCTAssertFalse(disc.isDisjoint(with: white))
                        let shell = cap.union(disc).union(white.filter(own))
                        var stretch = 0.0, worstTurn = 1.0
                        for face in mesh.faces {
                            let start = Int(face.cornerStart)
                            let a = corners[start].vertexID
                            if !shell.contains(a) { continue }
                            let b = corners[start + 1].vertexID, c = corners[start + 2].vertexID
                            func normal(_ vertices: [UInt64: SIMD3<Double>]) -> SIMD3<Double> {
                                simd_normalize(simd_cross(vertices[b]! - vertices[a]!, vertices[c]! - vertices[a]!))
                            }
                            worstTurn = min(worstTurn, simd_dot(normal(base), normal(moved)))
                            let ratio = simd_distance(moved[a]!, moved[b]!) / simd_distance(base[a]!, base[b]!)
                            stretch = max(stretch, abs(ratio - 1))
                        }
                        XCTAssertLessThan(stretch, 1e-6)
                        XCTAssertGreaterThan(worstTurn, 0.88)
                    } else {
                        // Reconstruct each drawn layer's neutral radius from
                        // opposing yaw endpoints and the up endpoint. A linear
                        // half turn shrinks it enough to bury the coloured iris.
                        func target(_ name: String) throws -> [UInt64: SIMD3<Double>] {
                            try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeLook" + name + side }).vertexDeltas
                        }
                        let right = try target(left ? "Out" : "In"), reverse = try target(left ? "In" : "Out")
                        let up = try target("Up")
                        var depthError = 0.0
                        for id in cap.union(disc) {
                            let difference = try XCTUnwrap(right[id]) - XCTUnwrap(reverse[id])
                            let x = -difference.z / (2 * sin(0.26)), z = difference.x / (2 * sin(0.26))
                            let y = try ((cos(0.10) - 1) * z - XCTUnwrap(up[id]).z) / sin(0.10)
                            let neutral = SIMD3<Double>(x, y, z)
                            let aimed = neutral + (moved[id]! - base[id]!)
                            depthError = max(depthError, abs(simd_length(neutral) - simd_length(aimed)))
                        }
                        XCTAssertLessThan(depthError, 1e-7)
                        print("EYES drawn \(side) maximum radius error mm \(depthError * 1000)")
                        // The illustrated pupil is a second disc on the iris.
                        let gap = simd_distance(center(cap, base), center(disc, base))
                        XCTAssertEqual(simd_distance(center(cap, moved), center(disc, moved)), gap, accuracy: 0.00008)
                        XCTAssertTrue(white.allSatisfy { moved[$0] == base[$0] })
                    }
                    print("EYES \(preset) \(side) gaze \(direction) pupil mm \(delta * 1000) squint mm \(tighten * 1000) closed error mm \(error * 1000)")
                }
            }
            let reset = try shaped(draft)
            XCTAssertEqual(reset, base)
        }
    }

    func testIndependentEyesSurviveWaveInsertionAndGLB() throws {
        for preset: StudioCharacter.Preset in [.theo, .mira] {
            var draft = StudioCharacter(preset)
            draft.motion = .wave
            draft.speed = 1.1
            draft.teeth = true
            draft.autoBlink = true
            draft.look([0.68,0.37], left: true)
            draft.look([-0.52,-0.27], left: false)
            draft[.squint, left: true] = 0.86
            draft[.squint, left: false] = 0.21
            var pose = draft.baseFacePose
            try draft.editFace(.add(pose), frame: 7, last: 72)
            pose.lidL = 1; pose.lidR = 0.75; pose.jaw = 0.68
            pose.smileL = 0.75; pose.smileR = 0.3; pose.browL = -0.5; pose.browR = 0.4
            try draft.editFace(.add(pose), frame: 19, last: 72)
            try draft.editFace(.add(draft.baseFacePose), frame: 31, last: 72)
            let value = try StudioCharacter.read(draft.encoded())
            let scene = DocumentSnapshot.makeEmpty()
            let made = try value.make(in: scene)
            let inserted = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
            let output = try StudioDelivery.export(inserted, bodyID: made.bodyID)
            let reopened = try GLBImporter.importGLB(data: output.data).snapshot
            var preview = StudioCharacter.Preview()
            let animated = try preview.prepare(value, animated: true)
            for snapshot in [animated.scene, inserted, reopened] {
                let mesh = try XCTUnwrap(snapshot.objects.values.compactMap { $0.kind.meshData }.first {
                    $0.shapeKeys.contains { $0.name == "eyeLookUpLeft" }
                })
                XCTAssertNotNil(mesh.skinBinding)
                let wave = try XCTUnwrap(snapshot.clips.values.first { $0.name.hasSuffix(" Wave") })
                let keys = Dictionary(uniqueKeysWithValues: mesh.shapeKeys.map { ($0.name, $0) })
                for frame in 0...wave.endFrame {
                    let live = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: wave.id, frame: frame)
                    let expression = value.facePose(frame: frame, last: wave.endFrame)
                    let expected = ["eyeLookOutLeft": 0.68, "eyeLookOutRight": 0.52,
                                    "eyeLookInLeft": 0, "eyeLookInRight": 0,
                                    "eyeLookUpLeft": 0.37, "eyeLookDownRight": 0.27,
                                    "eyeLookDownLeft": 0, "eyeLookUpRight": 0,
                                    "eyeSquintLeft": 0.86, "eyeSquintRight": 0.21,
                                    "eyeBlinkLeft": expression.lidL, "eyeBlinkRight": expression.lidR,
                                    "mouthSmileLeft": expression.smileL, "mouthSmileRight": expression.smileR,
                                    "browDownLeft": -expression.browL, "browOuterUpRight": expression.browR,
                                    "jawOpen": expression.jaw]
                    for (name, amount) in expected {
                        let key = try XCTUnwrap(keys[name])
                        XCTAssertFalse(key.vertexDeltas.isEmpty)
                        XCTAssertEqual(live.shapeKeyWeights[key.id] ?? key.weight, amount, accuracy: 1e-5, "\(preset) \(name) F\(frame)")
                    }
                }
            }
        }
    }

    func testNaturalFacePreviewUpdatesOnSameMeshAndLoopsToFirstPose() throws {
        var draft = StudioCharacter(.theo)
        draft.teeth = true
        draft[.smile, left: true] = 0.3
        draft.brows = 0.4
        draft.jaw = 0.1
        var preview = StudioCharacter.Preview()
        let rest = try preview.prepare(draft, animated: false)
        var start = draft.baseFacePose
        start.smileL = 0.69
        start.lidL = 0.85
        try draft.editFace(.add(start), frame: 0, last: 71)
        try draft.editFace(.add(draft.baseFacePose), frame: 36, last: 71)
        let result = try preview.prepare(draft, animated: true)
        XCTAssertEqual(result.bodyID, rest.bodyID)
        let clip = try XCTUnwrap(result.clipID.flatMap { result.scene.clips[$0] })
        let end = try XCTUnwrap(clip.terminalKeyFrame)
        let data = try XCTUnwrap(result.scene.objects[result.bodyID]?.kind.meshData)
        let blink = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeBlinkLeft" })
        func amount(_ f: StudioCharacter.Preview.FrameSource, _ sample: Int) -> Double {
            let pose = AnimationEvaluator.evaluate(snapshot: f.scene, clipID: f.clipID, frame: sample)
            return pose.shapeKeyWeights[blink.id] ?? 0
        }
        XCTAssertEqual(amount(result, 0), 0.85, accuracy: 1e-6)
        XCTAssertEqual(amount(result, end), 0.85, accuracy: 1e-6)
        XCTAssertEqual(amount(result, 18), 0.425, accuracy: 1e-6)
        start.lidL = 0.5
        try draft.editFace(.replace(start), frame: 0, last: 71)
        let replaced = try preview.prepare(draft, animated: true)
        XCTAssertEqual(replaced.bodyID, rest.bodyID)
        XCTAssertEqual(amount(replaced, 18), 0.25, accuracy: 1e-6)
        XCTAssertEqual(amount(result, 18), 0.425, accuracy: 1e-6)
        XCTAssertEqual(amount(try preview.prepare(draft, animated: false), 0), 0)
        try draft.editFace(.delete, frame: 0, last: 71)
        try draft.editFace(.delete, frame: 36, last: 71)
        let cleared = try preview.prepare(draft, animated: true)
        XCTAssertTrue((0...end).contains { amount(cleared, $0) == 1 })
        XCTAssertEqual(amount(cleared, 0), 0)
    }

    func testFacialPerformanceAndEnamelThroughNativeAndReimportedWave() throws {
        var draft = StudioCharacter()
        draft.teeth = true
        draft.speed = 1.1
        draft.motion = .wave
        draft.fittings.leftHand = .point
        draft.fittings.rightHand = .fist
        draft.controls.left[.index, axis: 0] = 24
        draft.stance.joints.headTurn = -8
        var a = draft.baseFacePose, b = a
        a.smileL = 1; a.smileR = 0; a.browL = -0.4; a.browR = 0.3
        b.smileL = 0; b.smileR = 1; b.browL = 0.8; b.browR = -0.5
        b.lidL = 1; b.lidR = 0.8; b.jaw = 1
        try draft.editFace(.add(a), frame: 7, last: 72)
        try draft.editFace(.add(b), frame: 19, last: 72)
        try draft.editFace(.add(draft.baseFacePose), frame: 31, last: 72)
        let reopened = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(reopened, draft)
        var scene = DocumentSnapshot.makeEmpty()
        let prior = ClipID()
        scene.clips[prior] = AnimationClip(id: prior, name: "Existing", fps: 30, startFrame: 0, endFrame: 72)
        scene.renderSettings.activeClipID = prior
        var idleDraft = reopened, idlePreview = StudioCharacter.Preview()
        idleDraft.motion = .idle
        let reference = try idlePreview.prepare(idleDraft, animated: true)
        let idleLids = try studioLids(reference.scene, clipID: reference.clipID)
        let built = try reopened.make(in: scene)
        let native = try DocumentReducer.apply(command: built.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(native.renderSettings.activeClipID, prior)
        let companion = AnimationEvaluator.evaluate(snapshot: native, clipID: prior, frame: 13)
        let own = AnimationEvaluator.evaluate(snapshot: native, clipID: built.clipID, frame: 13)
        let originalKeys = try XCTUnwrap(native.objects[built.bodyID]?.kind.meshData?.shapeKeys)
        for key in originalKeys {
            XCTAssertEqual(companion.shapeKeyWeights[key.id] ?? key.weight, own.shapeKeyWeights[key.id] ?? key.weight,
                           accuracy: 1e-6, key.name)
        }
        let output = try StudioDelivery.export(native, bodyID: built.bodyID)
        XCTAssertTrue(output.report.contains("Facial animation is baked"))
        let copy = try GLBImporter.importGLB(data: output.data).snapshot
        for snapshot in [native, copy] {
            let data = try XCTUnwrap(snapshot.objects.values.compactMap { $0.kind.meshData }.first { !$0.shapeKeys.isEmpty })
            let mesh = try XCTUnwrap(snapshot.meshes[data.meshID])
            let binding = try XCTUnwrap(data.skinBinding)
            let rig = try XCTUnwrap(snapshot.skeletons[binding.skeletonID])
            let head = try XCTUnwrap(rig.joints.firstIndex { $0.name == "Head" })
            let jaw = try XCTUnwrap(data.shapeKeys.first { $0.name == "jawOpen" })
            let slot = try XCTUnwrap(data.materialSlots.firstIndex { slot in
                slot.flatMap { snapshot.materials[$0] }?.name.hasSuffix(" Teeth Enamel") == true
            })
            let corners = mesh.corners
            var enamel = Set<UInt64>()
            for face in mesh.faces where Int(face.materialSlot) == slot {
                for i in 0..<Int(face.cornerCount) { enamel.insert(corners[Int(face.cornerStart) + i].vertexID) }
            }
            let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            let lower = enamel.filter { (jaw.vertexDeltas[$0]?.y ?? 0) < -1e-8 }
            let upper = enamel.subtracting(lower)
            XCTAssertEqual(Set(lower.compactMap { points[$0] }).count, 1022)
            XCTAssertEqual(Set(upper.compactMap { points[$0] }).count, 1022)
            XCTAssertTrue(enamel.allSatisfy { abs((binding.vertexWeights[$0]?.total(of: UInt16(head)) ?? 0) - 1) < 1e-5 })
            let wave = try XCTUnwrap(snapshot.clips.values.first { $0.name.hasSuffix(" Wave") })
            XCTAssertEqual(wave.endFrame, 72)
            XCTAssertEqual(snapshot.clips.count, snapshot.clips[prior] == nil ? 3 : 4)
            // Suppressing the procedural blink for Wave must not freeze
            // Idle or leak any authored jaw or smile into Picture Pose.
            let lid = try XCTUnwrap(data.shapeKeys.first { $0.name == "eyeBlinkLeft" })
            let smile = try XCTUnwrap(data.shapeKeys.first { $0.name == "mouthSmileLeft" })
            for suffix in [" Idle", " Picture Pose"] {
                let clip = try XCTUnwrap(snapshot.clips.values.first { $0.name.hasSuffix(suffix) })
                var peak = 0.0
                for frame in clip.startFrame...clip.endFrame {
                    let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: frame)
                    let closed = suffix == " Idle" ? try XCTUnwrap(idleLids.indices.contains(frame) ? idleLids[frame].x : nil) : 0
                    XCTAssertEqual(pose.shapeKeyWeights[lid.id] ?? lid.weight, closed, accuracy: 1e-4)
                    XCTAssertEqual(pose.shapeKeyWeights[smile.id] ?? smile.weight, draft.baseFacePose.smileL, accuracy: 1e-4)
                    XCTAssertEqual(pose.shapeKeyWeights[jaw.id] ?? jaw.weight, draft.baseFacePose.jaw, accuracy: 1e-4)
                    peak = max(peak, closed)
                }
                if suffix == " Idle" { XCTAssertEqual(peak, 1, accuracy: 1e-4) }
            }
            for frame in wave.startFrame...wave.endFrame {
                let sample = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: wave.id, frame: frame)
                XCTAssertFalse(sample.hasErrors)
                let pose = sample.pose
                let f = draft.facePose(frame: frame, last: wave.endFrame)
                let values: [(String, Double)] = [
                    ("mouthSmileLeft", f.smileL), ("mouthSmileRight", f.smileR),
                    ("eyeBlinkLeft", f.lidL), ("eyeBlinkRight", f.lidR), ("jawOpen", f.jaw),
                    ("browOuterUpLeft", max(0, f.browL)), ("browOuterUpRight", max(0, f.browR)),
                    ("browDownLeft", max(0, -f.browL)), ("browDownRight", max(0, -f.browR)),
                    ("browInnerUp", max(0, min(f.browL, f.browR)))
                ]
                for (name, expected) in values {
                    let key = try XCTUnwrap(data.shapeKeys.first { $0.name == name })
                    XCTAssertEqual(pose.shapeKeyWeights[key.id] ?? key.weight, expected, accuracy: 1e-4, "\(name) at \(frame)")
                }
                if frame == 13 {
                    XCTAssertEqual(f.smileL, 0.5); XCTAssertEqual(f.smileR, 0.5)
                    XCTAssertEqual(f.lidL, 0.5); XCTAssertEqual(f.lidR, 0.4)
                    XCTAssertEqual(f.jaw, 0.5)
                }
                if [7, 13, 19, 25, 31].contains(frame) {
                    // Isolate jaw deformation from the animated head transform.
                    let bent = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
                        shapeKeys: data.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: pose)
                    var worst = 0.0
                    for v in bent.vertices where enamel.contains(v.id) {
                        let delta = lower.contains(v.id) ? jaw.vertexDeltas[v.id] ?? .zero : .zero
                        let expected = try XCTUnwrap(points[v.id]) + delta * f.jaw
                        worst = max(worst, simd_distance(expected, SIMD3(pgVec3d: v.position)))
                    }
                    XCTAssertLessThan(worst, 1e-5, "Tooth movement at \(frame)")
                }
            }
        }
    }
}

final class StudioMotionRefinementTests: XCTestCase {
    func testRefinementRequiresAnExistingFit() {
        XCTAssertThrowsError(try StudioCharacter().refineMotion())
    }

    func testShirtRefinement() throws { try check(.mira) }
    func testJacketRefinement() throws { try check(.theo) }

    private func check(_ preset: StudioCharacter.Preset) throws {
        let mira = preset == .mira
        var prior = StudioCharacter(preset)
        if let folder = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_REFINE_INPUT"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(preset.rawValue + "-refit.mpcharacter")
            prior = try StudioCharacter.read(Data(contentsOf: url))
        } else {
            // Reproduce the two cuts from the direct body shaping check.
            prior.motion = .wave
            prior.speed = 1.1
            prior.fittings.outerwear = mira ? .shirt : .jacket
            prior.fittings.ease = mira ? 0.23 : 0.36
            prior.fittings.sleeves = 0.8
            prior.fittings.shoulders = 0.7093333333333334
            prior.fittings.chest = mira ? 0.7991666666666667 : 0.4791666666666667
            prior.fittings.waist = mira ? -0.55 : -0.75
            prior.fittings.hips = 0.5833333333333334
            prior.controls.forearm = mira ? 0.9089655172413794 : 0.8689655172413794
            prior.controls.knee = mira ? 0.5573793103448276 : 0.5413793103448276
            prior.controls.upperArm = mira ? 1.143448275862069 : 1.103448275862069
            prior.stance.leftArm = 20
            prior.stance.rightArm = 20
            prior.stance.leftForearm = 17
            prior.stance.rightForearm = 17
            prior.fittings.leftHand = .point
            prior.fittings.rightHand = .fist
            prior.controls.left[.index, axis: 0] = 24
            prior.controls.right[.thumb, axis: 0] = 40
            prior.motionFit = try XCTUnwrap(prior.reviewMotion(limitMM: 14).fit)
        }
        let encoded = try prior.encoded()
        let review = try prior.refineMotion()
        XCTAssertEqual(try prior.encoded(), encoded)
        XCTAssertEqual(review.sourceFit, prior.motionFit)
        let a = review.before, b = review.after
        XCTAssertEqual(a.inside, mira ? 2219 : 1843)
        XCTAssertEqual(a.minimum, mira ? -21.125617 : -21.492024, accuracy: 0.001)
        let zone: StudioCharacter.Clearance.Region = mira ? .left : .right
        let hit = try XCTUnwrap(a.lowest(zone, trim: false))
        XCTAssertEqual(hit.frame, mira ? 25 : 50)
        XCTAssertEqual(hit.gap, a.minimum)
        XCTAssertEqual(a.frames, mira ? 73 : 74)
        XCTAssertEqual(a.betweenFrames, a.frames - 15)
        XCTAssertEqual(a.timeline.map(\.usedForFit), b.timeline.map(\.usedForFit))
        for scan in [a, b] {
            let other = scan.timeline.filter { !$0.usedForFit }
            XCTAssertEqual(other.count, scan.betweenFrames)
            XCTAssertEqual(other.reduce(0) { $0 + $1.inside }, scan.betweenInside)
            XCTAssertEqual(other.reduce(0) { $0 + $1.trimInside }, scan.betweenTrimInside)
            for frame in scan.timeline {
                XCTAssertEqual(frame.fabric.values.map(\.gap).min(), frame.minimum)
                XCTAssertEqual(frame.trim.values.map(\.gap).min(), frame.trimMinimum)
            }
            XCTAssertEqual(scan.bind?.inside, 0)
            XCTAssertEqual(scan.bind?.trimInside, 0)
        }
        let pose = try XCTUnwrap(b.standing)
        XCTAssertLessThanOrEqual(pose.inside, try XCTUnwrap(a.standing).inside)
        XCTAssertEqual(pose.trimInside, 0)
        XCTAssertGreaterThan(pose.minimum, try XCTUnwrap(a.standing).minimum)
        XCTAssertLessThan(b.inside, a.inside * 82 / 100)
        XCTAssertLessThan(b.betweenInside, a.betweenInside)
        XCTAssertGreaterThan(b.minimum, a.minimum)
        XCTAssertLessThan(b.trimInside, a.trimInside)
        XCTAssertGreaterThanOrEqual(b.trimMinimum + 0.01, a.trimMinimum)
        XCTAssertEqual(b.samples, a.samples)
        XCTAssertEqual(b.trimSamples, a.trimSamples)
        XCTAssertLessThan(review.averageMM, 2)
        XCTAssertLessThanOrEqual(review.largestMM, 14)
        var next = prior
        next.motionFit = try XCTUnwrap(review.fit)
        XCTAssertEqual(next.motionFit?.limitMM, prior.motionFit?.limitMM)
        let read = try StudioCharacter.read(next.encoded())
        XCTAssertEqual(read, next)
        let actual = try read.measureFit(allFrames: true)
        XCTAssertEqual(actual.inside, b.inside)
        XCTAssertEqual(actual.trimInside, b.trimInside)
        XCTAssertEqual(actual.minimum, b.minimum, accuracy: 0.00001)
        XCTAssertEqual(actual.trimMinimum, b.trimMinimum, accuracy: 0.00001)
    }
}

final class StudioLowerBodyTests: XCTestCase {
    typealias Cue = StudioCharacter.PoseCue
    typealias Region = StudioCharacter.PoseRegion
    typealias Frame = StudioCharacter.Preview.FrameSource
    typealias Matrices = [JointID: simd_double4x4]

    private func step(_ height: Double, forward: Double = 0, out: Double = 0) -> Cue {
        var c = Cue()
        c[.raise] = height; c[.stride] = forward; c[.outward] = out
        return c
    }

    private func tilt(_ pitch: Double, turn: Double = 0) -> Cue {
        var c = Cue()
        c[.pitch] = pitch; c[.toeOut] = turn
        return c
    }

    private func solved(_ scene: DocumentSnapshot, _ rig: SkeletonResource, _ clip: ClipID, _ frame: Int) throws -> Matrices {
        let sample = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, frame: frame)
        XCTAssertFalse(sample.hasErrors)
        let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: sample.pose)
        for constraint in rig.ikConstraints {
            for object in constraint.objectIDs { XCTAssertNotNil(objects[object]) }
        }
        let result = SkinningEvaluator.evaluateSkeleton(rig, pose: sample.pose, objectWorldMatrices: objects,
                                                        curves: scene.rigCurves, inOwnSpace: true)
        XCTAssertEqual(result.jointWorldMatrices.count, rig.joints.count)
        return result.jointWorldMatrices
    }

    private func at(_ source: Frame, _ f: Int) throws -> Matrices {
        try solved(source.scene, XCTUnwrap(source.scene.skeletons[source.skeletonID]), XCTUnwrap(source.clipID), f)
    }

    private func check(_ actual: simd_double4x4?, _ expected: simd_double4x4?, _ label: String,
                       accuracy: Double = 1e-7) throws {
        let a = try XCTUnwrap(actual), b = try XCTUnwrap(expected)
        for k in 0..<4 { XCTAssertLessThan(simd_distance(a[k], b[k]), accuracy, label) }
    }

    func testLowerTracksKeepUnitsRetimeAndRoundTripOldRecipe() throws {
        var d = StudioCharacter(.mira)
        d.motion = .wave
        var head = Cue()
        head[.turn] = -20
        try d.editPose(.add(head), region: .head, frame: 30, last: 72)
        let legacy = try d.encoded()
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("centimeters"))
        d = try StudioCharacter.read(legacy)
        try d.editPose(.add(step(18, forward: 12)), region: .leftLeg, frame: 20, last: 72)
        try d.editPose(.add(.init()), region: .leftLeg, frame: 40, last: 72)
        try d.editPose(.add(tilt(14)), region: .leftFoot, frame: 20, last: 72)
        let saved = d
        XCTAssertThrowsError(try d.editPose(.replace(frame: 20, with: step(10)), region: .leftLeg, frame: 40, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(tilt(20)), region: .rightLeg, frame: 8, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(step(-1)), region: .rightLeg, frame: 8, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(step(.nan)), region: .rightLeg, frame: 8, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(step(10)), region: .head, frame: 8, last: 72))
        XCTAssertEqual(saved, d)
        try d.editPose(.replace(frame: 20, with: step(22)), region: .leftLeg, frame: 30, last: 72)
        XCTAssertEqual(d.poseOffset(.leftLeg, frame: 35, last: 72)[.raise], 11)
        XCTAssertEqual(d.poseKeys(.leftFoot, last: 72).first?.frame, 20)
        XCTAssertTrue(d.poseKeys(.rightLeg, last: 72).isEmpty)
        XCTAssertEqual(try StudioCharacter.read(d.encoded()), d)
        for part in [Region.leftLeg, .leftFoot] { try d.editPose(.clear, region: part, frame: 0, last: 72) }
        XCTAssertEqual(try d.encoded(), legacy)
    }

    func testStandingFootPivotLegReachAndSourceRestoration() throws {
        var d = StudioCharacter(.theo), preview = StudioCharacter.Preview()
        d.motion = .idle
        let source = try preview.prepare(d, animated: true)
        let rig = try XCTUnwrap(source.scene.skeletons[source.skeletonID]), body = try HumanBones(rig)
        let clip = try XCTUnwrap(source.scene.clips[try XCTUnwrap(source.clipID)])
        let last = clip.endFrame, terminal = try XCTUnwrap(clip.terminalKeyFrame)
        let size = BodyMeasure(body, in: source.scene)
        let leg = body.right
        let rest = try XCTUnwrap(rig.restWorldMatrices()[leg.foot])
        var heel = rest.transformPoint(.zero) - body.forward * size.heel
        heel.y = size.floor
        let pivot = rest.inverse.transformPoint(heel)
        try d.editPose(.add(tilt(-20)), region: .rightFoot, frame: 0, last: last)
        try d.editPose(.add(Cue()), region: .rightFoot, frame: 12, last: last)
        let pitched = try preview.prepare(d, animated: true)
        let plain = try at(source, 0), posed = try at(pitched, 0)
        let x = try XCTUnwrap(plain[leg.foot]), y = try XCTUnwrap(posed[leg.foot])
        XCTAssertLessThan(simd_distance(x.transformPoint(pivot), y.transformPoint(pivot)), 1e-6)
        XCTAssertGreaterThan(y.columns.3.y - x.columns.3.y, 0.01)
        try check(try at(pitched, terminal)[leg.foot], y, "Idle closes at F0")
        try check(try at(pitched, 12)[leg.foot], try at(source, 12)[leg.foot], "Source anchor")
        try d.editPose(.add(step(0, forward: 25)), region: .rightLeg, frame: 12, last: last)
        try d.editPose(.add(step(2, forward: 30, out: 20)), region: .rightLeg, frame: 30, last: last)
        let limited = try preview.prepare(d, animated: true)
        XCTAssertTrue(try XCTUnwrap(limited.steps[false]?[12].limited))
        XCTAssertTrue(try XCTUnwrap(limited.steps[false]?[30].limited))
        try check(try at(limited, 12)[leg.foot], try at(source, 12)[leg.foot], "Do not slide a planted foot")
        let held = try at(limited, 30), original = try at(source, 30)
        for (a,b) in [(leg.thigh,leg.shin),(leg.shin,leg.foot)] {
            let length = simd_distance(try XCTUnwrap(held[a]).columns.3, try XCTUnwrap(held[b]).columns.3)
            XCTAssertEqual(length, simd_distance(try XCTUnwrap(original[a]).columns.3, try XCTUnwrap(original[b]).columns.3), accuracy: 1e-7)
        }
    }

    func testPlantedWalkAndAirborneLegThroughGLB() throws {
        for left in [true, false] {
            var d = StudioCharacter(left ? .mira : .theo), preview = StudioCharacter.Preview()
            d.motion = .walk
            let source = try preview.prepare(d, animated: true, inspectLegs: true)
            let rig = try XCTUnwrap(source.scene.skeletons[source.skeletonID]), body = try HumanBones(rig)
            let leg = body.side(isLeft: left)
            let clip = try XCTUnwrap(source.scene.clips[try XCTUnwrap(source.clipID)])
            let last = clip.endFrame, terminal = try XCTUnwrap(clip.terminalKeyFrame)
            let frames = try XCTUnwrap(source.steps[left])
            let swing = try XCTUnwrap(frames.lastIndex { $0.influence == 1 })
            let contact = left ? 0 : terminal / 2
            XCTAssertTrue(frames[contact].protected)
            XCTAssertGreaterThan(frames.filter(\.protected).count, last / 3)
            // Nonzero offsets span a stance, including the loop boundary.
            for f in Set([0, swing]) {
                try d.editPose(.add(step(12, forward: 7, out: 3)), region: left ? .leftLeg : .rightLeg, frame: f, last: last)
                try d.editPose(.add(tilt(-12, turn: 16)), region: left ? .leftFoot : .rightFoot, frame: f, last: last)
            }
            let posed = try preview.prepare(d, animated: true)
            let active = try XCTUnwrap(posed.scene.skeletons[posed.skeletonID])
            XCTAssertEqual(active.ikConstraints.map(\.weight), rig.ikConstraints.map(\.weight))
            XCTAssertEqual(active.ikConstraints.map(\.poleObjectID), rig.ikConstraints.map(\.poleObjectID))
            let built = try StudioCharacter.read(d.encoded()).make()
            let output = try StudioDelivery.export(built.scene, bodyID: built.bodyID)
            let copy = try GLBImporter.importGLB(data: output.data).snapshot
            let twin = try XCTUnwrap(copy.clips.values.first { $0.name.hasSuffix(" Walk") })
            let imported = try XCTUnwrap(copy.skeletons.values.first)
            XCTAssertEqual(twin.terminalKeyFrame, terminal)
            XCTAssertEqual(rig.joints.map(\.name), imported.joints.map(\.name))
            let moving = Set([leg.thigh, leg.shin, leg.foot, try XCTUnwrap(leg.toes)])
            var maxError = 0.0
            for f in 0...terminal {
                let before = try at(source, f), after = try at(posed, f)
                let glb = try solved(copy, imported, twin.id, f)
                let protected = frames[f % terminal].protected
                for (joint, other) in zip(rig.joints, imported.joints) {
                    let key = joint.id
                    if protected || !moving.contains(key) {
                        try check(after[key], before[key], "\(joint.name) F\(f)")
                    }
                    let a = try XCTUnwrap(after[key]), b = try XCTUnwrap(glb[other.id])
                    for k in 0...3 { maxError = max(maxError, simd_distance(a[k], b[k])) }
                }
                if f == swing {
                    let v = try XCTUnwrap(after[leg.foot]).columns.3 - XCTUnwrap(before[leg.foot]).columns.3
                    XCTAssertEqual(v.y, 0.12, accuracy: 1e-6)
                    XCTAssertEqual(v.x, left ? 0.03 : -0.03, accuracy: 1e-6)
                    XCTAssertEqual(v.z, 0.07, accuracy: 1e-6)
                }
            }
            XCTAssertLessThan(maxError, 1e-6)
            print("STUDIO WALK \(left ? "Mira" : "Theo") protected \(frames.filter(\.protected).count)/\(frames.count) full swing F\(swing) max GLB matrix column error \(maxError)")
        }
    }
}

final class StudioUpperBodyTests: XCTestCase {
    private typealias Region = StudioCharacter.PoseRegion
    private typealias Axis = StudioCharacter.PoseAxis

    private func cue(_ axis: Axis, _ degrees: Double) -> StudioCharacter.PoseCue {
        var value = StudioCharacter.PoseCue()
        value[axis] = degrees
        return value
    }

    private func wave() throws -> StudioCharacter {
        var d = StudioCharacter(.mira)
        d.motion = .wave
        d.speed = 1.1
        d.fittings.leftHand = .point
        d.fittings.rightHand = .fist
        d.controls.left[.index, axis: 0] = 24
        d.stance.joints.right.wristRoll = -12
        d.stance.joints.headTurn = -8
        var blink = d.baseFacePose
        blink.lidL = 1
        blink.smileR = 0.44
        try d.editFace(.add(blink), frame: 15, last: 72)
        var fingers = StudioCharacter.Fingers()
        fingers[.index, axis: 1] = 71
        try d.editHand(.add(.init(.point)), left: false, frame: 24, last: 72)
        try d.editHand(.add(.init(.point, fingers: fingers, only: .index)), left: false, frame: 36, last: 72)
        return d
    }

    private func author(_ d: inout StudioCharacter) throws {
        var wrist = cue(.roll, 34)
        wrist[.bend] = 22
        for frame in [12, 36, 48] {
            try d.editPose(.add(frame == 36 ? wrist : .init()), region: .rightWrist, frame: frame, last: 72)
        }
        for (frame, angle) in [(18, 39.0), (36, -39.0)] {
            try d.editPose(.add(cue(.turn, angle)), region: .head, frame: frame, last: 72)
        }
    }

    func testPoseRecipesRetimingBoundsAndSeparateMotions() throws {
        var d = try wave()
        let legacy = try d.encoded()
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("poseTracks"))
        d = try StudioCharacter.read(legacy)
        try author(&d)
        d = try StudioCharacter.read(d.encoded())
        let prior = d
        XCTAssertThrowsError(try d.editPose(.replace(frame: 36, with: .init()), region: .rightWrist, frame: 48, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(.init()), region: .head, frame: 18, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(cue(.elbow, 4)), region: .head, frame: 19, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(cue(.roll, 86)), region: .leftWrist, frame: 5, last: 72))
        XCTAssertThrowsError(try d.editPose(.add(cue(.nod, .nan)), region: .head, frame: 1, last: 72))
        XCTAssertThrowsError(try d.editPose(.delete, region: .head, frame: 73, last: 72))
        XCTAssertEqual(prior, d)
        let malformed = String(decoding: try d.encoded(), as: UTF8.self).replacingOccurrences(of: "wave.rightWrist", with: "wave.ankle")
        XCTAssertThrowsError(try StudioCharacter.read(Data(malformed.utf8)))
        try d.editPose(.replace(frame: 36, with: cue(.roll, 20)), region: .rightWrist, frame: 18, last: 72)
        XCTAssertEqual(d.poseKeys(.rightWrist, last: 36).map(\.frame), [6, 9, 24])
        XCTAssertEqual(d.poseKeys(.head, last: 72), prior.poseKeys(.head, last: 72))
        for f in 0..<5 { try d.editPose(.add(cue(.bend, 11)), region: .rightWrist, frame: f, last: 72) }
        XCTAssertThrowsError(try d.editPose(.add(.init()), region: .rightWrist, frame: 72, last: 72))
        XCTAssertEqual(Set(d.poseKeys(.rightWrist, last: 9).map(\.frame)).count, 8)
        d.motion = .idle
        XCTAssertTrue(d.poseKeys(.rightWrist, last: 66).isEmpty)
        try d.editPose(.add(cue(.lift, 12)), region: .leftArm, frame: 0, last: 66)
        XCTAssertEqual(d.keyedPoses, [.idle, .wave])
        try d.editPose(.delete, region: .leftArm, frame: 0, last: 66)
        d.motion = .wave
        for region in Region.allCases { try d.editPose(.clear, region: region, frame: 0, last: 72) }
        XCTAssertEqual(try d.encoded(), legacy)
    }

    func testOnlyWristAndHeadChainChangeAcrossWave() throws {
        var d = try wave()
        var preview = StudioCharacter.Preview()
        let plain = try preview.prepare(d, animated: true)
        try author(&d)
        let keyed = try preview.prepare(d, animated: true)
        let skel = try XCTUnwrap(plain.scene.skeletons[plain.skeletonID])
        let body = try HumanBones(skel)
        XCTAssertEqual(plain.skeletonID, keyed.skeletonID)
        XCTAssertEqual(keyed.scene.skeletons[skel.id], skel)
        let clip = try XCTUnwrap(plain.scene.clips[try XCTUnwrap(plain.clipID)])
        let hand = try XCTUnwrap(body.right.fullHand)
        let wrist = body.right.hand
        let rest = try XCTUnwrap(skel.restWorldMatrices()[wrist])
        let roll = rest.inverse.transformDirection(hand.axes.columns.0)
        let bend = rest.inverse.transformDirection(hand.axes.columns.2)
        let headChain = [body.head, try XCTUnwrap(body.neck)]
        let changed = Set(headChain + [wrist])
        XCTAssertEqual(clip.endFrame, 72)
        for f in 0...clip.endFrame {
            let a = AnimationEvaluator.evaluate(snapshot: plain.scene, clipID: clip.id, frame: f)
            let b = AnimationEvaluator.evaluate(snapshot: keyed.scene, clipID: clip.id, frame: f)
            XCTAssertEqual(a.jointTranslations, b.jointTranslations)
            XCTAssertEqual(a.jointScales, b.jointScales)
            XCTAssertEqual(a.shapeKeyWeights, b.shapeKeyWeights)
            XCTAssertEqual(a.jointRotations.filter { !changed.contains($0.key) }, b.jointRotations.filter { !changed.contains($0.key) })
            let t = max(0, min(Double(f - 12) / 24, Double(48 - f) / 12))
            let expected = try XCTUnwrap(a.jointRotations[wrist]) * Quatd(axis: roll, angleDegrees: -34 * t)
                * Quatd(axis: bend, angleDegrees: 22 * t)
            XCTAssertLessThan(try XCTUnwrap(b.jointRotations[wrist]).angularDistanceRadians(to: expected), 1e-6, "F\(f)")
            for joint in headChain {
                let angle = f <= 18 ? Double(f) / 18 : f < 36 ? 1 - Double(f - 18) / 9 : Double(f - 72) / 36
                let turn = try XCTUnwrap(a.jointRotations[joint]) * Quatd(axis: body.up, angleDegrees: angle * 19.5)
                XCTAssertLessThan(try XCTUnwrap(b.jointRotations[joint]).angularDistanceRadians(to: turn), 1e-6)
            }
        }
        let cleared = try preview.prepare(wave(), animated: true)
        XCTAssertEqual(cleared.skeletonID, plain.skeletonID)
        let after = AnimationEvaluator.evaluate(snapshot: cleared.scene, clipID: clip.id, frame: 36)
        let before = AnimationEvaluator.evaluate(snapshot: plain.scene, clipID: clip.id, frame: 36)
        XCTAssertEqual(after.jointRotations, before.jointRotations)
    }

    func testArmPlaneLimitsSpineAndIdleLoop() throws {
        var d = StudioCharacter(.theo)
        d.motion = .idle
        var preview = StudioCharacter.Preview()
        let raw = try preview.prepare(d, animated: true)
        let rig = try XCTUnwrap(raw.scene.skeletons[raw.skeletonID])
        let body = try HumanBones(rig)
        let clip = try XCTUnwrap(raw.scene.clips[try XCTUnwrap(raw.clipID)])
        let last = clip.endFrame, terminal = try XCTUnwrap(clip.terminalKeyFrame)
        var arm = cue(.lift, 24)
        arm[.swing] = 12
        arm[.elbow] = -45
        try d.editPose(.add(arm), region: .leftArm, frame: 0, last: last)
        try d.editPose(.add(cue(.elbow, 45)), region: .leftArm, frame: last / 2, last: last)
        try d.editPose(.add(cue(.turn, 28)), region: .spine, frame: 0, last: last)
        try d.editPose(.add(cue(.lean, 10)), region: .spine, frame: last, last: last)
        try d.editPose(.add(cue(.bend, -22)), region: .leftWrist, frame: 0, last: last)
        let changed = try preview.prepare(d, animated: true)
        let motion = try XCTUnwrap(changed.scene.clips[clip.id])
        let posedRig = try XCTUnwrap(changed.scene.skeletons[rig.id])
        XCTAssertEqual(rig.ikConstraints.map(\.id), posedRig.ikConstraints.map(\.id))
        XCTAssertEqual(rig.ikConstraints.map(\.weight), posedRig.ikConstraints.map(\.weight))
        XCTAssertEqual(rig.ikConstraints.map(\.chainLength), posedRig.ikConstraints.map(\.chainLength))
        XCTAssertEqual(rig.rigAuthoring, posedRig.rigAuthoring)
        XCTAssertEqual(motion.terminalKeyFrame, terminal)
        for bone in [body.left.upperArm, body.left.forearm, body.left.hand, body.chest, try XCTUnwrap(body.spine)] {
            let track = try XCTUnwrap(motion.tracks.first { $0.target == .jointRotation(rig.id, bone) })
            let zero = AnimationEvaluator.sampleQuaternion(track: track, at: clip.tick(atFrame: 0), defaultValue: .identity)
            let loop = AnimationEvaluator.sampleQuaternion(track: track, at: clip.tick(atFrame: terminal), defaultValue: .identity)
            let base = AnimationEvaluator.evaluate(snapshot: raw.scene, clipID: clip.id, frame: 0)
            XCTAssertLessThan(zero.angularDistanceRadians(to: loop), 1e-6)
            // Idle can omit a constant rotation. Evaluate the same local
            // fallback as skinning before measuring the authored change.
            let rest = try XCTUnwrap(rig.joints.first { $0.id == bone })
            let source = base.jointRotations[bone] ?? rig.poseOverrides[bone]?.rotation ?? rest.restLocalTransform.rotation
            XCTAssertGreaterThan(source.angularDistanceRadians(to: zero), 0.01, rest.name)
        }
        for f in [0, last / 2, last] {
            let a = AnimationEvaluator.evaluate(snapshot: raw.scene, clipID: clip.id, frame: f)
            let b = AnimationEvaluator.evaluate(snapshot: changed.scene, clipID: clip.id, frame: f)
            for joint in [body.right.upperArm, body.right.forearm, body.right.hand, body.left.thigh, body.right.thigh] {
                XCTAssertEqual(a.jointRotations[joint], b.jointRotations[joint])
            }
            let bones = [body.left.upperArm, body.left.forearm, body.left.hand]
            // Missing goal objects turn off IK in the evaluator. Check the
            // solved world with the animated targets and poles present.
            var worlds = [[JointID: simd_double4x4]]()
            for (scene, skeleton, pose) in [(raw.scene, rig, a), (changed.scene, posedRig, b)] {
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                for c in skeleton.ikConstraints {
                    if let target = c.targetObjectID { XCTAssertNotNil(objects[target]) }
                    if let pole = c.poleObjectID { XCTAssertNotNil(objects[pole]) }
                }
                let solved = SkinningEvaluator.evaluateSkeleton(skeleton, pose: pose, objectWorldMatrices: objects, inOwnSpace: true)
                worlds.append(solved.jointWorldMatrices)
            }
            let points = try worlds.map { world in try bones.map { try XCTUnwrap(world[$0]).transformPoint(.zero) } }
            let intended = PoseDrag.locals(of: posedRig, pose: b)
            for id in bones + [body.right.upperArm, body.right.forearm, body.right.hand] {
                let joint = try XCTUnwrap(rig.joints.first { $0.id == id })
                let parent = try XCTUnwrap(worlds[1][try XCTUnwrap(joint.parentJointID)])
                let local = try parent.inverse * XCTUnwrap(worlds[1][id])
                let wanted = try XCTUnwrap(intended[id]).matrix
                for axis in 0...3 {
                    XCTAssertLessThan(simd_distance(local[axis], wanted[axis]), 1e-6, "\(joint.name) at F\(f)")
                }
            }
            if f == 0 { XCTAssertGreaterThan(simd_distance(points[0][2], points[1][2]), 0.05) }
            func flex(_ p: [SIMD3<Double>]) -> Double {
                let u = simd_normalize(p[1] - p[0]), v = simd_normalize(p[2] - p[1])
                return atan2(simd_length(simd_cross(u, v)), simd_dot(u, v)) * 180 / .pi
            }
            for i in 0..<2 {
                XCTAssertEqual(simd_distance(points[0][i], points[0][i+1]), simd_distance(points[1][i], points[1][i+1]), accuracy: 1e-6)
            }
            let angle = flex(points[0]) + d.poseOffset(.leftArm, frame: f, last: last)[.elbow]
            XCTAssertEqual(flex(points[1]), min(150, max(0, angle)), accuracy: 1e-5)
        }
    }

    func testKeyedWristHeadAndFingerInInsertedAndReopenedGLB() throws {
        var d = try wave()
        try author(&d)
        d.motion = .idle
        try d.editPose(.add(cue(.lift, 24)), region: .leftArm, frame: 0, last: 65)
        try d.editPose(.add(cue(.turn, -15)), region: .spine, frame: 20, last: 65)
        d.motion = .wave
        var scene = DocumentSnapshot.makeEmpty()
        let previous = ClipID()
        scene.clips[previous] = AnimationClip(id: previous, name: "Existing", fps: 30, startFrame: 0, endFrame: 72)
        scene.renderSettings.activeClipID = previous
        let built = try StudioCharacter.read(d.encoded()).make(in: scene)
        let native = try DocumentReducer.apply(command: built.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(native.clips[previous], scene.clips[previous])
        XCTAssertEqual(native.renderSettings.activeClipID, previous)
        let output = try StudioDelivery.export(native, bodyID: built.bodyID)
        let copy = try GLBImporter.importGLB(data: output.data).snapshot
        XCTAssertEqual(copy.clips.count, 3)
        let rig = try XCTUnwrap(native.skeletons[built.skeletonID])
        let imported = try XCTUnwrap(copy.skeletons.values.first)
        let bones = try HumanBones(rig)
        let index = try XCTUnwrap(bones.right.fullHand).digits[1][1]
        for name in [" Wave", " Idle", " Picture Pose"] {
            let wave = try XCTUnwrap(native.clips.values.first { $0.name.hasSuffix(name) })
            let twin = try XCTUnwrap(copy.clips.values.first { $0.name == wave.name })
            XCTAssertEqual(wave.endFrame, twin.endFrame)
            XCTAssertEqual(wave.terminalKeyFrame, twin.terminalKeyFrame)
            for frame in Set([0, min(18, wave.endFrame), min(24, wave.endFrame), min(36, wave.endFrame), wave.endFrame]) {
                let a = AnimationEvaluator.evaluate(snapshot: native, clipID: wave.id, frame: frame)
                let b = AnimationEvaluator.evaluate(snapshot: copy, clipID: twin.id, frame: frame)
                for id in [bones.left.hand, bones.right.hand, bones.head, index] {
                    let joint = try XCTUnwrap(rig.joints.first { $0.id == id })
                    let found = try XCTUnwrap(imported.joints.first { $0.name == joint.name })
                    let source = a.jointRotations[id] ?? rig.poseOverrides[id]?.rotation ?? joint.restLocalTransform.rotation
                    let actual = b.jointRotations[found.id] ?? imported.poseOverrides[found.id]?.rotation ?? found.restLocalTransform.rotation
                    XCTAssertLessThan(source.angularDistanceRadians(to: actual), 1e-5, "\(name) · \(frame) · \(joint.name)")
                }
            }
        }
    }
}

final class StudioHandAnimationTests: XCTestCase {
    func testStandingKnuckleThenScopedMiddleBendOnEitherSideOfWave() throws {
        for left in [true, false] {
            var d = StudioCharacter(left ? .mira : .theo)
            d.motion = .wave
            d.fittings.leftHand = left ? .fist : .point
            d.fittings.rightHand = left ? .point : .fist
            d.controls.left[.ring, axis: 2] = 42
            d.controls.right[.little, axis: 1] = 63
            try d.editHand(.add(.init(.open, only: .thumb)), left: !left, frame: 24, last: 72)
            var preview = StudioCharacter.Preview()
            let original = try preview.prepare(d, animated: false)
            let rig = try XCTUnwrap(original.scene.skeletons[original.skeletonID])
            let body = try HumanBones(rig)
            let hand = try XCTUnwrap(body.side(isLeft: left).fullHand)
            let index = hand.digits[HandModel.Finger.index.rawValue]
            if left { d.controls.left[.index, axis: 0] = 8 }
            else { d.controls.right[.index, axis: 0] = 8 }
            let standing = try preview.prepare(try StudioCharacter.read(d.encoded()), animated: false)
            let bent = try XCTUnwrap(standing.scene.skeletons[rig.id])
            XCTAssertEqual(rig.joints.filter { rig.poseOverrides[$0.id] != bent.poseOverrides[$0.id] }.map(\.id), [index[0]])

            let base = try preview.prepare(d, animated: true)
            let last = try XCTUnwrap(base.scene.clips[try XCTUnwrap(base.clipID)]?.endFrame)
            XCTAssertGreaterThan(last, 36)
            var fingers = left ? d.controls.left : d.controls.right
            fingers[.index, axis: 1] = 12
            try d.editHand(.add(.init(.fist, fingers: fingers, only: .index)), left: left, frame: 36, last: last)
            let keyed = try preview.prepare(try StudioCharacter.read(d.encoded()), animated: true)
            let other = try XCTUnwrap(body.side(isLeft: !left).fullHand)
            let joints = (hand.digits + other.digits).flatMap { $0 }
            XCTAssertEqual(joints.count, 30)
            XCTAssertEqual(keyed.scene.clips[try XCTUnwrap(keyed.clipID)]?.endFrame, last)
            for frame in 0...last {
                let a = AnimationEvaluator.evaluate(snapshot: base.scene, clipID: base.clipID, frame: frame)
                let b = AnimationEvaluator.evaluate(snapshot: keyed.scene, clipID: keyed.clipID, frame: frame)
                for joint in joints {
                    let before = try XCTUnwrap(a.jointRotations[joint] ?? bent.poseOverrides[joint]?.rotation)
                    let after = try XCTUnwrap(b.jointRotations[joint] ?? bent.poseOverrides[joint]?.rotation)
                    let mix = frame <= 36 ? Double(frame) / 36 : Double(last - frame) / Double(last - 36)
                    let expected = joint == index[1] ? 96 * mix : 0
                    XCTAssertEqual(after.angularDistanceRadians(to: before) * 180 / .pi, expected, accuracy: 0.00001,
                                   "\(left ? "L" : "R") F\(frame) \(joint)")
                }
            }
        }
    }

    func testSparseHandRecipesRetimingLimitsAndClipIsolation() throws {
        var d = StudioCharacter(.mira)
        d.motion = .wave
        d.fittings.leftHand = .point
        d.controls.left[.index, axis: 0] = 24
        try d.editFace(.add(d.baseFacePose), frame: 11, last: 72)
        let old = try d.encoded()
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("handTracks"))
        d = try StudioCharacter.read(old)
        try d.editHand(.add(.init(.fist)), left: true, frame: 0, last: 72)
        try d.editHand(.add(.init(.open)), left: true, frame: 23, last: 72)
        try d.editHand(.add(.init(.point)), left: false, frame: 23, last: 72)
        let original = d
        var invalid = StudioCharacter.Fingers()
        invalid[.thumb, axis: 0] = 1024
        for cue in [StudioCharacter.HandCue(.hip), .init(.point, fingers: invalid), .init(nil, fingers: d.controls.left)] {
            XCTAssertThrowsError(try d.editHand(.add(cue), left: true, frame: 12, last: 72))
        }
        XCTAssertThrowsError(try d.editHand(.add(.init(.open)), left: true, frame: 23, last: 72))
        XCTAssertThrowsError(try d.editHand(.delete, left: true, frame: 73, last: 72))
        XCTAssertThrowsError(try d.editHand(.replace(frame: 23, with: .init(.open)), left: true, frame: 0, last: 72))
        XCTAssertThrowsError(try d.editHand(.replace(frame: 2, with: .init(nil)), left: true, frame: 7, last: 72))
        XCTAssertEqual(d, original)
        try d.editHand(.replace(frame: 23, with: .init(.open)), left: true, frame: 24, last: 72)
        XCTAssertEqual(d.handKeys(left: true, last: 36).map(\.frame), [0, 12])
        XCTAssertEqual(d.handKeys(left: false, last: 72).map(\.frame), [23])
        for frame in 1...6 { try d.editHand(.add(.init(.pinch)), left: true, frame: frame, last: 72) }
        XCTAssertEqual(d.handKeys(left: true, last: 9).map(\.frame), Array(0...7))
        XCTAssertThrowsError(try d.editHand(.add(.init(nil)), left: true, frame: 72, last: 72))
        let bad = String(decoding: try d.encoded(), as: UTF8.self).replacingOccurrences(of: "\"frame\" : 24", with: "\"frame\" : 99")
        XCTAssertThrowsError(try StudioCharacter.read(Data(bad.utf8)))
        d.motion = .idle
        XCTAssertTrue(d.handKeys(left: true, last: 90).isEmpty)
        try d.editHand(.add(.init(nil, only: .thumb)), left: true, frame: 30, last: 90)
        XCTAssertEqual(d.keyedHands(left: true), [.idle, .wave])
        d = try StudioCharacter.read(d.encoded())
        try d.editHand(.delete, left: true, frame: 15, last: 45)
        d.motion = .wave
        for left in [true, false] { try d.editHand(.clear, left: left, frame: 0, last: 72) }
        XCTAssertEqual(try d.encoded(), old)
    }

    func testFingerKeyLeavesEveryOtherChannelAndPoseAlone() throws {
        var d = StudioCharacter(.theo)
        d.motion = .wave
        d.fittings.leftHand = .open
        var smile = d.baseFacePose
        smile.smileR = 0.65
        try d.editFace(.add(smile), frame: 15, last: 72)
        var preview = StudioCharacter.Preview()
        let start = try preview.prepare(d, animated: true)
        let base = try XCTUnwrap(start.scene.clips[try XCTUnwrap(start.clipID)])
        let rig = try XCTUnwrap(start.scene.skeletons[start.skeletonID])
        let hand = try XCTUnwrap(try HumanBones(rig).right.fullHand)
        let index = hand.digits[HandModel.Finger.index.rawValue]
        var edit = StudioCharacter.Fingers()
        edit[.index, axis: 1] = 70
        try d.editHand(.add(.init(.point, fingers: edit, only: .index)), left: false, frame: 24, last: base.endFrame)
        let changed = try preview.prepare(d, animated: true)
        XCTAssertEqual(changed.skeletonID, rig.id)
        XCTAssertEqual(changed.scene.skeletons[rig.id]?.poseOverrides, rig.poseOverrides)
        let clip = try XCTUnwrap(changed.scene.clips[base.id])
        let targets = index.map { TrackTarget.jointRotation(rig.id, $0) }
        // Each preview creates fresh IDs for the facial curves and the
        // static gesture. Compare all the data that affects playback.
        let untouched = base.tracks.filter { !targets.contains($0.target) }
        XCTAssertEqual(clip.tracks.filter { !targets.contains($0.target) }.count, untouched.count)
        for before in untouched {
            let after = try XCTUnwrap(clip.tracks.first { $0.target == before.target })
            XCTAssertEqual(before.extrapolation, after.extrapolation)
            XCTAssertEqual(before.keyframes.count, after.keyframes.count)
            for (a, b) in zip(before.keyframes, after.keyframes) {
                XCTAssertEqual(a.tick, b.tick)
                XCTAssertEqual(a.value, b.value)
                XCTAssertEqual(a.interpolation, b.interpolation)
                XCTAssertEqual(a.inTangent, b.inTangent)
                XCTAssertEqual(a.outTangent, b.outTangent)
            }
        }
        let joint = index[1]
        var point = HandPose.Ready.point.pose
        point.fingers[0].y = 70
        let goal = try XCTUnwrap(hand.locals(point, in: rig)[joint]?.rotation)
        let fallback = try XCTUnwrap(rig.joints.first { $0.id == joint }?.restLocalTransform.rotation)
        for frame in [0, 12, 24, base.endFrame] {
            let original = AnimationEvaluator.evaluate(snapshot: start.scene, clipID: base.id, frame: frame).jointRotations[joint] ?? fallback
            let actual = AnimationEvaluator.evaluate(snapshot: changed.scene, clipID: base.id, frame: frame).jointRotations[joint] ?? fallback
            let expected = Quatd.slerp(original, goal, t: frame == 24 ? 1 : (frame == 12 ? 0.5 : 0))
            XCTAssertLessThan(actual.angularDistanceRadians(to: expected), 0.000001, "F\(frame)")
        }
    }

    func testHandOpeningAlongsidePointSourceAndLoopSeam() throws {
        var d = StudioCharacter(.mira)
        var preview = StudioCharacter.Preview()
        for move in [HumanMove.wave, .idle] {
            d.motion = move
            d.fittings.leftHand = nil
            d.fittings.rightHand = nil
            let raw = try preview.prepare(d, animated: true)
            let source = try XCTUnwrap(raw.scene.clips[try XCTUnwrap(raw.clipID)])
            let last = source.endFrame
            XCTAssertGreaterThan(last, 48)
            d.fittings.leftHand = .point
            d.fittings.rightHand = .fist
            for (left, frame, gesture) in [(true, 0, Optional(HandPose.Ready.fist)), (true, 24, .open),
                                            (false, 24, .point), (true, 48, nil), (false, 48, nil)] {
                try d.editHand(.add(.init(gesture)), left: left, frame: frame, last: last)
            }
            let keyed = try preview.prepare(d, animated: true)
            let rig = try XCTUnwrap(keyed.scene.skeletons[keyed.skeletonID])
            let clip = try XCTUnwrap(keyed.scene.clips[source.id])
            let bones = try HumanBones(rig)
            for left in [true, false] {
                let hand = try XCTUnwrap(bones.side(isLeft: left).fullHand)
                let joint = hand.digits[1][1]
                let track = try XCTUnwrap(clip.tracks.first { $0.target == .jointRotation(rig.id, joint) })
                let rest = try XCTUnwrap(rig.joints.first { $0.id == joint }?.restLocalTransform.rotation)
                func turn(_ frame: Int) -> Quatd {
                    AnimationEvaluator.sampleQuaternion(track: track, at: clip.tick(atFrame: frame), defaultValue: rest)
                }
                let start = try XCTUnwrap(hand.locals(HandPose.Ready.fist.pose, in: rig)[joint]?.rotation)
                let goal = try XCTUnwrap(hand.locals((left ? HandPose.Ready.open : .point).pose, in: rig)[joint]?.rotation)
                let live = AnimationEvaluator.evaluate(snapshot: raw.scene, clipID: source.id, frame: 48).jointRotations[joint] ?? rest
                XCTAssertLessThan(turn(0).angularDistanceRadians(to: start), 0.000001)
                XCTAssertLessThan(turn(12).angularDistanceRadians(to: Quatd.slerp(start, goal, t: 0.5)), 0.000001)
                XCTAssertLessThan(turn(24).angularDistanceRadians(to: goal), 0.000001)
                XCTAssertLessThan(turn(48).angularDistanceRadians(to: live), 0.000001)
                if move == .idle {
                    let seam = try XCTUnwrap(clip.terminalKeyFrame)
                    XCTAssertLessThan(turn(seam).angularDistanceRadians(to: start), 0.000001)
                } else {
                    let end = try XCTUnwrap(hand.locals((left ? HandPose.Ready.point : .fist).pose, in: rig)[joint]?.rotation)
                    XCTAssertLessThan(turn(last).angularDistanceRadians(to: end), 0.000001)
                }
            }
            // Two hollow endpoint keys must follow the moving source at
            // intermediate frames, even with a static gesture underneath.
            try d.editHand(.clear, left: true, frame: 0, last: last)
            for frame in [0, last] { try d.editHand(.add(.init(nil)), left: true, frame: frame, last: last) }
            let returned = try preview.prepare(d, animated: true)
            let digits = try XCTUnwrap(bones.left.fullHand).digits.joined()
            for frame in 0...last {
                let a = AnimationEvaluator.evaluate(snapshot: raw.scene, clipID: source.id, frame: frame)
                let b = AnimationEvaluator.evaluate(snapshot: returned.scene, clipID: source.id, frame: frame)
                for joint in digits {
                    let fallback = try XCTUnwrap(rig.joints.first { $0.id == joint }?.restLocalTransform.rotation)
                    let actual = try XCTUnwrap(b.jointRotations[joint])
                    XCTAssertLessThan(actual.angularDistanceRadians(to: a.jointRotations[joint] ?? fallback), 0.000001)
                }
            }
        }
    }

    func testInsertedAndReimportedGestureAtEndpointsAndBetweenKeys() throws {
        var d = StudioCharacter(.mira)
        d.speed = 1.1
        d.motion = .wave
        d.fittings.leftHand = .point
        d.fittings.rightHand = .fist
        d.stance.joints.headTurn = -8
        var pose = d.baseFacePose
        pose.lidL = 1
        try d.editFace(.add(pose), frame: 15, last: 72)
        try d.editHand(.add(.init(.fist)), left: true, frame: 0, last: 72)
        try d.editHand(.add(.init(.open)), left: true, frame: 24, last: 72)
        try d.editHand(.add(.init(.point)), left: false, frame: 24, last: 72)
        var bent = StudioCharacter.Fingers()
        bent[.index, axis: 1] = 71
        try d.editHand(.add(.init(.point, fingers: bent, only: .index)), left: false, frame: 36, last: 72)
        var scene = DocumentSnapshot.makeEmpty()
        let prior = ClipID()
        scene.clips[prior] = AnimationClip(id: prior, name: "Existing", fps: 30, startFrame: 0, endFrame: 72)
        scene.renderSettings.activeClipID = prior
        let made = try StudioCharacter.read(d.encoded()).make(in: scene)
        let native = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(native.renderSettings.activeClipID, prior)
        XCTAssertEqual(native.clips[prior], scene.clips[prior])
        let rig = try XCTUnwrap(native.skeletons[made.skeletonID])
        let bones = try HumanBones(rig)
        let output = try StudioDelivery.export(native, bodyID: made.bodyID)
        let copy = try GLBImporter.importGLB(data: output.data).snapshot
        XCTAssertEqual(copy.clips.count, 3)
        for side in [true, false] {
            let hand = try XCTUnwrap(bones.side(isLeft: side).fullHand)
            let joint = hand.digits[1][1]
            let name = try XCTUnwrap(rig.joints.first { $0.id == joint }?.name)
            func rotation(_ pose: HandPose) throws -> Quatd { try XCTUnwrap(hand.locals(pose, in: rig)[joint]?.rotation) }
            let start = try rotation(HandPose.Ready.fist.pose)
            let gesture = try rotation((side ? HandPose.Ready.open : .point).pose)
            var curl = HandPose.Ready.point.pose
            curl.fingers[0].y = 71
            let end = try rotation((side ? HandPose.Ready.point : .fist).pose)
            for snapshot in [native, copy] {
                let clip = try XCTUnwrap(snapshot.clips.values.first { $0.name.hasSuffix(" Wave") })
                let skel = try XCTUnwrap(snapshot.skeletons.values.first)
                let id = try XCTUnwrap(skel.joints.first { $0.name == name }?.id)
                func turn(_ frame: Int) throws -> Quatd {
                    let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: frame)
                    return try XCTUnwrap(pose.jointRotations[id])
                }
                XCTAssertEqual(clip.endFrame, 72)
                XCTAssertLessThan(try turn(0).angularDistanceRadians(to: start), 1e-5)
                XCTAssertLessThan(try turn(12).angularDistanceRadians(to: Quatd.slerp(start, gesture, t: 0.5)), 1e-5)
                XCTAssertLessThan(try turn(24).angularDistanceRadians(to: gesture), 1e-5)
                if !side { XCTAssertLessThan(try turn(36).angularDistanceRadians(to: rotation(curl)), 1e-5) }
                XCTAssertLessThan(try turn(72).angularDistanceRadians(to: end), 1e-5)
            }
        }
    }
}

final class StudioCharacterTests: XCTestCase {
    func testLocalMotionFitRechecksAllWaveFramesWithoutHidingGeometry() throws {
        var draft = StudioCharacter()
        draft.motion = .wave
        draft.speed = 1.1
        draft.fittings.outerwear = .shirt
        draft.fittings.ease = 0.23
        draft.fittings.chest = 0.32
        draft.fittings.waist = 0.20
        draft.controls.upperArm = 1.04
        draft.controls.forearm = 1.04
        draft.controls.knee = 0.516
        draft.fittings.leftHand = .fist
        draft.fittings.rightHand = .point
        draft.controls.left.thumb = 0.2
        draft.controls.right.spread = 0.2
        for (axis, value) in [46.0, 53, 34, 6].enumerated() { draft.controls.left[.index, axis: axis] = value }
        draft.controls.right[.thumb, axis: 0] = 64
        draft.controls.right[.thumb, axis: 1] = 2.5
        draft.stance.leftArm = 54
        draft.stance.leftForearm = 133
        draft.stance.tilt = 3.6
        draft.stance.joints.left.wristRoll = 17
        draft.stance.joints.right.wristBend = -11
        draft.stance.joints.headNod = 6.5
        draft.stance.joints.headTurn = -13
        draft.stance.joints.chestTurn = 15.2
        draft.stance.joints.lean = 4.6
        draft.stance.joints.left.lift = 0.12
        draft.stance.joints.left.step = 0.24
        draft.stance.joints.left.pitch = 6
        draft.stance.joints.right.toeOut = 5.5
        let before = try draft.encoded()
        let original = try draft.measureFit()
        XCTAssertEqual(original.inside, 685)
        XCTAssertEqual(original.minimum, -22.46, accuracy: 0.03)
        let review = try draft.reviewMotion(limitMM: 14)
        XCTAssertEqual(try draft.encoded(), before)
        XCTAssertEqual(review.before.frames, 73)
        XCTAssertEqual(review.before.samples, 140_160)
        XCTAssertEqual(review.before.betweenFrames, 60)
        XCTAssertEqual(review.after.frames, review.before.frames)
        XCTAssertEqual(review.before.timeline.map(\.number), Array(0...72))
        XCTAssertEqual(review.after.timeline.map(\.number), Array(0...72))
        XCTAssertEqual(review.after.timeline.filter(\.usedForFit).count, 13)
        XCTAssertEqual(review.after.timeline.reduce(0) { $0 + $1.inside }, review.after.inside)
        for (old, new) in zip(review.before.timeline, review.after.timeline) {
            XCTAssertLessThan(new.inside, old.inside, "Wave frame \(old.number)")
            if old.trimInside == 0 { XCTAssertEqual(new.trimInside, 0, "Wave trim frame \(old.number)") }
        }
        XCTAssertEqual(review.after.samples, review.before.samples)
        XCTAssertEqual(review.after.trimSamples, review.before.trimSamples)
        XCTAssertLessThan(review.after.inside, review.before.inside * 3 / 4)
        XCTAssertLessThan(review.after.betweenInside, review.before.betweenInside * 3 / 4)
        XCTAssertLessThan(review.after.tight, review.before.tight)
        XCTAssertLessThan(review.after.trimInside, review.before.trimInside)
        XCTAssertGreaterThan(review.after.trimMinimum, review.before.trimMinimum)
        XCTAssertGreaterThan(review.after.minimum, review.before.minimum)
        XCTAssertLessThanOrEqual(review.largestMM, 14)
        XCTAssertLessThan(review.averageMM, 2)
        let rest = try draft.make(at: [1.9, 0.2, -7.33], animated: false)
        draft.motionFit = try XCTUnwrap(review.fit)
        let saved = try draft.encoded()
        let read = try StudioCharacter.read(saved)
        XCTAssertEqual(try read.encoded(), saved)
        let rescanned = try read.measureFit(allFrames: true)
        XCTAssertEqual(rescanned.inside, review.after.inside)
        XCTAssertEqual(rescanned.trimInside, review.after.trimInside)
        XCTAssertEqual(rescanned.minimum, review.after.minimum, accuracy: 1e-5)
        let fitted = try read.make(at: [1.9, 0.2, -7.33], animated: false)
        func geometry(_ build: StudioCharacter.Result, body: Bool) throws -> (MeshObjectData, MeshHandle) {
            let id = body ? build.bodyID : try XCTUnwrap(build.scene.garments(on: build.bodyID).first)
            let data = try XCTUnwrap(build.scene.objects[id]?.kind.meshData)
            return (data, try XCTUnwrap(build.scene.meshes[data.meshID]))
        }
        func points(_ mesh: MeshHandle) -> [SIMD3<Double>] { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
        let (skinA, bodyA) = try geometry(rest, body: true), (skinB, bodyB) = try geometry(fitted, body: true)
        XCTAssertEqual(skinA.vertexGroups.map(\.weights), skinB.vertexGroups.map(\.weights))
        XCTAssertEqual(skinA.modifiers.count, skinB.modifiers.count)
        XCTAssertTrue(points(bodyA) == points(bodyB))
        let (clothA, a) = try geometry(rest, body: false), (clothB, b) = try geometry(fitted, body: false)
        XCTAssertEqual(MeshMotion.topology(of: a), MeshMotion.topology(of: b))
        XCTAssertEqual(a.faces.map(\.materialSlot), b.faces.map(\.materialSlot))
        XCTAssertEqual(clothA.skinBinding?.vertexWeights, clothB.skinBinding?.vertexWeights)
        XCTAssertEqual(clothA.modifiers.count, clothB.modifiers.count)
        let base = points(a), changed = points(b)
        let shifts = zip(base, changed).map { simd_distance($0, $1) * 1000 }
        XCTAssertEqual(shifts.filter { $0 > 1e-5 }.count, review.moved)
        XCTAssertEqual(shifts.max() ?? 0, review.largestMM, accuracy: 1e-5)
        XCTAssertEqual(shifts.reduce(0, +) / Double(shifts.count), review.averageMM, accuracy: 1e-5)
        // No change of cut, global inflation, removed faces or collapsed edges.
        let indices = Dictionary(uniqueKeysWithValues: a.vertices.enumerated().map { ($1.id, $0) })
        func area(_ p: [SIMD3<Double>]) -> Double {
            var sum = 0.0
            for face in a.faces {
                let ring = (0..<Int(face.cornerCount)).map { indices[a.corners[Int(face.cornerStart) + $0].vertexID]! }
                for j in 2..<ring.count {
                    let origin = p[ring[0]]
                    sum += simd_length(simd_cross(p[ring[j-1]] - origin, p[ring[j]] - origin)) / 2
                }
            }
            return sum
        }
        XCTAssertEqual(area(changed) / area(base), 1, accuracy: 0.035)
        draft.motionFit?.amount = 0.5
        let half = try points(geometry(draft.make(animated: false), body: false).1)
        let error = half.indices.map { simd_distance(half[$0], (base[$0] + changed[$0]) / 2) }.max()
        XCTAssertLessThan(try XCTUnwrap(error), 1e-6)
        let partial = try draft.reviewMotion(limitMM: 14)
        XCTAssertEqual(partial.fit, draft.motionFit)
        XCTAssertEqual(partial.before.inside, review.before.inside)
        XCTAssertEqual(partial.averageMM, review.averageMM / 2, accuracy: 1e-7)
        XCTAssertEqual(partial.largestMM, review.largestMM / 2, accuracy: 1e-7)
        XCTAssertGreaterThan(partial.after.inside, review.after.inside)
        XCTAssertLessThan(partial.after.inside, review.before.inside)
        XCTAssertThrowsError(try draft.reviewFit())
        var edit = draft
        edit.face[.chin] = 1
        XCTAssertFalse(edit.sameCut(as: draft))
        edit = draft
        edit.fittings.gloves.toggle()
        XCTAssertFalse(edit.sameCut(as: draft))
        edit = draft
        edit.motion = .walk
        XCTAssertTrue(edit.sameCut(as: draft))
        edit.fittings.outerwear = .none
        XCTAssertThrowsError(try edit.validate())
        draft.fittings.sleeves = 0.25
        XCTAssertThrowsError(try draft.make(animated: false))
        let incompatible = try JSONEncoder().encode(draft)
        XCTAssertThrowsError(try StudioCharacter.read(incompatible))
        draft.motionFit = nil
        draft.fittings.sleeves = 0.8
        XCTAssertEqual(try draft.encoded(), before)
    }

    func testProfileChinDepthMovesBothFaceStyles() throws {
        for preset in [StudioCharacter.Preset.theo, .mira] {
            var draft = StudioCharacter(preset)
            let u = draft.height * draft.head
            func projection(_ body: CharacterBody.Made) throws -> Double {
                let points = body.mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }.filter {
                    abs($0.x) < 0.07 * u && (-0.02...0.11).contains(($0.y - draft.height + u) / u)
                }
                return try XCTUnwrap(points.map(\.z).max())
            }
            draft.face[.chin] = -0.7
            let a = try draft.body.make(name: "A")
            draft.face[.chin] = 0.7
            let b = try StudioCharacter.read(draft.encoded()).body.make(name: "B")
            XCTAssertGreaterThan(try projection(b), try projection(a) + 0.0002)
            XCTAssertEqual(a.skeleton.joints.map(\.name), b.skeleton.joints.map(\.name))
            XCTAssertEqual(a.expressions.map(\.expression), b.expressions.map(\.expression))
        }
    }

    func testSideLocksSeparateGuideBendsAndTipsAndPreserveOtherSide() throws {
        var draft = StudioCharacter()
        let legacy = try draft.encoded()
        func hair(_ source: StudioCharacter) throws -> ([HairLayer], Set<SIMD3<Double>>, Set<SIMD3<Double>>) {
            let graph = try source.make(animated: false)
            let object = try XCTUnwrap(graph.scene.objects.values.first { $0.hair != nil })
            let mesh = try XCTUnwrap(graph.scene.meshes[try XCTUnwrap(object.kind.meshData?.meshID)])
            let local = try graph.scene.hairHead(of: graph.bodyID).place.inverse
            let p = mesh.vertices.map { local.transformPoint(SIMD3(pgVec3d: $0.position)) }
            return (try XCTUnwrap(object.hair?.layers), Set(p.filter { $0.x > 0.15 }), Set(p.filter { $0.x < -0.15 }))
        }
        let a = try hair(draft)
        let name = "Side Locks"
        let start = try XCTUnwrap(a.0.first { $0.name == name })
        draft[groom: name][guide: 0, side: .left, bend: false] = [0.2, -0.1, 0]
        draft[groom: name][guide: 0, side: .left, bend: true] = [0, 0, 0.1]
        let b = try hair(StudioCharacter.read(draft.encoded()))
        let edited = try XCTUnwrap(b.0.first { $0.name == name })
        XCTAssertEqual(edited.guides[0].first, start.guides[0].first)
        XCTAssertEqual(edited.guides[0].last, try XCTUnwrap(start.guides[0].last) + SIMD3(0.2, -0.1, 0))
        XCTAssertGreaterThan(edited.guides[0][2].z, start.guides[0][2].z)
        XCTAssertEqual(edited.guides[1], start.guides[1])
        XCTAssertNotEqual(a.1, b.1)
        XCTAssertEqual(a.2, b.2)
        draft[groom: name][guide: 0, side: .left, bend: false] = .zero
        draft[groom: name][guide: 0, side: .left, bend: true] = .zero
        XCTAssertEqual(try draft.encoded(), legacy)
        draft[groom: "Fringe"][guide: 0, side: .right, bend: true] = [0.1, 0, 0]
        XCTAssertThrowsError(try draft.encoded())
    }

    func testReviewShirtThroughMotionAndRebuildProposedFit() throws {
        var draft = StudioCharacter()
        XCTAssertThrowsError(try draft.measureFit())
        draft.fittings.outerwear = .shirt
        draft.fittings.ease = 0.46
        draft.fittings.chest = 0.32
        draft.fittings.waist = 0.2
        draft.fittings.sleeves = 0.8
        draft.controls.upperArm = 1.04
        draft.controls.forearm = 1.04
        draft.fittings.leftHand = .fist
        draft.fittings.rightHand = .point
        draft.stance.leftArm = 54
        draft.stance.leftForearm = 133
        draft.stance.joints.left.wristRoll = 17
        draft.stance.joints.chestTurn = 15
        draft.motion = .wave
        draft.speed = 1.1
        let original = draft
        let review = try draft.reviewFit()
        print("SHIRT", review)
        XCTAssertEqual(draft, original)
        XCTAssertEqual(review.current.frames, 14)
        XCTAssertGreaterThan(review.current.samples, 1_000)
        XCTAssertGreaterThan(review.current.trimSamples, 0)
        let better = try XCTUnwrap(review.proposal)
        XCTAssertEqual(review.trials, 5)
        XCTAssertLessThan(better.ease, review.current.ease)
        XCTAssertLessThan(better.tight, review.current.tight)
        XCTAssertLessThanOrEqual(better.inside, review.current.inside)
        XCTAssertLessThanOrEqual(better.trimInside, review.current.trimInside)
        XCTAssertGreaterThanOrEqual(better.minimum, review.current.minimum - 0.001)
        draft.fittings.ease = better.ease
        let reread = try StudioCharacter.read(draft.encoded())
        let measured = try reread.measureFit()
        XCTAssertEqual(measured.inside, better.inside)
        XCTAssertEqual(measured.tight, better.tight)
        XCTAssertEqual(measured.minimum, better.minimum, accuracy: 0.001)
        XCTAssertEqual(measured.samples, better.samples)
        XCTAssertEqual(measured.worstFrame, better.worstFrame)
    }

    func testBlouseAndJacketClearanceUseOnlyOuterwear() throws {
        for piece in [StudioCharacter.Fittings.Outerwear.blouse, .jacket] {
            var draft = StudioCharacter(.theo)
            draft.fittings.outerwear = piece
            draft.fittings.boots = true
            draft.fittings.gloves = true
            draft.fittings.ease = 0.42
            draft.motion = .walk
            let fit = try draft.measureFit()
            print("WALK", piece, fit)
            XCTAssertEqual(fit.frames, 13)
            XCTAssertGreaterThan(fit.samples, 0)
            XCTAssertTrue(fit.minimum.isFinite)
            XCTAssertFalse(fit.worstIsPose)
        }
    }

    func testFitCountsEachFrameOnceOnShortRuns() throws {
        var runner = StudioCharacter()
        runner.height = 1.30
        runner.legs = 0.36
        runner.speed = 1.5
        runner.motion = .run
        runner.fittings.outerwear = .shirt
        let made = try runner.make()
        let clip = try XCTUnwrap(made.scene.clips[try XCTUnwrap(made.clipID)])
        let count = clip.endFrame - clip.startFrame + 1
        XCTAssertLessThan(count, 13)
        let fit = try runner.measureFit()
        XCTAssertEqual(fit.frames, count)
        XCTAssertEqual(fit.worstFrame, clip.startFrame + (count - 1) * fit.worstStep / 24)
        XCTAssertEqual(fit.samples % count, 0)
    }

    func testSingleFingerKeepsOtherDigitsAndKeysEveryClip() throws {
        var draft = StudioCharacter(.kai)
        draft.motion = .wave
        draft.stance.leftArm = 54
        draft.fittings.leftHand = .relaxed
        draft.fittings.rightHand = .point
        let legacy = try draft.encoded()
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"angles\""))
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"offsets\""))
        XCTAssertEqual(try StudioCharacter.read(legacy), draft)
        var preview = StudioCharacter.Preview()
        let start = try preview.prepare(draft, animated: true)
        draft.controls.left[.index, axis: 2] = 57
        let end = try preview.prepare(draft, animated: true)
        XCTAssertEqual(start.skeletonID, end.skeletonID)
        let rest = try XCTUnwrap(start.scene.skeletons[start.skeletonID])
        let posed = try XCTUnwrap(end.scene.skeletons[end.skeletonID])
        let hand = try XCTUnwrap(try HumanBones(rest).left.fullHand)
        let tip = hand.digits[HandModel.Finger.index.rawValue][2]
        let changed = rest.joints.filter { rest.poseOverrides[$0.id] != posed.poseOverrides[$0.id] }
        XCTAssertEqual(changed.map(\.id), [tip])
        var custom = HandPose.Ready.relaxed.pose
        custom.fingers[0].z = 57
        XCTAssertEqual(posed.poseOverrides[tip], hand.locals(custom, in: rest)[tip])
        draft.controls.right[.thumb, axis: 0] = 55
        draft.controls.right[.thumb, axis: 3] = 26
        let made = try StudioCharacter.read(draft.encoded()).make()
        let rig = try XCTUnwrap(made.scene.skeletons[made.skeletonID]), bones = try HumanBones(rig)
        let index = try XCTUnwrap(bones.left.fullHand).digits[1][2]
        let thumb = try XCTUnwrap(bones.right.fullHand).digits[0][2]
        for clip in made.scene.clips.values {
            for bone in [index, thumb] {
                let track = try XCTUnwrap(clip.tracks.first { $0.target == .jointRotation(rig.id, bone) })
                XCTAssertEqual(track.keyframes.count, 1)
                guard case .quat(let rotation) = track.keyframes.first?.value else { return XCTFail("Missing joint turn") }
                XCTAssertLessThan(try XCTUnwrap(rig.poseOverrides[bone]).rotation.angularDistanceRadians(to: rotation), 1e-6)
            }
        }
        XCTAssertEqual(made.scene.clips.count, 3)
        draft.controls.left.reset(.index)
        draft.controls.right.reset(.thumb)
        XCTAssertEqual(try draft.encoded(), legacy)
        draft.controls.left[.ring, axis: 4] = 12
        XCTAssertThrowsError(try draft.encoded())
        draft.controls.left.reset(.ring)
        draft.controls.right[.thumb, axis: 1] = 500
        XCTAssertThrowsError(try draft.encoded())
    }

    func testStandingJointsMatchPoseClipWithoutChangingWalk() throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .walk
        draft.wearsHair = false
        draft.stance.leftArm = 55
        draft.fittings.rightHand = .relaxed
        draft.controls.right[.ring, axis: 0] = 72
        var cache = StudioCharacter.Preview()
        let original = try cache.prepare(draft, animated: false)
        let initialRig = try XCTUnwrap(original.scene.skeletons[original.skeletonID])
        let initialWorlds = SkinningEvaluator.evaluateSkeleton(initialRig).jointWorldMatrices
        let limbs = try HumanBones(initialRig)
        draft.stance.joints.left.wristRoll = -48
        draft.stance.joints.left.wristBend = 22
        let wrist = try cache.prepare(draft, animated: false)
        let wristRig = try XCTUnwrap(wrist.scene.skeletons[original.skeletonID])
        let moved = SkinningEvaluator.evaluateSkeleton(wristRig).jointWorldMatrices
        let a = try XCTUnwrap(initialWorlds[limbs.left.hand]), b = try XCTUnwrap(moved[limbs.left.hand])
        XCTAssertLessThan(simd_distance(a.transformPoint(.zero), b.transformPoint(.zero)), 1e-7)
        XCTAssertGreaterThan(simd_distance(a.columns.0, b.columns.0) + simd_distance(a.columns.1, b.columns.1), 0.1)
        XCTAssertEqual(initialWorlds[limbs.right.hand], moved[limbs.right.hand])
        draft.stance.joints.right.step = 0.21
        draft.stance.joints.right.lift = 0.19
        draft.stance.joints.right.toeOut = 14
        draft.stance.joints.right.pitch = 11
        draft.stance.joints.headTurn = 21
        draft.stance.joints.headNod = -8
        draft.stance.joints.chestTurn = -12
        draft.stance.joints.lean = 9
        let still = try cache.prepare(draft, animated: false)
        let moving = try cache.prepare(draft, animated: true)
        let saved = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(saved, draft)
        let made = try saved.make()
        func matrices(_ scene: DocumentSnapshot, _ id: SkeletonID, _ clip: ClipID?, _ frame: Int) throws -> [String: simd_double4x4] {
            let rig = try XCTUnwrap(scene.skeletons[id])
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, frame: frame).pose
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: world, curves: scene.rigCurves)
            return try Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.name, try XCTUnwrap(solved.jointWorldMatrices[$0.id])) })
        }
        let standing = try matrices(still.scene, still.skeletonID, nil, 0)
        let foot = try XCTUnwrap(standing["Foot.R"]).transformPoint(.zero)
        let ground = try XCTUnwrap(initialWorlds[limbs.right.foot]).transformPoint(.zero)
        XCTAssertGreaterThan(foot.y - ground.y, 0.12)
        XCTAssertGreaterThan(foot.z - ground.z, 0.12)
        let pose = try XCTUnwrap(made.scene.clips.values.first { $0.name.hasSuffix("Picture Pose") })
        for (source, target) in [(standing, try matrices(made.scene, made.skeletonID, pose.id, 0)),
                                 (try matrices(moving.scene, moving.skeletonID, moving.clipID, 13),
                                  try matrices(made.scene, made.skeletonID, made.clipID, 13))] {
            for (name, left) in source {
                let right = try XCTUnwrap(target[name])
                let delta = (0..<4).map { simd_distance(left[$0], right[$0]) }.max() ?? 0
                XCTAssertLessThan(delta, 1e-5, name)
            }
        }
        _ = try StudioDelivery.export(made.scene, bodyID: made.bodyID)
        // Cancelling the template's one-degree lean produces exact rest
        // rotations. They must not inherit the neutral stance's head tilt.
        draft.posture = nil
        draft.stance.joints.lean = -1
        let direct = try draft.make(animated: false)
        let interactive = try cache.prepare(draft, animated: false)
        let delivery = try draft.make()
        let neutralPose = try XCTUnwrap(delivery.scene.clips.values.first { $0.name.hasSuffix("Picture Pose") })
        let directBones = try matrices(direct.scene, direct.skeletonID, nil, 0)
        for target in [try matrices(interactive.scene, interactive.skeletonID, nil, 0),
                       try matrices(delivery.scene, delivery.skeletonID, neutralPose.id, 0)] {
            for (name, left) in directBones {
                let right = try XCTUnwrap(target[name])
                XCTAssertLessThan((0..<4).map { simd_distance(left[$0], right[$0]) }.max() ?? 0, 1e-5, name)
            }
        }
        draft.stance.joints.left.lift = -0.2
        XCTAssertThrowsError(try draft.encoded())
    }

    func testLimbProportionsMoveTheRestRigAndSkinAtAnOffset() throws {
        var draft = StudioCharacter()
        draft.wearsHair = false
        draft.tone = 0.65
        let place = SIMD3<Double>(2, 0.1, -1)
        let original = try draft.make(at: place, animated: false)
        draft.controls.upperArm = 1.18
        draft.controls.forearm = 0.94
        draft.controls.knee = 0.57
        let resized = try draft.make(at: place, animated: false)
        let before = try XCTUnwrap(original.scene.skeletons[original.skeletonID])
        let after = try XCTUnwrap(resized.scene.skeletons[resized.skeletonID])
        try after.validateRig()
        XCTAssertEqual(before.joints.map(\.name), after.joints.map(\.name))
        func positions(_ rig: SkeletonResource) -> [String: SIMD3<Double>] {
            let worlds = rig.restWorldMatrices()
            return Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.name, worlds[$0.id]!.transformPoint(.zero) - place) })
        }
        let old = positions(before), new = positions(after)
        let beforeKeys = try XCTUnwrap(original.scene.objects[original.bodyID]?.kind.meshData?.shapeKeys)
        let fittedKeys = try XCTUnwrap(resized.scene.objects[resized.bodyID]?.kind.meshData?.shapeKeys)
        let corrections = try XCTUnwrap(after.rigAuthoring?.correctives)
        XCTAssertEqual(corrections.count, 4)
        for corrective in corrections {
            let key = try XCTUnwrap(fittedKeys.first { $0.id == corrective.shapeKeyID })
            let start = try XCTUnwrap(beforeKeys.first { $0.name == key.name })
            XCTAssertNotEqual(key.vertexDeltas, start.vertexDeltas)
        }
        for suffix in [".L", ".R"] {
            func span(_ table: [String: SIMD3<Double>], _ a: String, _ b: String) -> Double {
                abs(table[a + suffix]!.x - table[b + suffix]!.x)
            }
            for (a, b, scale) in [("Upper Arm", "Forearm", 1.18), ("Forearm", "Hand", 0.94)] {
                XCTAssertEqual(span(new, a, b), span(old, a, b) * scale, accuracy: 1e-8)
            }
            let y = new["Foot" + suffix]!.y
            XCTAssertEqual(y, old["Foot" + suffix]!.y, accuracy: 1e-8)
            XCTAssertEqual((new["Shin" + suffix]!.y - y) / (new["Thigh" + suffix]!.y - y), 0.57, accuracy: 1e-8)
            XCTAssertEqual(span(new, "Forearm", "Forearm Twist"), 0.6 * span(new, "Forearm", "Hand"), accuracy: 1e-8)
            for finger in ["Index 3", "Thumb 3"] {
                let start = try XCTUnwrap(old[finger + suffix]) - old["Hand" + suffix]!
                let end = try XCTUnwrap(new[finger + suffix]) - new["Hand" + suffix]!
                XCTAssertLessThan((start - end).length, 1e-8)
            }
        }
        let posed = SkinningEvaluator.evaluateSkeleton(after, inOwnSpace: true)
        XCTAssertEqual(after.ikConstraints.count, 4)
        for goal in after.ikConstraints {
            let head = try XCTUnwrap(posed.jointWorldMatrices[goal.endEffectorJointID]).transformPoint(.zero)
            XCTAssertLessThan((head - goal.targetWorldPosition).length, 0.001)
        }
        func points(_ made: StudioCharacter.Result) throws -> [SIMD3<Double>] {
            let data = try XCTUnwrap(made.scene.objects[made.bodyID]?.kind.meshData)
            let mesh = try XCTUnwrap(made.scene.meshes[data.meshID])
            XCTAssertEqual(data.skinBinding?.vertexWeights.count, mesh.vertexCount)
            return mesh.vertices.map { SIMD3(pgVec3d: $0.position) }
        }
        let originalPoints = try points(original), fitted = try points(resized)
        let i = try XCTUnwrap(originalPoints.indices.max { originalPoints[$0].x < originalPoints[$1].x })
        XCTAssertEqual(fitted[i].x - originalPoints[i].x, new["Hand.L"]!.x - old["Hand.L"]!.x, accuracy: 1e-8)
        XCTAssertEqual(fitted.map(\.y).min(), originalPoints.map(\.y).min())
        XCTAssertEqual(fitted.map(\.y).max(), originalPoints.map(\.y).max())
        let history = TransactionHistory(initialSnapshot: DocumentSnapshot.makeEmpty())
        let made = try draft.make(in: history.committedSnapshot, at: place, animated: false)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        XCTAssertEqual(history.committedSnapshot.skeletons[made.skeletonID], made.scene.skeletons[made.skeletonID])
        _ = try history.undo().get()
        XCTAssertTrue(history.committedSnapshot.skeletons.isEmpty)
        draft.controls.knee = 1
        XCTAssertThrowsError(try draft.encoded())
    }

    func testCustomPoseReusesTheRigAndIsDeliveredAlongsideMotion() throws {
        var draft = StudioCharacter(.theo)
        draft.motion = .wave
        var preview = StudioCharacter.Preview()
        let first = try preview.prepare(draft, animated: false)
        draft.stance.leftArm = 66
        draft.stance.leftForearm = 145
        draft.stance.rightArm = 20
        draft.stance.rightForearm = -24
        draft.stance.tilt = 11
        draft.stance.stance = 0.20
        let posed = try preview.prepare(draft, animated: false)
        XCTAssertEqual(first.skeletonID, posed.skeletonID)
        let before = try XCTUnwrap(first.scene.skeletons[first.skeletonID])
        let after = try XCTUnwrap(posed.scene.skeletons[first.skeletonID])
        let bones = try HumanBones(before)
        let low = try XCTUnwrap(SkinningEvaluator.evaluateSkeleton(before).jointWorldMatrices[bones.left.hand])
        let high = try XCTUnwrap(SkinningEvaluator.evaluateSkeleton(after).jointWorldMatrices[bones.left.hand])
        XCTAssertGreaterThan(high.transformPoint(.zero).y, low.transformPoint(.zero).y + 0.3)
        draft.fittings.leftHand = .open
        let reopened = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(reopened, draft)
        let made = try reopened.make()
        XCTAssertEqual(made.scene.clips.count, 3)
        XCTAssertTrue(made.scene.clips.values.contains { $0.name.hasSuffix("Picture Pose") })
        let output = try StudioDelivery.export(made.scene, bodyID: made.bodyID)
        let imported = try GLBImporter.importGLB(data: output.data).snapshot
        XCTAssertEqual(imported.clips.count, 3)
        draft.stance.tilt = 28
        XCTAssertThrowsError(try draft.encoded())
    }

    func testExpressionSidesDriveSeparateMorphsAndSurviveReopen() throws {
        var draft = StudioCharacter()
        draft.autoBlink = false
        draft[.smile, left: true] = 0.72
        draft[.smile, left: false] = 0.23
        draft[.eyelid, left: false] = 0.85
        draft[.eyelid, left: true] = 0.12
        draft[.squint, left: true] = 0.15
        draft[.squint, left: false] = 0.65
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(draft, read)
        let made = try read.make(animated: false)
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: made.scene, clipID: nil, frame: 0).pose
        let keys = try XCTUnwrap(made.scene.objects[made.bodyID]?.kind.meshData?.shapeKeys)
        for (name, amount) in [("mouthSmileLeft", 0.72), ("mouthSmileRight", 0.23), ("eyeBlinkLeft", 0.12),
                               ("eyeBlinkRight", 0.85), ("eyeSquintLeft", 0.15), ("eyeSquintRight", 0.65)] {
            let key = try XCTUnwrap(keys.first { $0.name == name }, name)
            XCTAssertEqual(try XCTUnwrap(pose.shapeKeyWeights[key.id]), amount, accuracy: 1e-8)
        }
    }

    func testRejectsExcessLocksBeforeReplacingDraftEvenOnInactiveCut() throws {
        var draft = StudioCharacter()
        draft[groom: "Fringe"].numbers = ["locks": 24, "split": 6]
        XCTAssertThrowsError(try draft.encoded())
        draft.layers = nil
        XCTAssertThrowsError(try StudioCharacter.read(JSONEncoder().encode(draft)))
        draft.layers = .layered
        draft[groom: "Fringe"] = .init()
        XCTAssertNoThrow(try draft.encoded())
    }

    func testSceneNameTrimsAndReservesRoomForTheSuffix() throws {
        var draft = StudioCharacter()
        draft.wearsHair = false
        draft.name = String(repeating: "N", count: 80)
        let made = try draft.make(animated: false)
        XCTAssertEqual(draft.sceneName(in: made.scene), String(repeating: "N", count: 78) + " 2")
        draft.name = "  Nina  "
        let second = try draft.make(animated: false)
        XCTAssertEqual(draft.sceneName(in: second.scene), "Nina 2")
    }

    func testGroomingFollowsTheFittedHeadAndIsScopedToItsCut() throws {
        var draft = StudioCharacter()
        let shift = SIMD3(0.045, -0.04, 0.07)
        draft[groom: "Fringe"][tip: 1] = shift
        draft[groom: "Fringe"].numbers["taper"] = 0.65
        draft.layers = .flowing
        XCTAssertEqual(draft[groom: "Fringe"], StudioCharacter.Groom())
        draft.layers = .layered
        XCTAssertEqual(draft[groom: "Fringe"][tip: 1], shift)
        draft.face[.faceWidth] = 0.55
        draft.head = 0.165
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(draft, read)
        func fringe(_ character: StudioCharacter) throws -> HairLayer {
            let result = try character.make(animated: false)
            let hair = try XCTUnwrap(result.scene.objects.values.compactMap(\.hair).first)
            return try XCTUnwrap(hair.layers?.first { $0.name == "Fringe" })
        }
        let styled = try fringe(read)
        draft[groom: "Fringe"] = .init()
        let plain = try fringe(draft)
        XCTAssertEqual(styled.taper, 0.65)
        XCTAssertEqual(plain.guides[1].first, styled.guides[1].first)
        XCTAssertEqual(try XCTUnwrap(plain.guides[1].last) + shift, styled.guides[1].last)
        XCTAssertEqual(plain.guides[0], styled.guides[0])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.encoded()) as? [String: Any])
        XCTAssertNil(json["grooming"])
        XCTAssertNil(json["tiers"])
        draft[groom: "Fringe"][tip: 1] = [0, 0.51, 0]
        XCTAssertThrowsError(try draft.encoded())
        draft[groom: "Fringe"][tip: 1] = .zero
        draft[groom: "Fringe"].numbers["locks"] = 2.5
        XCTAssertThrowsError(try draft.encoded())
    }

    func testEditedSkirtAndPonytailKeepTheirOwnSettingsAndRig() throws {
        var draft = StudioCharacter(.aya)
        draft.skirt.count = 3
        draft.skirt.length = 0.87
        draft.skirt.flare = 0.19
        draft.skirt.swing = 0.64
        draft.skirt.stiffness = 0.47
        draft.skirt.edge = .folded
        draft[groom: "Tail"][tip: 0] = [0.08, 0.03, -0.08]
        draft[groom: "Tail"].numbers["length"] = 1.08
        draft.swing = 0.5
        draft.motion = .dance
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(read, draft)
        let made = try read.make()
        let skirt = try XCTUnwrap(made.scene.objects.values.first { $0.ruffle != nil })
        let hair = try XCTUnwrap(made.scene.objects.values.first { $0.hair != nil })
        XCTAssertEqual(skirt.ruffle?.layers, 3)
        XCTAssertEqual(skirt.ruffle?.swing, 0.64)
        XCTAssertEqual(skirt.ruffle?.edge, .folded)
        XCTAssertEqual(skirt.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        XCTAssertEqual(hair.hair?.layers?.first { $0.name == "Tail" }?.length, 1.08)
        let delivery = try StudioDelivery.export(made.scene, bodyID: made.bodyID)
        XCTAssertTrue(delivery.report.contains("2 clips"))
        draft.skirt.count = 0
        XCTAssertThrowsError(try draft.validate())
    }

    func testTailoringChangesOnlyTheTrunkAndPreservesBinding() throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        let original = try draft.make(animated: false)
        draft.fittings.waist = 0.9
        let changed = try draft.make(animated: false)
        func points(_ result: StudioCharacter.Result) throws -> [SIMD3<Double>] {
            let data = try XCTUnwrap(result.scene.objects[result.bodyID]?.kind.meshData)
            let mesh = try XCTUnwrap(result.scene.meshes[data.meshID])
            XCTAssertEqual(data.skinBinding?.skeletonID, result.skeletonID)
            return mesh.vertices.map { SIMD3(pgVec3d: $0.position) }
        }
        let a = try points(original), b = try points(changed)
        XCTAssertEqual(a.count, b.count)
        let moved = zip(a, b).filter { $0 != $1 }
        XCTAssertGreaterThan(moved.count, 50)
        for (old, new) in moved {
            XCTAssertEqual(old.y, new.y)
            XCTAssertGreaterThan(old.y, draft.height * draft.legs)
            XCTAssertLessThan(old.y, draft.height * 0.8)
            XCTAssertGreaterThanOrEqual(abs(new.x), abs(old.x))
        }
        draft.fittings.waist = 1.01
        XCTAssertThrowsError(try draft.encoded())
    }

    func testFittedClothesAndPosedGlovesSurviveDelivery() throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        draft.fittings.shoulders = 0.3
        draft.fittings.chest = 0.45
        draft.fittings.hips = -0.35
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.fittings.wink = -0.5
        draft.fittings.leftHand = .fist
        draft.fittings.rightHand = .point
        draft.controls.upperArm = 0.94
        draft.controls.forearm = 1.12
        draft.controls.knee = 0.46
        draft.controls.left.thumb = -0.5
        draft.controls.right.spread = 0.54
        draft.controls.style = .bouncy
        draft.motion = .wave
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(read, draft)
        let result = try read.make()
        let layers = result.scene.garments(on: result.bodyID)
        XCTAssertEqual(layers.count, 3)
        for id in layers {
            XCTAssertEqual(result.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID, result.skeletonID)
        }
        let controls = try XCTUnwrap(result.scene.objects[result.bodyID]?.kind.meshData?.faceControls)
        XCTAssertEqual(controls.first { $0.name == "Blink" }?.value.x, -0.5)
        let output = try StudioDelivery.export(result.scene, bodyID: result.bodyID)
        let roundTrip = try GLBImporter.importGLB(data: output.data).snapshot
        XCTAssertEqual(roundTrip.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.count, 4)
        XCTAssertEqual(roundTrip.clips.count, 2)
        print(output.report)
    }

    func testHandPoseCanBeClearedWithoutChangingTheCachedRig() throws {
        var draft = StudioCharacter(.kai)
        var preview = StudioCharacter.Preview()
        let initial = try preview.prepare(draft, animated: true)
        draft.fittings.leftHand = .fist
        let fist = try preview.prepare(draft, animated: true)
        XCTAssertEqual(initial.skeletonID, fist.skeletonID)
        let rigID = initial.skeletonID
        XCTAssertNotEqual(initial.scene.skeletons[rigID]?.poseOverrides, fist.scene.skeletons[rigID]?.poseOverrides)
        draft.controls.left.curl = -0.65
        let loosened = try preview.prepare(draft, animated: true)
        XCTAssertEqual(loosened.skeletonID, rigID)
        let first = try XCTUnwrap(fist.scene.skeletons[rigID]), second = try XCTUnwrap(loosened.scene.skeletons[rigID])
        let bones = try HumanBones(first)
        XCTAssertTrue(bones.left.fingers.contains { first.poseOverrides[$0.0] != second.poseOverrides[$0.0] })
        XCTAssertTrue(bones.right.fingers.allSatisfy { first.poseOverrides[$0.0] == second.poseOverrides[$0.0] })
        draft.fittings.leftHand = nil
        let restored = try preview.prepare(draft, animated: true)
        XCTAssertEqual(initial.scene.skeletons[rigID], restored.scene.skeletons[rigID])
        XCTAssertEqual(initial.scene.clips, restored.scene.clips)
    }

    func testPreviewReusesOnlyCompatibleGeometry() throws {
        var draft = StudioCharacter()
        var cache = StudioCharacter.Preview()
        let start = try cache.prepare(draft, animated: false)
        draft.smile = 0.78
        draft.skin = [0.35, 0.2, 0.11]
        draft.roughness = 0.42
        draft.motion = .wave
        let clip = try cache.prepare(draft, animated: true)
        XCTAssertEqual(clip.bodyID, start.bodyID)
        XCTAssertEqual(clip.scene.clips.count, 1)
        XCTAssertNotNil(clip.clipID)
        XCTAssertTrue(clip.scene.materials.values.contains { $0.baseColorFactor == SIMD4(draft.skin, 1) && $0.roughnessFactor == 0.42 })
        let still = try cache.prepare(draft, animated: false)
        XCTAssertEqual(still.bodyID, start.bodyID)
        XCTAssertTrue(still.scene.clips.isEmpty)
        XCTAssertEqual(still.scene.objects[still.bodyID]?.kind.meshData?.faceControls.first { $0.name == "Smile" }?.value.y, 0.78)
        draft.face[.noseSize] = -0.8
        let changed = try cache.prepare(draft, animated: false)
        XCTAssertNotEqual(changed.bodyID, still.bodyID)
        XCTAssertEqual(changed.scene.objects[changed.bodyID]?.figure?.face, draft.face)
    }

    func testRecipeIsStableAndRejectsUnsupportedInput() throws {
        for preset in StudioCharacter.Preset.allCases {
            let draft = StudioCharacter(preset)
            let data = try draft.encoded()
            XCTAssertEqual(try StudioCharacter.read(data), draft)
            XCTAssertEqual(try StudioCharacter.read(data).encoded(), data)
            var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            fields["version"] = 9
            XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: fields)))
        }
        var value = StudioCharacter()
        value.head = 0.26; value.legs = 0.56
        XCTAssertThrowsError(try value.encoded())
        value = StudioCharacter()
        value.eyes.x = .infinity
        XCTAssertThrowsError(try value.encoded())
        XCTAssertThrowsError(try StudioCharacter.read(Data(repeating: 0, count: 262145)))
    }

    func testEditableFaceAndInsertionAreOneCheckedStep() throws {
        let base = DocumentSnapshot.makeDefault()
        var draft = StudioCharacter(.theo)
        draft.face = .init()
        draft.wearsHair = false
        let made = try draft.make(in: base, at: [2, 0, 0], animated: false)
        let history = TransactionHistory(initialSnapshot: base)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        let scene = history.committedSnapshot
        XCTAssertEqual(scene.objects.count, base.objects.count + 1)
        XCTAssertEqual(scene.objects[made.bodyID]?.figure?.face, draft.face)
        XCTAssertFalse(history.commit(command: made.command).isCommitted)
        let command = try scene.faceCommand(FaceShape(.natural, [.jaw: 0.6]), on: made.bodyID)
        let edited = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        let mesh = try XCTUnwrap(scene.objects[made.bodyID]?.kind.meshData?.meshID)
        XCTAssertNotEqual(edited.meshes[mesh], scene.meshes[mesh])
        XCTAssertEqual(history.undoCount, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), base.semanticHash())
    }

    func testSaveReopenAndDeliverEditedCharacter() throws {
        var draft = StudioCharacter()
        draft.height = 1.79
        draft.face[.jaw] = -0.15
        draft.face[.eyeSpacing] = 0.12
        draft.outfit = .pleated
        draft.jaw = 0.35
        draft.teeth = true
        draft.motion = .wave
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recipe = folder.appendingPathComponent("Mira.mpcharacter")
        try draft.encoded().write(to: recipe, options: .atomic)
        let reopened = try StudioCharacter.read(Data(contentsOf: recipe))
        XCTAssertEqual(draft, reopened)
        let graph = try reopened.make()
        let url = folder.appendingPathComponent("Mira.macpoly")
        _ = try PackageWriter().write(snapshot: graph.scene, to: url)
        let loaded = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(loaded.semanticHash(), graph.scene.semanticHash())
        XCTAssertEqual(loaded.clips.count, 2)
        let body = try XCTUnwrap(loaded.objects[graph.bodyID])
        XCTAssertEqual(body.figure?.height, draft.height)
        XCTAssertEqual(body.figure?.face, draft.face)
        XCTAssertEqual(body.kind.meshData?.faceControls.first { $0.name == "Open Mouth" }?.value.y, -draft.jaw)
        let delivery = try StudioDelivery.export(loaded, bodyID: graph.bodyID)
        print(delivery.report)
        let imported = try GLBImporter.importGLB(data: delivery.data).snapshot
        XCTAssertEqual(imported.clips.count, 2)
        XCTAssertEqual(imported.skeletons.count, 1)
        XCTAssertTrue(imported.materials.values.contains { $0.name.contains("Enamel") })
        XCTAssertEqual(imported.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.count, 3)
        if let output = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_EVIDENCE"] {
            let root = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.copyItem(at: url, to: root.appendingPathComponent("Mira.macpoly"))
            try draft.encoded().write(to: root.appendingPathComponent("Mira.mpcharacter"), options: .atomic)
            try delivery.data.write(to: root.appendingPathComponent("Mira.glb"), options: .atomic)
        }
    }
}
