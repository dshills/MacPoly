@testable import PolyCore
import PolyGeometry
import XCTest
import simd

final class SurfaceWearTests: XCTestCase {
    // MARK: Masks

    private func texels(_ mesh: MeshHandle, size: Int = 256, bands: Int = 1, _ change: (inout SurfaceWearSampler.Settings) -> Void) throws -> [PGWearTexel] {
        var settings = SurfaceWearSampler.Settings()
        change(&settings)
        let sampler = try SurfaceWearSampler(mesh: mesh, settings: settings)
        var all = [PGWearTexel]()
        for band in 0..<bands {
            let rows = size * band / bands..<size * (band + 1) / bands
            var part = [PGWearTexel](repeating: PGWearTexel(), count: size * rows.count)
            _ = try part.withUnsafeMutableBufferPointer { try sampler.read(slot: nil, size: size, rows: rows, into: $0) }
            all += part
        }
        return all
    }

    /// Distance from a point on the surface of a box to its nearest edge.
    private func edgeDistance(_ p: PGVec3f, half: Double) -> Double {
        let d = [abs(Double(p.x)), abs(Double(p.y)), abs(Double(p.z))].map { half - $0 }.sorted()
        return d[1]
    }

    func testSharpEdgeWearsToTheChosenWidth() throws {
        let cube = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        for width in [0.1, 0.3] {
            let found = try texels(cube) { $0.edgeWidth = width }.filter { $0.corner.0 != .max }
            XCTAssertGreaterThan(found.count, 10_000)
            for t in found {
                let d = edgeDistance(t.position, half: 1)
                if d < width * 0.6 { XCTAssertGreaterThan(t.edge, 0.9, "\(d) of \(width)") }
                if d > width * 1.4 { XCTAssertLessThan(t.edge, 0.1, "\(d) of \(width)") }
                XCTAssertEqual(t.dirt, 0)
            }
            XCTAssertTrue(found.contains { $0.edge > 0.9 } && found.contains { $0.edge < 0.1 })
        }
    }

    func testFlatAndRoundSurfacesHaveNoWear() throws {
        let plane = try texels(.plane()) { $0.edgeWidth = 0.2; $0.dirtWidth = 0.2 }
        XCTAssertLessThan(plane.map(\.edge).max() ?? 1, 0.01)
        XCTAssertLessThan(plane.map(\.dirt).max() ?? 1, 0.01)
        let ball = try MeshHandle.uvSphere().uvSmartUnwrap().get().mesh
        XCTAssertLessThan(try texels(ball) { $0.edgeWidth = 0.1 }.map(\.edge).max() ?? 1, 0.01)
    }

    func testDirtGathersOnlyInTheCreaseAndSameInputGivesSameMasks() throws {
        // A floor and a wall that meet along x = 0.
        let step = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [0, 0, 2], [2, 0, 2], [2, 0, 0], [0, 2, 0], [0, 2, 2]],
                                               faceCornerCounts: [4, 4], faceVertexIndices: [0, 1, 2, 3, 0, 4, 5, 1]).get().mesh.uvSmartUnwrap().get().mesh
        func read(_ bands: Int, seed: UInt32 = 3) throws -> [PGWearTexel] {
            try texels(step, bands: bands) { $0.edgeWidth = 0.3; $0.dirtWidth = 0.4; $0.edgeBreakup = 0.5; $0.dirtBreakup = 0.2; $0.seed = seed }
        }
        let all = try read(1), found = all.filter { $0.corner.0 != .max }
        func mean(_ range: ClosedRange<Double>) -> Double {
            let part = found.filter { range.contains(Double(max($0.position.x, $0.position.y))) && $0.position.z > 0.5 && $0.position.z < 1.5 }
            return part.reduce(0) { $0 + Double($1.dirt) } / Double(max(1, part.count))
        }
        XCTAssertGreaterThan(mean(0...0.06), 0.4)
        XCTAssertLessThan(mean(0.6...1.9), 0.01)
        XCTAssertLessThan(found.map(\.edge).max() ?? 1, 0.01, "A crease is not a worn edge.")
        func values(_ t: [PGWearTexel]) -> [Float] { t.flatMap { [$0.edge, $0.dirt] } }
        XCTAssertEqual(values(all), values(try read(7)), "Bands never change a pixel.")
        XCTAssertNotEqual(values(all), values(try read(1, seed: 4)))
    }

    func testBreakupLeavesHolesAndHasNoSeams() throws {
        let cube = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        let found = try texels(cube, size: 512) { $0.edgeWidth = 0.3; $0.edgeBreakup = 0.8 }.filter { $0.corner.0 != .max }
        let near = found.filter { edgeDistance($0.position, half: 1) < 0.1 }
        let worn = near.filter { $0.edge > 0.5 }.count
        XCTAssertGreaterThan(worn, near.count / 10)
        XCTAssertLessThan(worn, near.count)
        // Points on both sides of the edge x = 1, y = 1 are in different islands and still agree.
        var top = [Int: [Float]](), side = [Int: [Float]]()
        for t in found {
            let key = Int((Double(t.position.z) + 1) * 25)
            if t.position.y > 0.9999, t.position.x > 0.98 { top[key, default: []].append(t.edge) }
            if t.position.x > 0.9999, t.position.y > 0.98 { side[key, default: []].append(t.edge) }
        }
        let shared = Set(top.keys).intersection(side.keys)
        XCTAssertGreaterThan(shared.count, 30)
        let difference = shared.map { k in
            abs(top[k]!.reduce(0, +) / Float(top[k]!.count) - side[k]!.reduce(0, +) / Float(side[k]!.count))
        }.reduce(0, +) / Float(shared.count)
        XCTAssertLessThan(difference, 0.15)
    }

    func testMasksRejectBadInput() {
        for bad in [-1, .nan, .infinity] as [Double] {
            var settings = SurfaceWearSampler.Settings()
            settings.edgeWidth = bad
            XCTAssertThrowsError(try SurfaceWearSampler(mesh: .cube(), settings: settings))
        }
    }

    // MARK: Document

    private struct Scene {
        var doc: DocumentSnapshot
        let a: ObjectID, b: ObjectID, paint: MaterialID
    }

    private func scene() -> Scene {
        var doc = DocumentSnapshot.makeEmpty(name: "Wear")
        let mesh = MeshHandle.cube(), paint = MaterialResource(name: "Paint", baseColorFactor: [0.6, 0.1, 0.1, 1])
        doc.meshes[mesh.meshID] = mesh
        doc.materials[paint.id] = paint
        var ids = [ObjectID]()
        for name in ["A", "B"] {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            ids.append(object.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = ids
        return Scene(doc: doc, a: ids[0], b: ids[1], paint: paint.id)
    }

    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func wear(_ s: Scene, on id: ObjectID, reusing worn: MaterialID = MaterialID()) throws -> DocumentCommand {
        let images = (0..<2).map { ImageResource(name: "\($0)", format: .png, width: 1, height: 1, encodedBytes: Data([UInt8($0)])) }
        let material = SurfaceWear.wornMaterial(from: try XCTUnwrap(s.doc.materials[s.paint]), id: worn, name: "Worn", baseColor: images[0].id,
                                                metallicRoughness: images[1].id, uvLayerID: nil)
        let record = SurfaceWear(recipe: SurfaceWearPreset.paintedMetal.recipe(size: 2),
                                 slots: [.init(index: 0, original: s.paint, worn: worn, images: images.map(\.id))], slotCount: 1, uvLayerID: 0, source: "x")
        return .setSurfaceWear(objectID: id, wear: record, materials: [material], images: images)
    }

    func testApplyLeavesOthersAloneAndRemovalRestoresTheDocument() throws {
        let s = scene()
        let worn = try apply(wear(s, on: s.a), s.doc)
        let id = try XCTUnwrap(worn.objects[s.a]?.surfaceWear?.slots.first?.worn)
        XCTAssertEqual(worn.objects[s.a]?.kind.meshData?.materialSlots, [id])
        XCTAssertEqual(worn.objects[s.b], s.doc.objects[s.b])
        XCTAssertEqual(worn.materials[s.paint], s.doc.materials[s.paint])
        XCTAssertNotEqual(worn.semanticHash(), s.doc.semanticHash())
        let back = try apply(.setSurfaceWear(objectID: s.a, wear: nil, materials: [], images: []), worn)
        XCTAssertEqual(back.semanticHash(), s.doc.semanticHash())
        XCTAssertEqual(back.materials, s.doc.materials)
        XCTAssertTrue(back.images.isEmpty)
    }

    func testOriginalSurvivesCleanupAndDeletion() throws {
        let s = scene()
        var doc = try apply(wear(s, on: s.a), s.doc)
        doc = try apply(.deleteObjects(objectIDs: [s.b], keepChildren: false), doc)
        XCTAssertTrue(doc.referencedMaterials().contains(s.paint))
        XCTAssertEqual(doc.objectsUsingMaterial(s.paint), [s.a])
        XCTAssertThrowsError(try apply(.deleteMaterial(materialID: s.paint), doc))
        XCTAssertEqual(try apply(.setSurfaceWear(objectID: s.a, wear: nil, materials: [], images: []), doc).objects[s.a]?.kind.meshData?.materialSlots, [s.paint])
    }

    func testDuplicateSharesUntilOneIsRemoved() throws {
        let s = scene()
        let doc = try apply(.duplicateObjects(objectIDs: [s.a], linked: true, offset: .zero), try apply(wear(s, on: s.a), s.doc))
        let copy = try XCTUnwrap(doc.objectOrder.first { ![s.a, s.b].contains($0) })
        XCTAssertEqual(doc.objects[copy]?.surfaceWear, doc.objects[s.a]?.surfaceWear)
        let worn = try XCTUnwrap(doc.objects[copy]?.surfaceWear?.slots[0].worn)
        // Its material is shared now, so the first object may not rewrite it.
        XCTAssertThrowsError(try apply(wear(s, on: s.a, reusing: worn), doc))
        let back = try apply(.setSurfaceWear(objectID: s.a, wear: nil, materials: [], images: []), doc)
        XCTAssertNotNil(back.materials[worn])
        XCTAssertEqual(back.images.count, 2)
        XCTAssertEqual(back.objects[copy]?.kind.meshData?.materialSlots, [worn])
    }

    func testAnotherMaterialBecomesTheNewOriginal() throws {
        let s = scene(), other = MaterialResource(name: "Other")
        var doc = try apply(.createMaterial(material: other), try apply(wear(s, on: s.a), s.doc))
        doc = try apply(.assignMaterial(objectID: s.a, slotIndex: 0, materialID: other.id), doc)
        let slot = try XCTUnwrap(doc.objects[s.a]?.surfaceWear?.slots.first)
        XCTAssertNil(slot.worn)
        XCTAssertEqual(slot.original, other.id)
        XCTAssertEqual(doc.unwornMaterialID(objectID: s.a, slot: 0), other.id)
        // Picking another object's worn material leads back to what it covers.
        let picked = try apply(wear(s, on: s.a), s.doc)
        let worn = try XCTUnwrap(picked.objects[s.a]?.surfaceWear?.slots[0].worn)
        let shared = try apply(.assignMaterial(objectID: s.b, slotIndex: 0, materialID: worn), picked)
        XCTAssertEqual(shared.unwornMaterialID(objectID: s.b, slot: 0), s.paint)
    }

    func testLibraryCarriesOriginalsUnderNewIdentities() throws {
        let s = scene(), source = try apply(wear(s, on: s.a), s.doc), shot = DocumentSnapshot.makeEmpty()
        let plan = try LibraryService.prepare(.link, source: source, path: "Library.macpoly", destination: shot, resolutions: [:])
        let merged = try apply(plan.command(), shot)
        let object = try XCTUnwrap(merged.objects.values.first { $0.surfaceWear != nil })
        let slot = try XCTUnwrap(object.surfaceWear?.slots.first), original = try XCTUnwrap(slot.original)
        XCTAssertNotEqual(original, s.paint)
        XCTAssertEqual(merged.materials[original]?.baseColorFactor, s.doc.materials[s.paint]?.baseColorFactor)
        XCTAssertEqual(object.kind.meshData?.materialSlots, [slot.worn])
        XCTAssertTrue(slot.images.allSatisfy { merged.images[$0] != nil })
        XCTAssertNoThrow(try merged.validateSurfaceWear())
    }

    func testBadRecordsAreRefused() throws {
        let s = scene()
        guard case .setSurfaceWear(_, let good?, let materials, let images) = try wear(s, on: s.a) else { return XCTFail() }
        func refused(_ change: (inout SurfaceWear) -> Void, _ line: UInt = #line) {
            var bad = good
            change(&bad)
            XCTAssertThrowsError(try apply(.setSurfaceWear(objectID: s.a, wear: bad, materials: materials, images: images), s.doc), line: line)
        }
        refused { $0.recipe.edges = nil; $0.recipe.dirt = nil }
        refused { $0.recipe.edges?.width = 0 }
        refused { $0.recipe.edges?.amount = .nan }
        refused { $0.recipe.dirt?.breakup = 1.1 }
        refused { $0.recipe.dirt?.color.x = -0.1 }
        refused { $0.recipe.wornMetalness = 2 }
        refused { $0.recipe.resolution = 1000 }
        refused { $0.slots = [] }
        refused { $0.slots[0].original = MaterialID() }
        refused { $0.source = String(repeating: "x", count: 200) }
        XCTAssertThrowsError(try apply(.setSurfaceWear(objectID: s.a, wear: nil, materials: [], images: []), s.doc))
        XCTAssertThrowsError(try apply(.setSurfaceWear(objectID: ObjectID(), wear: good, materials: materials, images: images), s.doc))
    }

    func testPresetsAreValidAtEverySize() throws {
        for preset in SurfaceWearPreset.allCases {
            for size in [0, 1e-9, 0.02, 1, 40, 1e9, .nan] { try preset.recipe(size: size).validate() }
        }
        XCTAssertEqual(SurfaceWearPreset.paintedMetal.recipe(size: 1).edges?.width ?? 0, 0.02, accuracy: 1e-12)
    }

    func testSourceFollowsShapeAndOriginalButNotNames() throws {
        let s = scene(), cube = MeshHandle.cube(), paint = try XCTUnwrap(s.doc.materials[s.paint])
        func source(_ mesh: MeshHandle, _ material: MaterialResource?) throws -> String {
            try SurfaceWear.source(mesh: mesh, layers: [mesh.renderUVLayerID], originals: [(0, material)], images: [:])
        }
        let start = try source(cube, paint)
        XCTAssertEqual(start, try source(.cube(), paint.copy(id: MaterialID(), name: "Renamed")))
        XCTAssertNotEqual(start, try source(.cube(size: [2, 2, 2.01]), paint))
        XCTAssertNotEqual(start, try source(cube.uvSmartUnwrap().get().mesh, paint))
        var changed = paint
        changed.roughnessFactor = 0.51
        XCTAssertNotEqual(start, try source(cube, changed))
        XCTAssertNotEqual(start, try source(cube, nil))
    }

    // MARK: - Dust, drips, fingerprints and wetness

    /// A table: a wide top on a narrow block, so that something lies in shelter.
    private func table() throws -> MeshHandle {
        var positions = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()
        for (size, y) in [(SIMD3(0.4, 1.0, 0.4), 0.5), (SIMD3(1.6, 0.2, 1.6), 1.1)] {
            let cube = MeshHandle.cube(size: size), first = UInt32(positions.count)
            let index = Dictionary(uniqueKeysWithValues: cube.vertices.enumerated().map { ($1.id, first + UInt32($0)) })
            positions += cube.vertices.map { SIMD3($0.position.x, $0.position.y + y, $0.position.z) }
            counts += cube.faces.map(\.cornerCount)
            indices += cube.corners.compactMap { index[$0.vertexID] }
        }
        return try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh.uvSmartUnwrap().get().mesh
    }

    private func mean(_ all: [PGWearTexel], _ value: KeyPath<PGWearTexel, Float>, where keep: (PGWearTexel) -> Bool) -> Double {
        let chosen = all.filter { $0.corner.0 != .max && keep($0) }
        return chosen.isEmpty ? .nan : chosen.reduce(0) { $0 + Double($1[keyPath: value]) } / Double(chosen.count)
    }

    func testDustSettlesOnTopAndNotInShelter() throws {
        let mesh = try table()
        let up = try texels(mesh) { $0.dust = 0.8; $0.size = 1.6 }
        let top = mean(up, \.dust) { $0.normal.y > 0.9 && $0.position.y > 1.15 }
        XCTAssertGreaterThan(top, 0.5)
        XCTAssertLessThan(mean(up, \.dust) { $0.normal.y < -0.9 }, 0.01)
        XCTAssertLessThan(mean(up, \.dust) { abs($0.normal.y) < 0.1 }, top * 0.3)
        // Turned on its head, the other side gathers it.
        let down = try texels(mesh) { $0.dust = 0.8; $0.size = 1.6; $0.up = [0, -1, 0] }
        XCTAssertGreaterThan(mean(down, \.dust) { $0.normal.y < -0.9 && $0.position.y > 0.5 }, 0.3)
        XCTAssertLessThan(mean(down, \.dust) { $0.normal.y > 0.9 && $0.position.y > 1.15 }, 0.01)
    }

    func testDripsStartAtLedgesAndFadeOnTheWayDown() throws {
        let mesh = try MeshHandle.cube(size: [1, 1, 1]).uvSmartUnwrap().get().mesh
        let all = try texels(mesh, size: 512) { $0.drips = 0.7; $0.size = 1 }
        let high = mean(all, \.drips) { abs($0.normal.y) < 0.1 && $0.position.y > 0.35 }, low = mean(all, \.drips) { abs($0.normal.y) < 0.1 && $0.position.y < -0.1 }
        XCTAssertGreaterThan(high, 0.1)
        XCTAssertLessThan(low, high * 0.1)
        XCTAssertEqual(mean(all, \.drips) { abs($0.normal.y) > 0.9 }, 0)
        let light = try texels(mesh, size: 512) { $0.drips = 0.2; $0.size = 1 }
        XCTAssertLessThan(mean(light, \.drips) { abs($0.normal.y) < 0.1 }, mean(all, \.drips) { abs($0.normal.y) < 0.1 } * 0.6)
    }

    func testFingerprintsKeepTheirSizeAndWaterGrowsToCoverEverythingOpen() throws {
        let mesh = try MeshHandle.cube(size: [0.2, 0.2, 0.2]).uvSmartUnwrap().get().mesh
        let prints = try texels(mesh, size: 512) { $0.fingerprints = 1; $0.size = 0.2; $0.fingertip = 0.017 }
        let marked = mean(prints, \.prints) { _ in true }
        XCTAssertGreaterThan(marked, 0.02)
        XCTAssertLessThan(marked, 0.5)
        XCTAssertTrue(prints.contains { $0.prints > 0.6 })
        var before = -1.0
        for amount in [0.2, 0.5, 0.8, 1] {
            let wet = try texels(mesh) { $0.wetness = amount; $0.size = 0.2 }, all = mean(wet, \.wetness) { _ in true }
            XCTAssertGreaterThan(all, before)
            XCTAssertGreaterThanOrEqual(mean(wet, \.wetness) { $0.normal.y > 0.9 }, all)
            before = all
        }
        XCTAssertGreaterThan(before, 0.95)
    }

    func testWeatherIsTheSameInAnyBandsAndRefusesImpossibleSettings() throws {
        let mesh = try table()
        func read(_ bands: Int) throws -> [Float] {
            try texels(mesh, size: 128, bands: bands) { $0.dust = 0.5; $0.drips = 0.5; $0.fingerprints = 0.5; $0.wetness = 0.5; $0.size = 1.6 }
                .flatMap { [$0.dust, $0.drips, $0.prints, $0.wetness] }
        }
        XCTAssertEqual(try read(1), try read(4))
        for change: (inout SurfaceWearSampler.Settings) -> Void in [{ $0.dust = 2 }, { $0.drips = -.infinity }, { $0.wetness = .nan },
                                                                     { $0.dust = 1; $0.up = .zero }, { $0.fingerprints = 1; $0.fingertip = 0 }, { $0.drips = 1; $0.size = .nan }] {
            XCTAssertThrowsError(try texels(mesh, size: 64, change))
        }
        XCTAssertThrowsError(try SurfaceWear.Recipe(dust: 0).validate())
        XCTAssertThrowsError(try SurfaceWear.Recipe(dust: 1.5).validate())
        XCTAssertNoThrow(try SurfaceWear.Recipe(wetness: 0.4).validate())
        let plain = String(decoding: try JSONEncoder().encode(SurfaceWearPreset.wood.recipe(size: 1)), as: UTF8.self)
        XCTAssertFalse(plain.contains("dust") || plain.contains("wetness"), "Older recipes are written as before.")
    }
}
