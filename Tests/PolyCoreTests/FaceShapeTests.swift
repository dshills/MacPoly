import XCTest
import simd
@testable import PolyCore

final class FaceShapeTests: XCTestCase {
    private func figure(_ detail: CharacterBody.Detail = .medium) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(name: "Face"), id = ObjectID()
        let made = try empty.characterCommand(CharacterBody(.hero, detail: detail, face: .init(.anime)), name: "Alice", objectID: id, moves: .init(moves: []))
        return (try apply(made.command, empty), id)
    }
    private func apply(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
    private func points(_ scene: DocumentSnapshot, _ id: ObjectID) throws -> [UInt64: SIMD3<Double>] {
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
        return withExtendedLifetime(mesh) { Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) }) }
    }

    func testDefinitionShapesTheProfileWithoutMovingTheSkull() {
        // Sample the existing face field at the cheekbone and just below it.
        let plain = DetailedBody.FaceForm(FaceShape(.anime))
        let carved = DetailedBody.FaceForm(FaceShape(.anime, [.definition: 1]))
        func depth(_ form: DetailedBody.FaceForm, _ x: Double, _ y: Double) -> Double {
            var low = 0.14, high = 0.50
            for _ in 0..<30 {
                let z = (low + high) / 2
                if form.head([x, y, z]) < 0 { low = z } else { high = z }
            }
            return low
        }
        XCTAssertGreaterThan(depth(carved, 0.173, 0.329), depth(plain, 0.173, 0.329) + 0.002)
        XCTAssertLessThan(depth(carved, 0.194, 0.221), depth(plain, 0.194, 0.221) - 0.002)
        for y in [0.22, 0.33, 0.42] {
            XCTAssertEqual(plain.outlineWidth(at: y), carved.outlineWidth(at: y))
            XCTAssertEqual(plain.head([0.15, y, -0.1]), carved.head([0.15, y, -0.1]))
        }
    }

    func testEverySettingMakesAWholeFaceWithTheSamePoints() throws {
        let count = try CharacterBody(.hero, detail: .medium, face: .init(.anime)).make(name: "A").mesh.vertexCount
        // A whole group at its ends is harder than one setting, and much quicker than all of them one by one.
        for group in FaceShape.groups {
            for value in [-1.0, 1] {
                let made = try CharacterBody(.hero, detail: .medium, face: .init(.anime, Dictionary(uniqueKeysWithValues: group.settings.map { ($0, value) }))).make(name: "A")
                XCTAssertEqual(made.mesh.vertexCount, count, "\(group.title) \(value)")
                XCTAssertEqual(made.expressions.count, FaceExpression.allCases.count)
            }
        }
        for preset in FaceShape.Preset.allCases { XCTAssertEqual(try CharacterBody(.hero, detail: .medium, face: preset.face).make(name: "A").mesh.vertexCount, count, preset.rawValue) }
        XCTAssertEqual(Set(FaceShape.groups.flatMap(\.settings)).count, FaceShape.Setting.allCases.count)
        XCTAssertNotNil(CharacterBody(.hero, detail: .medium, face: .init(.anime, [.jaw: 1.5])).problem)
        XCTAssertNotNil(CharacterBody(.hero, detail: .lowPoly, face: .init(.anime)).problem)
    }

    func testAtelierLengthensBothLegSegmentsAndKeepsTheFaceEditable() throws {
        let face = FaceShape.Preset.atelier.face
        let original = CharacterBody(.realistic, height: 1.72, head: 0.139, legs: 0.557, width: 0.818,
                                     detail: .medium, face: FaceShape.Preset.defiant.face)
        let taller = CharacterBody(.realistic, height: original.height, head: 0.124, legs: 0.60, width: original.width,
                                   detail: .medium, face: face)
        let old = try original.make(name: "Original"), new = try taller.make(name: "Atelier")
        XCTAssertEqual(old.mesh.vertexCount, new.mesh.vertexCount)
        for name in ["Shin.L", "Foot.L", "Shin.R", "Foot.R"] {
            let a = try XCTUnwrap(old.skeleton.joints.first { $0.name == name })
            let b = try XCTUnwrap(new.skeleton.joints.first { $0.name == name })
            let difference = simd_length(b.restLocalTransform.translation) - simd_length(a.restLocalTransform.translation)
            XCTAssertEqual(difference, 0.037, accuracy: 0.001)
        }
        let (base, id) = try figure()
        let rest = try apply(base.faceCommand(face, on: id), base)
        let smile = try apply(rest.faceLookCommand(.smirk, amount: 0.32, on: id), rest)
        XCTAssertEqual(smile.faceExpression(of: id)?.amount, 0.32)
        let reset = try apply(smile.faceLookCommand(.calm, on: id), smile)
        XCTAssertEqual(reset.objects[id]?.figure?.face, face)
        XCTAssertEqual(try points(rest, id), try points(reset, id))
    }

    func testPortraitDefinitionChangesReliefAndPaintWithoutChangingTheRig() throws {
        let detailed = FaceShape.Preset.atelier.face
        var plain = detailed
        plain[.definition] = 0
        let a = try CharacterBody(.hero, detail: .medium, face: plain).make(name: "A")
        let b = try CharacterBody(.hero, detail: .medium, face: detailed).make(name: "B")
        XCTAssertEqual(a.skeleton.joints.map(\.name), b.skeleton.joints.map(\.name))
        XCTAssertEqual(a.expressions.map(\.expression), b.expressions.map(\.expression))
        XCTAssertEqual(a.mesh.vertexCount, b.mesh.vertexCount)
        XCTAssertNotEqual(try XCTUnwrap(a.mesh.cornerColors()), try XCTUnwrap(b.mesh.cornerColors()))
        let moved = withExtendedLifetime((a.mesh, b.mesh)) {
            zip(a.mesh.vertices, b.mesh.vertices).filter {
                simd_distance(SIMD3(pgVec3d: $0.0.position), SIMD3(pgVec3d: $0.1.position)) > 0.0001
            }
        }
        XCTAssertGreaterThan(moved.count, 20)
        XCTAssertTrue(moved.allSatisfy { $0.0.position.y > 1.25 })
        XCTAssertEqual(try JSONDecoder().decode(FaceShape.self, from: JSONEncoder().encode(detailed)), detailed)
    }

    func testDefiantCanChangeExpressionAndReturnToItsOriginalFeatures() throws {
        let (base, id) = try figure()
        let face = FaceShape.Preset.defiant.face
        let rest = try apply(base.faceCommand(face, on: id), base)
        XCTAssertEqual(rest.faceLook(of: id), .calm)
        let smirk = try apply(rest.faceLookCommand(.smirk, amount: 0.48, on: id), rest)
        XCTAssertNil(smirk.faceLook(of: id))
        XCTAssertEqual(smirk.faceExpression(of: id)?.look, .smirk)
        XCTAssertEqual(smirk.faceExpression(of: id)?.amount, 0.48)
        var mixed = try XCTUnwrap(smirk.objects[id]?.kind.meshData?.faceControls)
        let other = try XCTUnwrap(mixed.firstIndex { $0.name == "Fierce" })
        mixed[other].value = [0, 0.2]
        let blend = try apply(.setFaceControls(objectID: id, controls: mixed, label: "Blend"), smirk)
        XCTAssertNil(blend.faceExpression(of: id))
        let angry = try apply(smirk.faceLookCommand(.fierce, on: id), smirk)
        XCTAssertEqual(angry.faceLook(of: id), .fierce)
        let reset = try apply(angry.faceLookCommand(.calm, on: id), angry)
        XCTAssertEqual(reset.objects[id]?.figure?.face, face)
        XCTAssertEqual(reset.objects[id]?.kind.meshData?.faceControls, rest.objects[id]?.kind.meshData?.faceControls)
        XCTAssertEqual(try points(reset, id), try points(rest, id))
    }

    func testOrdinaryFiguresKeepTheirTenExpressions() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let made = try CharacterBody(.hero, detail: detail).make(name: "A")
            XCTAssertEqual(made.expressions.map(\.expression), FaceExpression.basic)
            XCTAssertFalse(made.slots.contains(.lashes))
        }
    }

    func testShapingAFaceEqualsMakingItAndKeepsHandWork() throws {
        var (scene, id) = try figure()
        let plain = try points(scene, id), wide = FaceShape(.anime, [.eyeWidth: 1, .jaw: -0.5, .mouthLevel: 0.4])
        let made = try CharacterBody(.hero, detail: .medium, face: wide).make(name: "A")
        let shaped = try apply(scene.faceCommand(wide, on: id), scene), now = try points(shaped, id)
        withExtendedLifetime(made.mesh) { for v in made.mesh.vertices { XCTAssertLessThan(simd_distance(now[v.id]!, SIMD3(pgVec3d: v.position)), 1e-7) } }
        for (expression, deltas) in made.expressions {
            let key = try XCTUnwrap(shaped.objects[id]?.kind.meshData?.shapeKeys.first { $0.name == expression.rawValue })
            for (point, d) in deltas { XCTAssertLessThan(simd_distance(key.vertexDeltas[point] ?? .zero, d), 1e-7, expression.rawValue) }
        }
        XCTAssertEqual(shaped.objects[id]?.figure?.face, wide)
        // And back again.
        for (point, p) in try points(apply(shaped.faceCommand(.init(.anime), on: id), shaped), id) { XCTAssertLessThan(simd_distance(p, plain[point]!), 1e-7) }

        // A point that somebody moved stays moved.
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), first = try XCTUnwrap(plain.keys.min())
        let places = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) + ($0.id == first ? [0, 0.0004, 0] : .zero) } }
        scene = try apply(.replaceMesh(meshID: data.meshID, newMesh: mesh.rebuildingWithPositions(places).get(), label: "Move"), scene)
        let moved = try points(apply(scene.faceCommand(wide, on: id), scene), id)
        XCTAssertEqual(moved[first]!.y - now[first]!.y, 0.0004, accuracy: 1e-7)
    }

    func testClosedLidsCoverTheEyes() throws {
        for detail in [CharacterBody.Detail.medium, .high] {
            for shape in detail == .high ? [FaceShape.Preset.fighter.face] : [FaceShape(.anime), FaceShape.Preset.fighter.face, FaceShape(.anime, [.eyeHeight: 1]), FaceShape(.anime, [.eyeWidth: 1, .eyeTilt: 1])] {
                let made = try CharacterBody(.hero, detail: detail, face: shape).make(name: "A")
                var at = withExtendedLifetime(made.mesh) { Dictionary(uniqueKeysWithValues: made.mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) }) }
                for (expression, deltas) in made.expressions where expression == .eyeBlinkLeft || expression == .eyeBlinkRight { for (id, d) in deltas { at[id]! += d } }
                let form = DetailedBody.FaceForm(shape), u = 1.7 * 0.135, chin = 1.7 - u, skin = try XCTUnwrap(made.slots.firstIndex(of: .skin))
                // Seen from the front, skin or lashes lie before the ball everywhere between the corners.
                let covers = Set([skin, made.slots.firstIndex(of: .lashes)!])
                let triangles = withExtendedLifetime(made.mesh) { made.mesh.faces.filter { covers.contains(Int($0.materialSlot)) }.flatMap { f -> [[SIMD3<Double>]] in
                    let p = made.mesh.corners[Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)].map { at[$0.vertexID]! }
                    return (1..<(p.count - 1)).map { [p[0], p[$0], p[$0 + 1]] }
                } }.filter { t in t.contains { $0.x > 0 && $0.z > 0 && abs($0.y - chin - form.eye.y * u) < u * 0.2 } }
                for s in stride(from: -0.85, through: 0.85, by: 0.17) {
                    for t in [0.25, 0.5, 0.75] {
                        let y = form.eye.bottom(s) + (form.eye.top(s) - form.eye.bottom(s)) * t, on = form.eye.onBall(s * form.eye.wide, y, 1.012), q = SIMD3(on.x * u, chin + on.y * u, on.z * u)
                        let front = triangles.compactMap { t -> Double? in
                            let (a, b, c) = (t[0], t[1], t[2]), area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
                            guard abs(area) > 1e-14 else { return nil }
                            let wa = ((b.x - q.x) * (c.y - q.y) - (c.x - q.x) * (b.y - q.y)) / area, wb = ((c.x - q.x) * (a.y - q.y) - (a.x - q.x) * (c.y - q.y)) / area
                            return wa >= -1e-6 && wb >= -1e-6 && wa + wb <= 1 + 1e-6 ? wa * a.z + wb * b.z + (1 - wa - wb) * c.z : nil
                        }.max()
                        XCTAssertGreaterThan(front ?? -1, q.z, "\(detail) \(shape) at \(s), \(t)")
                    }
                }
            }
        }
    }

    func testTheLightsStayWhenTheEyesTurn() throws {
        let made = try CharacterBody(.hero, detail: .medium, face: .init(.anime)).make(name: "A")
        func points(_ part: CharacterBody.Part) -> Set<UInt64> {
            let slot = made.slots.firstIndex(of: part)!
            return withExtendedLifetime(made.mesh) { Set(made.mesh.faces.filter { Int($0.materialSlot) == slot }.flatMap { f in made.mesh.corners[Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)].map(\.vertexID) }) }
        }
        let lights = points(.glints), pupils = points(.pupils)
        for (expression, deltas) in made.expressions where expression.rawValue.hasPrefix("eyeLook") {
            XCTAssertTrue(lights.isDisjoint(with: deltas.keys), expression.rawValue)
            XCTAssertFalse(pupils.isDisjoint(with: deltas.keys), expression.rawValue)
        }
    }

    func testTheBlushIsPaintedOnTheCheeksAndStaysWhenTheFaceChanges() throws {
        let (scene, id) = try figure(), shaped = try apply(scene.faceCommand(.init(.anime, [.jaw: 1]), on: id), scene)
        for state in [scene, shaped] {
            let mesh = try XCTUnwrap(state.objects[id]?.kind.meshData.flatMap { state.meshes[$0.meshID] }), colors = try XCTUnwrap(mesh.cornerColors())
            // Skin is the first color of a figure. The irises are painted as well.
            let skin = mesh.faces.filter { $0.materialSlot == 0 }.flatMap { Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount) }, painted = skin.map { colors[$0] }.filter { $0 != .one }
            XCTAssertGreaterThan(painted.count, 40)
            XCTAssertLessThan(painted.count, colors.count / 20)
            // Blush leaves the red alone, and the soft shade beside the nose and under the lids takes a little of everything.
            XCTAssertTrue(painted.allSatisfy { $0.x > 0.7 && $0.x <= 1 && $0.w == 1 && $0.y > 0.5 && $0.y <= 1 && $0.z > 0.5 && $0.z <= 1 })
            XCTAssertGreaterThan(painted.filter { $0.x > 0.995 && $0.y < 0.92 }.count, 20)
        }
        XCTAssertNil(try CharacterBody(.hero, detail: .medium).make(name: "A").mesh.cornerColors())
    }

    func testEditingFaceRefreshesGeneratedPaintWithoutLosingHandPaint() throws {
        let (scene, id) = try figure()
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let original = try XCTUnwrap(scene.meshes[data.meshID])
        let layer = try XCTUnwrap(original.renderColorLayerID)
        let before = try XCTUnwrap(original.cornerColors(layerID: layer))
        let changes = FaceShape(.anime, [.blush: 1, .lipColor: 1, .highlight: 1])
        let fresh = try CharacterBody(.hero, detail: .medium, face: changes).make(name: "A")
        let target = try XCTUnwrap(fresh.mesh.cornerColors())
        XCTAssertEqual(before.count, target.count)
        let changed = before.indices.filter { before[$0] != target[$0] }
        XCTAssertGreaterThan(changed.count, 10)
        let own = try XCTUnwrap(changed.first)
        var painted = before
        painted[own] = [0.47, 0.14, 0.37, 0.75]
        let mesh = try original.replacingColorLayer(layer, colors: painted).addingColorLayer(name: "Artist")
        let input = try apply(.replaceMesh(meshID: data.meshID, newMesh: mesh, label: "Paint"), scene)
        let result = try apply(input.faceCommand(changes, on: id), input)
        let after = try XCTUnwrap(result.meshes[data.meshID])
        let colors = try XCTUnwrap(after.cornerColors(layerID: layer))
        XCTAssertEqual(colors[own], painted[own])
        XCTAssertEqual(after.colorLayers.map { $0.name }, ["Face Paint", "Artist"])
        XCTAssertEqual(after.renderColorLayerID, mesh.renderColorLayerID)
        XCTAssertTrue(changed.dropFirst().allSatisfy { colors[$0] == target[$0] })
        let reset = try apply(result.faceCommand(.init(.anime), on: id), result)
        XCTAssertTrue(reset.meshes[data.meshID]?.cornerColors(layerID: layer) == painted)
    }

    func testBlushAndLipColorCanBeTakenAway() throws {
        func paint(_ settings: [FaceShape.Setting: Double], _ part: CharacterBody.Part) throws -> Float {
            let made = try CharacterBody(.hero, detail: .medium, face: .init(.anime, settings)).make(name: "A"), slot = try XCTUnwrap(made.slots.firstIndex(of: part))
            let colors = try XCTUnwrap(made.mesh.cornerColors())
            return made.mesh.faces.filter { Int($0.materialSlot) == slot }.flatMap { Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount) }.map { 1 - colors[$0].y }.max() ?? 0
        }
        XCTAssertGreaterThan(try paint([.blush: 1], .skin), try paint([.blush: -1], .skin) + 0.1)
        XCTAssertGreaterThan(try paint([.lipColor: 1], .lips), 0.4)
        XCTAssertLessThan(try paint([.lipColor: -1], .lips), 0.02)
    }

    func testDefiantPaintTracksHighlightsAndShading() throws {
        let face = FaceShape.Preset.defiant.face
        var bare = face
        bare[.highlight] = 0
        bare[.noseShade] = 0
        bare[.lashes] = 0
        func tones(_ shape: FaceShape) throws -> (skin: Float, glints: [SIMD4<Float>]) {
            let made = try CharacterBody(.hero, detail: .medium, face: shape).make(name: "A")
            let mesh = made.mesh
            let colors = try XCTUnwrap(mesh.cornerColors())
            let skin = try XCTUnwrap(made.slots.firstIndex(of: .skin))
            let glints = try XCTUnwrap(made.slots.firstIndex(of: .glints))
            var darkest: Float = 1
            var highlights = [SIMD4<Float>]()
            for face in mesh.faces {
                let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
                if face.materialSlot == skin {
                    for i in start..<end { darkest = min(darkest, colors[i].x) }
                } else if face.materialSlot == glints {
                    highlights.append(contentsOf: colors[start..<end])
                }
            }
            return (darkest, highlights)
        }
        let painted = try tones(face), plain = try tones(bare)
        XCTAssertLessThan(painted.skin, plain.skin)
        XCTAssertTrue(plain.glints.allSatisfy { $0 == .one })
        XCTAssertTrue(painted.glints.contains { $0.x > $0.y && $0.y < 0.7 })
        XCTAssertTrue(painted.glints.contains(.one), "Keep the catchlights in the eyes.")
    }

    func testLooksAreSliders() throws {
        let (scene, id) = try figure()
        XCTAssertEqual(scene.faceLook(of: id), .calm)
        let fierce = try apply(scene.faceLookCommand(.fierce, on: id), scene)
        XCTAssertEqual(fierce.faceLook(of: id), .fierce)
        let data = try XCTUnwrap(fierce.objects[id]?.kind.meshData), moved = data.faceControls.filter { $0.value != .zero }
        XCTAssertEqual(moved.map(\.name), ["Fierce"])
        XCTAssertTrue(moved[0].links.contains { $0.direction.amount(moved[0].value) * $0.amount == 1 && data.shapeKeys.key($0.shapeKeyID)?.name == "browDownLeft" })
        XCTAssertEqual(try apply(fierce.faceLookCommand(.calm, on: id), fierce).faceLook(of: id), .calm)
        XCTAssertThrowsError(try scene.faceLookCommand(.smirk, amount: 2, on: id))
    }

    func testSettingsSurviveCodingCopyingAndRefuseWhatTheyDoNotKnow() throws {
        let (scene, id) = try figure(), shaped = try apply(scene.faceCommand(.init(.anime, [.chin: 0.5]), on: id), scene)
        XCTAssertNotEqual(scene.semanticHash(), shaped.semanticHash())
        let object = try XCTUnwrap(shaped.objects[id]), back = try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(object))
        XCTAssertEqual(back.figure, object.figure)
        XCTAssertThrowsError(try JSONDecoder().decode(FaceShape.self, from: Data(#"{"style":"anime","settings":{"ears":1}}"#.utf8)))
        let copy = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [id], linked: false), to: shaped, selection: .init()).get().snapshot
        XCTAssertEqual(copy.objects.values.filter { $0.figure == object.figure }.count, 2)
        let empty = DocumentSnapshot.makeEmpty(name: "B"), plain = try empty.characterCommand(CharacterBody(.hero), name: "Hero", moves: .init(moves: []))
        let other = try apply(plain.command, empty), hero = try XCTUnwrap(other.objects.values.first { $0.kind.meshData != nil })
        XCTAssertNil(hero.figure)
        XCTAssertThrowsError(try other.faceCommand(.init(.anime), on: hero.id))
    }
}
