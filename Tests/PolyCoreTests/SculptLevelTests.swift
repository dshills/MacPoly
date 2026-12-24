import PolyCore
import XCTest
import simd

/// Face sets and masks where detail levels, hidden parts and saved records meet.
final class SculptLevelTests: XCTestCase {
    private typealias V = SIMD3<Double>
    private let bits: UInt32 = 0xFFFF00, hidden: UInt32 = 1 << 24
    private let cage = MeshHandle.cube(size: V(2, 2, 2))

    /// Four levels with one set per side of the cube, numbered 1 to 6.
    private func sides(active: Int = 4) throws -> MultiresSculpt {
        let sculpt = try MultiresSculpt(cage: cage, levels: 4)
        return try sculpt.settingFaceSetValues((0..<sculpt.activeMesh.faceCount).map { UInt32($0 >> 8 + 1) << 8 }).switching(to: active, cage: cage)
    }
    private func apply(_ sculpt: MultiresSculpt, _ action: FaceSetAction) throws -> MultiresSculpt {
        guard case .setMultires(_, let result?) = try surface(sculpt).editing(action) else { throw PolyCoreError.invalidOperation("Unexpected command") }
        return result
    }
    private func surface(_ sculpt: MultiresSculpt) -> SculptSurface { SculptSurface(meshID: cage.meshID, base: cage, sculpt: sculpt) }
    private func center(_ mesh: MeshHandle, _ face: Int) -> V {
        let index = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) }), f = mesh.faces[face]
        return (f.cornerStart..<(f.cornerStart + f.cornerCount)).reduce(V.zero) { $0 + index[mesh.corners[Int($1)].vertexID]! } / Double(f.cornerCount)
    }
    /// Paints the face under the brush. A tiny radius paints only that one.
    private func paint(_ sculpt: MultiresSculpt, face: Int, radius: Double = 0.001, set: UInt32? = nil) throws -> (MultiresSculpt, UInt32) {
        let stroke = try SculptStroke(.levels(sculpt, cage: cage), brush: MultiresBrush(kind: .faceSet, radius: radius, strength: 1), faceSet: set)
        let p = center(sculpt.activeMesh, face)
        try stroke.run([SculptSample(position: p, normal: simd_normalize(p))], view: nil)
        guard case .levels(let result) = try stroke.finish() else { throw PolyCoreError.invalidOperation("Unexpected result") }
        return (result, stroke.faceSet)
    }
    private func sets(_ sculpt: MultiresSculpt, at level: Int) throws -> [UInt32] {
        try sculpt.switching(to: level, cage: cage).faceSetValues
    }

    // MARK: Edits on a coarse level

    func testHidingOnACoarseLevelKeepsFineSets() throws {
        let (painted, small) = try paint(sides(), face: 5)
        XCTAssertEqual(small, 7)
        let before = painted.faceSetValues
        XCTAssertEqual(before.filter { $0 == 7 << 8 }.count, 1)
        let coarse = try painted.switching(to: 2, cage: cage)
        XCTAssertFalse(coarse.faceSetValues.contains(7 << 8), "Too small to show on this level")

        let without = try apply(coarse, .hide(2))
        for level in 3...4 {
            let old = try sets(painted, at: level)
            XCTAssertEqual(try sets(without, at: level), old.map { $0 == 2 << 8 ? $0 | hidden : $0 })
        }
        XCTAssertEqual(try sets(apply(without, .showAll), at: 4), before)
        let two = try apply(without, .hide(3))
        for level in 1...4 { XCTAssertEqual(try sets(apply(two, .show(2)), at: level), try sets(two, at: level).map { $0 & bits == 2 << 8 ? 2 << 8 : $0 }) }
        XCTAssertEqual(try sets(apply(coarse, .isolate(2)), at: 4), before.map { $0 == 2 << 8 ? $0 : $0 | hidden })
        XCTAssertEqual(try sets(apply(coarse, .remove(1)), at: 4), before.map { $0 == 1 << 8 ? 0 : $0 })
        for level in 1...4 { XCTAssertTrue(try sets(apply(coarse, .clear), at: level).allSatisfy { $0 == 0 }) }
        // Dividing the surface again starts over on every level.
        for level in 1...4 { XCTAssertTrue(try sets(apply(coarse, .fromParts), at: level).allSatisfy { $0 == 1 << 8 }) }
    }

    func testPaintingOnACoarseLevelChangesOnlyThatPlace() throws {
        let (fine, _) = try paint(sides(), face: 5)
        let coarse = try fine.switching(to: 2, cage: cage)
        // The next set must not join the small one that this level cannot show.
        let (painted, set) = try paint(coarse, face: 40)
        XCTAssertEqual(set, 8)
        XCTAssertEqual(painted.faceSetValues.indices.filter { painted.faceSetValues[$0] == 8 << 8 }, [40])
        XCTAssertEqual(try sets(painted, at: 4), fine.faceSetValues.enumerated().map { $0 >> 4 == 40 ? 8 << 8 : $1 })
        // Hidden parts stay as they are, also when only a finer level shows them.
        let locked = try apply(fine, .hide(7)).switching(to: 2, cage: cage)
        let over = try paint(locked, face: 0).0
        XCTAssertEqual(try sets(over, at: 4)[5], 7 << 8 | hidden)
        XCTAssertEqual(try sets(over, at: 4)[4], 8 << 8)
        // Shrinking moves the border of its own set only.
        let less = try sets(apply(coarse, .shrink(1)), at: 4)
        XCTAssertEqual(less[5], 7 << 8)
        XCTAssertLessThan(less.filter { $0 == 1 << 8 }.count, fine.faceSetValues.filter { $0 == 1 << 8 }.count)
    }

    func testIsolatingASmallSetLeavesCoarseLevelsUsable() throws {
        let alone = try apply(paint(sides(), face: 5).0, .isolate(7))
        XCTAssertEqual(alone.visibleMesh.faceCount, 1)
        // These levels are too coarse to show the set, so they show everything.
        for level in 1...3 {
            let coarse = try alone.switching(to: level, cage: cage)
            XCTAssertEqual(coarse.visibleMesh.faceCount, coarse.activeMesh.faceCount)
        }
        XCTAssertEqual(try sets(alone, at: 4), alone.faceSetValues)
    }

    // MARK: Hidden parts

    func testShrinkingAnIsolatedSetKeepsOthersHidden() throws {
        let isolated = try apply(sides(), .isolate(1)), before = isolated.faceSetValues
        let result = try apply(isolated, .shrink(1)), after = result.faceSetValues
        XCTAssertEqual(result.visibleMesh.faceCount, 196, "One ring of the 16 by 16 side is gone")
        for (a, b) in zip(before, after) where a & hidden != 0 { XCTAssertEqual(a, b) }
        XCTAssertTrue(after.allSatisfy { ($0 & hidden != 0) == ($0 & bits != 1 << 8) })
        // The same on a sculpt without levels.
        let mesh = try isolated.activeMesh.settingFaceSetValues(before)
        guard case .replaceMesh(_, let smaller, _, _) = try SculptSurface(meshID: mesh.meshID, base: mesh, sculpt: nil).editing(.shrink(1)) else { return XCTFail() }
        XCTAssertEqual(smaller.faceSetValues, after)
        // A visible neighbour comes before a hidden one.
        let some = try apply(sides(), .hide(2)), shrunk = try apply(some, .shrink(1)).faceSetValues
        for (a, b) in zip(some.faceSetValues, shrunk) where a & hidden != 0 { XCTAssertEqual(a, b) }
        XCTAssertTrue(zip(some.faceSetValues, shrunk).contains { $0 == 1 << 8 && $1 & hidden == 0 && $1 != 1 << 8 })
    }

    func testMaskToolsLeaveHiddenLevelsAlone() throws {
        var sculpt = try sides(active: 3)
        // A soft mask on sides 1 and 2, then side 2 is hidden.
        let all = sculpt.activeMesh
        let brush = MultiresBrush(kind: .mask, radius: 0.5, strength: 1)
        for face in [5, 69] {
            let p = center(all, face)
            sculpt = try sculpt.applying(brush, samples: [SculptSample(position: p, normal: simd_normalize(p))], cage: cage)
        }
        sculpt = try apply(sculpt, .hide(2))
        let mesh = sculpt.activeMesh
        var covered = Set<UInt64>()
        for (i, face) in mesh.faces.enumerated() where sculpt.faceSetValues[i] & hidden != 0 {
            for k in 0..<Int(face.cornerCount) { covered.insert(mesh.corners[Int(face.cornerStart) + k].vertexID) }
        }
        func mask(_ mesh: MeshHandle) -> [UInt64: Float] { Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.mask) }) }
        let before = mask(mesh)
        XCTAssertTrue(covered.contains { before[$0]! > 0 && before[$0]! < 1 }, "The mask reaches into the hidden part")
        let everything = ScreenOutline(points: ScreenOutline.box(SIMD2(-1, -1), SIMD2(1, 1)), toClip: simd_double4x4(diagonal: SIMD4(0.1, 0.1, -0.1, 1)), eye: SIMD4(0, 0, 1, 0))
        for changed in [try mesh.editingMask(.blur, steps: 3), try mesh.masking(everything, frontOnly: false, erase: false)] {
            let after = mask(changed)
            XCTAssertNotEqual(after, before)
            for id in covered { XCTAssertEqual(after[id], before[id]) }
        }
        // Only the visible part becomes an object: 320 faces, their backs and a wall along the 32 open edges.
        let full = try mesh.settingFaceSetValues(.init(repeating: 0, count: mesh.faceCount)).masking(everything, frontOnly: false, erase: false)
        let part = try sculpt.reshaped(to: full, cage: cage).activeMesh.extractingMask(thickness: 0.05)
        XCTAssertTrue((672...704).contains(part.faceCount), "\(part.faceCount) faces")
    }

    func testClearAndInvertLeaveHiddenPartsAlone() throws {
        var levels = try sides(active: 3)
        for face in [5, 69] {
            let p = center(levels.activeMesh, face)
            levels = try levels.applying(MultiresBrush(kind: .mask, radius: 0.5, strength: 1),
                                         samples: [SculptSample(position: p, normal: simd_normalize(p))], cage: cage)
        }
        levels = try apply(levels, .hide(2))
        let triangles = try levels.activeMesh.commitTriangulate().get().mesh
        XCTAssertEqual(triangles.faces.filter { $0.flags & hidden != 0 }.count, 128)
        for mesh in [levels.activeMesh, triangles] {
            var covered = Set<UInt64>()
            for face in mesh.faces where face.flags & hidden != 0 {
                for k in 0..<Int(face.cornerCount) { covered.insert(mesh.corners[Int(face.cornerStart) + k].vertexID) }
            }
            XCTAssertTrue(mesh.vertices.contains { covered.contains($0.id) && $0.mask > 0 })
            XCTAssertTrue(mesh.vertices.contains { !covered.contains($0.id) && $0.mask > 0 })
            for (cleared, changed) in [(true, try mesh.clearMask().get()), (false, try mesh.invertMask().get())] {
                XCTAssertTrue(zip(mesh.vertices, changed.vertices).allSatisfy { old, new in
                    new.mask == (covered.contains(old.id) ? old.mask : cleared ? 0 : 1 - old.mask)
                }, cleared ? "clear" : "invert")
            }
        }
    }

    func testSetColorsAreThereAfterOpeningAndSwitching() throws {
        let sculpt = try apply(sides(), .hide(2))
        let opened = try MultiresSculpt(cage: cage, record: sculpt.record)
        XCTAssertEqual(opened.visibleMesh.faceSetValues, sculpt.visibleMesh.faceSetValues)
        XCTAssertEqual(Set(opened.visibleMesh.faceSetValues), [1 << 8, 3 << 8, 4 << 8, 5 << 8, 6 << 8])
        let coarse = try sculpt.switching(to: 2, cage: cage)
        XCTAssertEqual(coarse.visibleMesh.faceCount, 80)
        XCTAssertFalse(coarse.visibleMesh.faceSetValues.contains(0))
        XCTAssertFalse(try sides().visibleMesh.faceSetValues.contains(0))
    }

    // MARK: Numbers

    func testNumbersStayWhenAnotherSetIsRemoved() throws {
        var sculpt = try sides()
        let names = Dictionary(uniqueKeysWithValues: surface(sculpt).faceSets.map { ($0.id, $0.name) })
        sculpt = try apply(sculpt, .remove(1))
        XCTAssertEqual(surface(sculpt).faceSets.map(\.id), [2, 3, 4, 5, 6])
        XCTAssertTrue(surface(sculpt).faceSets.allSatisfy { names[$0.id] == $0.name })
        XCTAssertEqual(sculpt.activeMesh.faceSetValues, sculpt.faceSetValues)
        // A stroke with the chosen set 2 paints set 2.
        let (painted, set) = try paint(sculpt, face: 0, set: 2)
        XCTAssertEqual(set, 2)
        XCTAssertEqual(surface(painted).faceSets.first { $0.id == 2 }?.faceCount, 257)
        XCTAssertEqual(surface(painted).faceSets.first { $0.id == 3 }?.faceCount, 256)
        XCTAssertEqual(try paint(painted, face: 1).1, 7)
        // Saving, switching, adding a level and the list of parts keep the numbers.
        let record = try JSONDecoder().decode(MultiresSculpt.Record.self, from: JSONEncoder().encode(painted.record))
        XCTAssertEqual(record, painted.record)
        let opened = try MultiresSculpt(cage: cage, record: record)
        XCTAssertEqual(opened.faceSetValues, painted.faceSetValues)
        XCTAssertEqual(Set(try sets(opened, at: 2)), Set([0, 2, 3, 4, 5, 6].map { $0 << 8 }))
        let extended = try opened.subdivided(cage: cage)
        XCTAssertEqual(surface(extended).faceSets.map(\.id), [2, 3, 4, 5, 6])
        let region = try XCTUnwrap(opened.current?.faceSets.first)
        let listed = try opened.settingFaceSet(region.name, indices: region.faces, hidden: true, cage: cage)
        XCTAssertEqual(listed.faceSetValues.map { $0 & bits }, opened.faceSetValues)
        let added = try opened.settingFaceSet("Ear", indices: [1], hidden: false, cage: cage)
        XCTAssertEqual(surface(added).faceSets.last?.name, "Ear")
        XCTAssertEqual(surface(added).faceSets.last?.id, 7)
    }

    func testManyRemovedSetsLeaveRoomForNewOnes() throws {
        let sculpt = try MultiresSculpt(cage: cage, levels: 4)
        let full = try sculpt.settingFaceSetValues((0..<1536).map { $0 < 256 ? UInt32($0 + 1) << 8 : 0 })
        XCTAssertThrowsError(try paint(full, face: 700))
        XCTAssertEqual(try paint(apply(full, .remove(9)), face: 700).1, 9)
    }

    /// Parts that were named before sets had numbers.
    func testNamedPartsKeepTheirRecordAndNumbers() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func json(_ sculpt: MultiresSculpt) throws -> String { String(decoding: try encoder.encode(sculpt.record), as: UTF8.self) }
        func ids(_ sculpt: MultiresSculpt) -> [String: UInt32] { Dictionary(uniqueKeysWithValues: surface(sculpt).faceSets.map { ($0.name, $0.id) }) }
        let parts = try MultiresSculpt(cage: cage, levels: 2)
            .settingFaceSet("Nose", indices: [0, 1], hidden: false, cage: cage)
            .settingFaceSet("Ear", indices: [7], hidden: true, cage: cage)
            .settingFaceSet("Chin", indices: [9], hidden: false, cage: cage)
        XCTAssertFalse(try json(parts).contains("number"))
        XCTAssertEqual(ids(parts), ["Nose": 1, "Ear": 2, "Chin": 3])
        // Opening and saving changes no byte.
        let opened = try MultiresSculpt(cage: cage, record: JSONDecoder().decode(MultiresSculpt.Record.self, from: Data(json(parts).utf8)))
        XCTAssertEqual(try json(opened), try json(parts))

        // Hiding and showing keeps the numbers, and older versions can still read the record.
        let hidden = try opened.settingFaceSet("Nose", indices: [0, 1], hidden: true, cage: cage)
        XCTAssertEqual(ids(hidden), ids(parts))
        XCTAssertFalse(try json(hidden).contains("number"))
        XCTAssertEqual(try json(hidden.settingFaceSet("Nose", indices: [0, 1], hidden: false, cage: cage)), try json(parts))
        XCTAssertFalse(try json(opened.settingFaceSet("Chin", indices: [], hidden: false, cage: cage)).contains("number"))

        // Removing one from the middle would shift the rest, so the numbers are written down.
        let removed = try opened.settingFaceSet("Nose", indices: [], hidden: false, cage: cage)
        XCTAssertEqual(ids(removed), ["Ear": 2, "Chin": 3])
        XCTAssertTrue(removed.record.numbersFaceSets)
        let (painted, _) = try paint(removed, face: 40, set: 2)
        XCTAssertEqual(painted.current?.faceSets.first { $0.name == "Ear" }?.faces, [7, 40])
        XCTAssertEqual(ids(try removed.settingFaceSet("Tail", indices: [20], hidden: false, cage: cage)), ["Ear": 2, "Chin": 3, "Tail": 4])
        XCTAssertEqual(ids(try MultiresSculpt(cage: cage, record: removed.record)), ids(removed))

        // The same when a part on another level comes earlier in the list.
        let both = try opened.switching(to: 1, cage: cage).settingFaceSet("Tail", indices: [20], hidden: false, cage: cage)
        XCTAssertEqual(ids(both), ["Tail": 4])
        XCTAssertEqual(ids(try both.switching(to: 2, cage: cage)), ids(parts))
        let shown = try apply(both, .hide(4))
        XCTAssertEqual(shown.current?.faceSets.map(\.name), ["Tail"])
        XCTAssertEqual(ids(try shown.switching(to: 2, cage: cage)), ids(parts))
    }
}
