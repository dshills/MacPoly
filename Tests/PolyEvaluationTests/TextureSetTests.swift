import PolyCore
@testable import PolyEvaluation
import PolyGeometry
import XCTest
import simd

final class TextureSetTests: XCTestCase {
    private typealias Image = PolyCore.ImageResource

    // MARK: - Making scenes

    private func image(_ name: String, _ size: Int = 64, srgb: Bool = false, _ pixel: (Int, Int) -> SIMD4<UInt8>) throws -> Image {
        var data = Data(capacity: size * size * 4)
        for y in 0..<size { for x in 0..<size { let p = pixel(x, y); data.append(contentsOf: [p.x, p.y, p.z, p.w]) } }
        return Image(name: name, format: .png, width: size, height: size,
                     encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: data, width: size, height: size, isSRGB: srgb).get())
    }

    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty(name: "Set")

        @discardableResult mutating func add(_ name: String, _ mesh: MeshHandle, _ materials: [MaterialResource?], images: [Image] = [],
                                             at transform: Transform = Transform()) -> ObjectID {
            doc.meshes[mesh.meshID] = mesh
            for material in materials { if let material { doc.materials[material.id] = material } }
            for image in images { doc.images[image.id] = image }
            var object = SceneObject(name: name, collectionID: doc.rootCollectionID,
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: materials.map { $0?.id })))
            object.transform = transform
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
    }

    private func cube() throws -> MeshHandle { try MeshHandle.cube().uvSmartUnwrap().get().mesh }
    private func fresh(_ mesh: MeshHandle) throws -> MeshHandle {
        // The same shape under an identity of its own.
        try withExtendedLifetime(mesh) {
            let index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, UInt32($0)) })
            return try MeshHandle.buildFromRaw(positions: mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) },
                                               faceCornerCounts: mesh.faces.map(\.cornerCount), faceVertexIndices: mesh.corners.map { index[$0.vertexID]! },
                                               cornerUVs: mesh.uvCoordinates(layerID: mesh.renderUVLayerID)).get().mesh
        }
    }

    /// One square with its map over the whole image.
    private func plane(_ side: Double = 1, up: Double = 0, cells: Int = 1, scale: Float = 1) throws -> MeshHandle {
        var points = [SIMD3<Double>](), uvs = [SIMD2<Float>](), index = [UInt32]()
        for y in 0...cells { for x in 0...cells { points.append([side * (Double(x) / Double(cells) - 0.5), up, side * (0.5 - Double(y) / Double(cells))]) } }
        for y in 0..<cells { for x in 0..<cells {
            for (dx, dy) in [(0, 0), (1, 0), (1, 1), (0, 1)] {
                index.append(UInt32((y + dy) * (cells + 1) + x + dx))
                uvs.append(SIMD2(Float(x + dx), Float(y + dy)) / Float(cells) * scale)
            }
        } }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: cells * cells), faceVertexIndices: index,
                                           cornerUVs: uvs).get().mesh
    }

    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func settings(_ size: Int = 512, _ change: (inout TextureSetSettings) -> Void = { _ in }) -> TextureSetSettings {
        var s = TextureSetSettings()
        s.name = "Props"
        s.size = size
        s.padding = 4
        change(&s)
        return s
    }

    // MARK: - Looking at surfaces

    private struct Seen { var values = [SurfaceLook.Value](), normals = [SIMD3<Double>]() }

    /// What an object shows at the middle and near the corners of its triangles, read the way a renderer reads it.
    private func look(_ doc: DocumentSnapshot, _ id: ObjectID, at places: [(Double, Double)] = [(0.34, 0.33), (0.6, 0.2), (0.2, 0.6), (0.2, 0.2)]) throws -> Seen {
        let object = try XCTUnwrap(doc.objects[id]), data = try XCTUnwrap(object.kind.meshData), mesh = try XCTUnwrap(doc.meshes[data.meshID])
        let shape = try SurfaceShape(mesh), library = SurfaceImages(doc.images), display = try mesh.triangulateDisplay().get().displayMesh
        var looks = [Int: SurfaceLook](), seen = Seen(), registers = [MaterialIR.Register]()
        for slot in shape.usedSlots {
            looks[slot] = try SurfaceLook((data.materialSlots.indices.contains(slot) ? data.materialSlots[slot] : nil).flatMap { doc.materials[$0] }, slot: slot,
                                          shape: shape, layer: mesh.renderUVLayerID, world: doc.worldMatrix(objectID: id), spacing: 1e-9, library: library,
                                          images: doc.images, purpose: "look")
        }
        withExtendedLifetime(display) {
            // Triangles come sorted by material slot, which changes. The order of the corners stays.
            let index = Array(display.indices)
            for t in stride(from: 0, to: index.count, by: 3).sorted(by: { index[$0..<($0 + 3)].lexicographicallyPrecedes(index[$1..<($1 + 3)]) }) {
                for w in places {
                    var texel = PGWearTexel()
                    texel.corner = (index[t], index[t + 1], index[t + 2])
                    texel.weight = (Float(w.0), Float(w.1), Float(1 - w.0 - w.1))
                    let p = SurfacePoint(texel), look = looks[shape.slots[p.corner.0]]!
                    seen.values.append(look.value(p, registers: &registers))
                    seen.normals.append(look.normal(p))
                }
            }
        }
        return seen
    }

    /// The share of points that differ by more than a little.
    private func difference(_ a: Seen, _ b: Seen, within: Double = 0.03) -> Double {
        XCTAssertEqual(a.values.count, b.values.count)
        var wrong = 0
        for i in a.values.indices {
            let x = a.values[i], y = b.values[i], glow = max(1, x.glow.max())
            if simd_abs(x.color - y.color).max() > within || abs(x.alpha - y.alpha) > within || abs(x.roughness - y.roughness) > within
                || abs(x.metal - y.metal) > within || abs(x.occlusion - y.occlusion) > within || simd_abs(x.glow - y.glow).max() > within * glow
                || simd_dot(a.normals[i], b.normals[i]) < 0.998 { wrong += 1 }
        }
        return Double(wrong) / Double(max(1, a.values.count))
    }

    private func pixels(_ doc: DocumentSnapshot, _ id: ImageID?, srgb: Bool = false) throws -> [UInt8] {
        let image = try XCTUnwrap(id.flatMap { doc.images[$0] })
        return try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb)).bytes
    }

    // MARK: - Combining

    /// Ten props with soft images, bumps, glow, occlusion and factors of their own.
    private func props() throws -> (Scene, [ObjectID]) {
        var scene = Scene(), ids = [ObjectID]()
        for i in 0..<10 {
            let shift = Double(i) * 0.7
            func wave(_ x: Int, _ f: Double) -> Double { 0.5 + 0.4 * sin(Double(x) / 64 * 2 * .pi * f + shift) }
            func byte(_ v: Double) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
            let color = try image("Color \(i)", srgb: true) { x, y in [byte(wave(x, 1)), byte(wave(y, 1)), byte(wave(x + y, 1)), 255] }
            let finish = try image("Finish \(i)") { x, y in [byte(wave(y, 1)), byte(wave(x, 1)), byte(wave(y, 1)), 255] }
            let bump = try image("Bump \(i)") { x, y in
                let n = simd_normalize(SIMD3(0.4 * sin(Double(x) / 64 * 2 * .pi + shift), 0.3 * cos(Double(y) / 64 * 2 * .pi), 1))
                return [byte(n.x * 0.5 + 0.5), byte(n.y * 0.5 + 0.5), byte(n.z * 0.5 + 0.5), 255]
            }
            var material = MaterialResource(name: "Prop \(i)", baseColorFactor: [1, 0.8, 0.6, 1], metallicFactor: 0.7, roughnessFactor: 0.9)
            material.baseColorTexture = TextureBinding(imageID: color.id)
            if i % 3 != 2 { material.metallicRoughnessTexture = TextureBinding(imageID: finish.id) }
            if i % 2 == 0 { material.occlusionTexture = TextureBinding(imageID: finish.id); material.occlusionStrength = 0.8 }
            if i % 2 == 1 { material.normalTexture = TextureBinding(imageID: bump.id); material.normalScale = 0.8 }
            if i == 4 { material.emissiveTexture = TextureBinding(imageID: color.id); material.emissiveFactor = [3, 2, 1] }
            let turn = Quatd(axis: simd_normalize([1, 2, 3]), angleRadians: Double(i))
            ids.append(scene.add("Prop \(i)", try fresh(cube()), [material], images: [color, finish, bump],
                                 at: Transform(translation: [Double(i) * 3, 0, 0], rotation: turn, scale: SIMD3(repeating: 1 + Double(i % 3) * 0.5))))
        }
        return (scene, ids)
    }

    /// Soft edges end up in the normal map with the same directions that the live view shows, on stretched boxes too.
    func testSoftEdgesAreBakedAsTheyLook() throws {
        for scale: SIMD3<Double> in [.one, [2, 0.5, 1]] {
            var scene = Scene(), wood = MaterialResource(name: "Wood", baseColorFactor: [0.5, 0.3, 0.2, 1], roughnessFactor: 0.5)
            wood.softEdges = 0.03
            let turn = Quatd(axis: simd_normalize([1, 2, 3]), angleRadians: 0.7)
            let id = scene.add("Crate", try fresh(cube()), [wood], at: Transform(rotation: turn, scale: scale))
            let after = try apply(TextureSetMaker.combine([id], settings: settings(1024), in: scene.doc).command, scene.doc)
            // Along the edges of each triangle, where the rounding is.
            var places = [(Double, Double)]()
            for away in [0.004, 0.012, 0.02, 0.03] {
                for t in stride(from: 0.02, to: 0.98, by: 0.06) {
                    let a = (1 - away) * t, b = (1 - away) * (1 - t)
                    places += [(away, a), (a, away), (a, b)]
                }
            }
            let live = try look(scene.doc, id, at: places).normals, baked = try look(after, id, at: places).normals
            var plain = scene.doc
            plain.materials[wood.id]?.softEdges = 0
            let flat = try look(plain, id, at: places).normals
            func gap(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { acos(min(max(simd_dot(a, b), -1), 1)) * 180 / .pi }
            let turned = live.indices.filter { gap(live[$0], flat[$0]) > 5 }, gaps = turned.map { gap(live[$0], baked[$0]) }.sorted()
            XCTAssertGreaterThan(turned.count, 100)
            print("SOFT EDGES in the map, scale \(scale): \(turned.count) places turn, the map is off by \(gaps[gaps.count / 2]) degrees in the middle, \(gaps[gaps.count * 95 / 100]) at 95 percent, \(gaps.last!) at most")
            XCTAssertLessThan(gaps[gaps.count / 2], 2)
            XCTAssertLessThan(gaps[gaps.count * 95 / 100], 8)
        }
    }

    func testTenPropsShareOneMaterialAndLookTheSame() throws {
        let (scene, ids) = try props()
        var steps = [Double]()
        let result = try TextureSetMaker.combine(ids, settings: settings(768), in: scene.doc) { steps.append($0) }
        let after = try apply(result.command, scene.doc)
        for id in ids {
            XCTAssertEqual(after.objects[id]?.kind.meshData?.materialSlots, [result.materialID])
            XCTAssertEqual(after.objects[id]?.transform, scene.doc.objects[id]?.transform)
            XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id)), 0.02, scene.doc.objects[id]?.name ?? "")
        }
        XCTAssertEqual(result.materialsBefore, 10)
        XCTAssertEqual(Set(result.images.keys), ["color", "surface", "normal", "glow"])
        XCTAssertEqual(after.images.count, scene.doc.images.count + 4)
        XCTAssertEqual(after.materials.count, 11, "The old materials stay in the project.")
        XCTAssertGreaterThan(result.coverage, 0.4)
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(steps.last ?? 0, 1, accuracy: 1e-9)
        guard case .batch(_, let label) = result.command else { return XCTFail("One undo step") }
        XCTAssertEqual(label, "Make Texture Set")
    }

    func testAnObjectTakesItsSharedSetIntoAnotherProject() throws {
        let (scene, ids) = try props()
        let result = try TextureSetMaker.combine(ids, settings: settings(256), in: scene.doc), made = try apply(result.command, scene.doc)
        let used = Set(try XCTUnwrap(made.materials[result.materialID]).referencedImageIDs)
        XCTAssertEqual(used, Set(result.images.values))
        for picked in [[ids[0]], Array(ids.prefix(3))] {
            let empty = DocumentSnapshot.makeEmpty(name: "Other"), paste = try empty.paste(made.copyObjects(picked))
            let after = try apply(paste.command, empty)
            XCTAssertEqual(paste.objects.count, picked.count)
            var materials = Set<MaterialID?>()
            for (old, new) in zip(picked, paste.objects) {
                XCTAssertEqual(after.objects[new]?.name, made.objects[old]?.name)
                materials.formUnion(after.objects[new]?.kind.meshData?.materialSlots ?? [])
                XCTAssertEqual(difference(try look(made, old), try look(after, new)), 0, made.objects[old]?.name ?? "")
            }
            XCTAssertEqual(materials.count, 1, "The copies still share one material.")
            let material = try XCTUnwrap(materials.first.flatMap { $0 }.flatMap { after.materials[$0] })
            XCTAssertEqual(material.referencedImageIDs.count, used.count)
            XCTAssertEqual(after.images.count - empty.images.count, used.count, "Every image comes along, and only once.")
            for id in material.referencedImageIDs { XCTAssertNotNil(after.images[id]) }
            XCTAssertNoThrow(try after.validateLibraryClosure())
        }
    }

    /// A long strip is as wide as the image. The rest of a square would stay empty.
    func testAnImageIsOnlyAsHighAsItsPiecesNeed() throws {
        var scene = Scene(), ids = [ObjectID]()
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.8, 0.2, 0.1, 1]), steel = MaterialResource(name: "Steel", baseColorFactor: [0.4, 0.5, 0.6, 1], metallicFactor: 1)
        for i in 0..<4 {
            let w = i == 0 ? 8.0 : 0.3, h = 0.2
            let plate = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [w, 0, 0], [w, h, 0], [0, h, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                                    cornerUVs: [[0, 0], [Float(w), 0], [Float(w), Float(h)], [0, Float(h)]]).get().mesh
            ids.append(scene.add("Plate \(i)", plate, [i % 2 == 0 ? paint : steel]))
        }
        let square = try TextureSetMaker.combine(ids, settings: settings(1024) { $0.trims = false }, in: scene.doc)
        let flat = try TextureSetMaker.combine(ids, settings: settings(1024), in: scene.doc), after = try apply(flat.command, scene.doc)
        XCTAssertEqual([square.width, square.height], [1024, 1024])
        XCTAssertEqual([flat.width, flat.height], [1024, 64])
        XCTAssertLessThan(square.coverage, 0.05)
        XCTAssertGreaterThan(flat.coverage, square.coverage * 14)
        XCTAssertEqual(flat.pointsPerMeter, square.pointsPerMeter, accuracy: square.pointsPerMeter * 0.03)
        for id in flat.images.values {
            let image = try XCTUnwrap(after.images[id]), decoded = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true))
            XCTAssertEqual([image.width, image.height, decoded.width, decoded.height], [1024, 64, 1024, 64])
        }
        for id in ids {
            XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id)), 0.01)
            let mesh = try XCTUnwrap(after.objects[id]?.kind.meshData.flatMap { after.meshes[$0.meshID] })
            let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: mesh.renderUVLayerID))
            XCTAssertTrue(uv.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }, "\(uv)")
        }
    }

    /// The box around a ring is nearly empty. Its parts lie close together.
    func testImagesAreNoLargerThanThePicturesThatGoIn() throws {
        var scene = Scene(), ids = [ObjectID]()
        for i in 0..<5 {
            let picture = try image("Board \(i)", 512, srgb: true) { x, y in (x / 32 + y / 32 + i) % 2 == 0 ? [200, 120, 60, 255] : [40, 60, 90, 255] }
            var material = MaterialResource(name: "Board \(i)")
            material.baseColorTexture = TextureBinding(imageID: picture.id)
            ids.append(scene.add("Board \(i)", try plane(), [material], images: [picture], at: Transform(translation: [Double(i) * 2, 0, 0])))
        }
        let full = try TextureSetMaker.combine(ids, settings: settings(2048), in: scene.doc)
        let fitted = try TextureSetMaker.combine(ids, settings: settings(2048) { $0.fitsPictures = true }, in: scene.doc)
        XCTAssertEqual(full.width, 2048)
        XCTAssertLessThanOrEqual(fitted.width * fitted.height, 2048 * 1024)
        XCTAssertGreaterThanOrEqual(Double(fitted.width * fitted.height) * fitted.coverage, 5 * 512 * 512 * 0.88)
        let before = try XCTUnwrap(fitted.before), after = try XCTUnwrap(fitted.after)
        XCTAssertEqual([before.count, before.points], [5, 5 * 512 * 512])
        XCTAssertLessThan(after.bytes, try XCTUnwrap(full.after).bytes)
        XCTAssertTrue(fitted.notes.contains { $0.hasPrefix("Pictures before: 5 with 1.3 million points") }, "\(fitted.notes)")
        let made = try apply(fitted.command, scene.doc)
        for id in ids { XCTAssertLessThan(difference(try look(scene.doc, id), try look(made, id), within: 0.1), 0.02) }
        // Nobody knows how many points a pattern needs.
        var wood = MaterialResource(name: "Wood")
        wood.surfacePattern = .woodGrain
        let plank = scene.add("Plank", try plane(), [wood])
        XCTAssertEqual(try TextureSetMaker.combine([plank], settings: settings(1024) { $0.fitsPictures = true }, in: scene.doc).width, 1024)
    }

    func testRingsAreCutOpenOnlyWhenThatHelps() throws {
        func ring(_ inner: Float) throws -> MeshHandle {
            let n = 48, turn = { (i: Int, r: Float) in SIMD2(cos(Float(i) / Float(n) * 2 * .pi), sin(Float(i) / Float(n) * 2 * .pi)) * r }
            let points = (0..<n).map { turn($0, 1) } + (0..<n).map { turn($0, inner) }
            let indices = (0..<n).flatMap { i in [i, (i + 1) % n, n + (i + 1) % n, n + i].map(UInt32.init) }
            return try MeshHandle.buildFromRaw(positions: points.map { SIMD3(Double($0.x), Double($0.y), 0) }, faceCornerCounts: Array(repeating: 4, count: n),
                                               faceVertexIndices: indices, cornerUVs: indices.map { points[Int($0)] }).get().mesh
        }
        var scene = Scene()
        let image = try image("Stripes", srgb: true, { x, y in SIMD4(UInt8(x * 3), UInt8(y * 3), 90, 255) }), paint = MaterialResource(name: "Paint", baseColorTexture: TextureBinding(imageID: image.id))
        let mesh = try ring(0.94), ids = [scene.add("One", mesh, [paint], images: [image]), scene.add("Two", try fresh(mesh), [paint]), scene.add("Three", try ring(0.9), [paint])]
        let whole = try TextureSetMaker.combine(ids, settings: settings(1024) { $0.splits = false }, in: scene.doc)
        let cut = try TextureSetMaker.combine(ids, settings: settings(1024), in: scene.doc), after = try apply(cut.command, scene.doc)
        XCTAssertGreaterThan(cut.coverage, whole.coverage * 2.5, "\(whole.coverage)")
        XCTAssertGreaterThanOrEqual(cut.pointsPerMeter, whole.pointsPerMeter * 0.97)
        XCTAssertTrue(cut.notes.contains { $0.contains("extra seams") }, "\(cut.notes)")
        XCTAssertFalse(whole.notes.contains { $0.contains("extra seams") })
        for id in ids {
            XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id)), 0.03)
            let before = try XCTUnwrap(scene.doc.objects[id]?.kind.meshData.flatMap { scene.doc.meshes[$0.meshID] })
            let now = try XCTUnwrap(after.objects[id]?.kind.meshData.flatMap { after.meshes[$0.meshID] })
            XCTAssertEqual([now.vertexCount, now.faceCount], [before.vertexCount, before.faceCount], "Only the map has new seams.")
        }
        // Two equal rings still share their place.
        let maps = try ids.prefix(2).map { id in try XCTUnwrap(after.objects[id]?.kind.meshData.flatMap { after.meshes[$0.meshID] }.flatMap { $0.uvCoordinates(layerID: $0.renderUVLayerID) }) }
        XCTAssertEqual(maps[0], maps[1])
        // A picture frame of four long faces opens at its corners.
        let outer: [SIMD2<Float>] = [[0, 0], [1, 0], [1, 1], [0, 1]], inner: [SIMD2<Float>] = [[0.02, 0.02], [0.98, 0.02], [0.98, 0.98], [0.02, 0.98]]
        let corners: [SIMD2<Float>] = outer + inner, sides: [UInt32] = [0, 1, 5, 4, 1, 2, 6, 5, 2, 3, 7, 6, 3, 0, 4, 7]
        let places: [SIMD3<Double>] = corners.map { SIMD3(Double($0.x), Double($0.y), 0) }, map: [SIMD2<Float>] = sides.map { corners[Int($0)] }
        let border = try MeshHandle.buildFromRaw(positions: places, faceCornerCounts: [4, 4, 4, 4], faceVertexIndices: sides, cornerUVs: map).get().mesh
        let frame = scene.add("Frame", border, [paint])
        let open = try TextureSetMaker.combine([frame], settings: settings(1024), in: scene.doc)
        XCTAssertTrue(open.notes.contains { $0.contains("extra seams") }, "\(open.notes)")
        XCTAssertGreaterThan(open.coverage, 0.4)
        let plate = try TextureSetMaker.combine([scene.add("Box", try cube(), [paint])], settings: settings(256), in: scene.doc)
        XCTAssertFalse(plate.notes.contains { $0.contains("extra seams") }, "Nothing to gain.")
    }

    func testPiecesOfDifferentObjectsKeepApart() throws {
        let (scene, ids) = try props()
        let result = try TextureSetMaker.combine(ids, settings: settings(512), in: scene.doc), after = try apply(result.command, scene.doc)
        var owner = [Int](repeating: -1, count: 512 * 512), clashes = 0
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: 512 * 512)
        defer { texels.deallocate() }
        for (i, id) in ids.enumerated() {
            let mesh = try XCTUnwrap(after.objects[id]?.kind.meshData.flatMap { after.meshes[$0.meshID] })
            XCTAssertEqual(mesh.uvLayers.count, 2, "The old map stays.")
            XCTAssertEqual(mesh.uvLayers.first { $0.id == mesh.renderUVLayerID }?.name, "Props")
            _ = try SurfaceWearSampler(mesh: mesh).read(slot: nil, size: 512, rows: 0..<512, masks: false, into: texels)
            for t in 0..<(512 * 512) where texels[t].corner.0 != .max {
                if owner[t] >= 0, owner[t] != i { clashes += 1 }
                owner[t] = i
            }
        }
        XCTAssertEqual(clashes, 0)
    }

    func testSeveralSlotsBecomeOne() throws {
        var mesh = try cube()
        let half = withExtendedLifetime(mesh) { mesh.faces.prefix(3).map(\.id) }
        mesh = try mesh.setFaceAttributes(faceIDs: half, materialSlot: 1).get().mesh
        var scene = Scene()
        let red = MaterialResource(name: "Red", baseColorFactor: [1, 0, 0, 1], roughnessFactor: 0.2)
        let blue = MaterialResource(name: "Blue", baseColorFactor: [0, 0, 1, 1], metallicFactor: 1, roughnessFactor: 0.8)
        let id = scene.add("Box", mesh, [red, blue])
        let result = try TextureSetMaker.combine([id], settings: settings(256), in: scene.doc), after = try apply(result.command, scene.doc)
        let made = try XCTUnwrap(after.meshes[mesh.meshID])
        XCTAssertEqual(withExtendedLifetime(made) { Set(made.faces.map(\.materialSlot)) }, [0])
        XCTAssertEqual(difference(try look(scene.doc, id), try look(after, id)), 0)
        XCTAssertNil(result.images["normal"], "Nothing has bumps.")
        XCTAssertNil(result.images["glow"])
        XCTAssertNil(after.materials[result.materialID]?.occlusionTexture)
    }

    func testEqualPiecesShareAPlaceOnlyWithTheSameMaterial() throws {
        func scene(_ same: Bool) throws -> (Scene, [ObjectID]) {
            var scene = Scene(), ids = [ObjectID]()
            let shared = MaterialResource(name: "Shared", baseColorFactor: [0.5, 0.2, 0.1, 1])
            for i in 0..<4 {
                let own = MaterialResource(name: "Own \(i)", baseColorFactor: [Double(i) / 4, 0.5, 0.1, 1])
                ids.append(scene.add("Plate \(i)", try plane(), [same ? shared : own], at: Transform(translation: [Double(i) * 2, 0, 0])))
            }
            return (scene, ids)
        }
        let (equal, ids) = try scene(true)
        let together = try TextureSetMaker.combine(ids, settings: settings(256) { $0.sharesPlaces = true }, in: equal.doc)
        let apart = try TextureSetMaker.combine(ids, settings: settings(256) { $0.sharesPlaces = false }, in: equal.doc)
        XCTAssertGreaterThan(together.pointsPerMeter, apart.pointsPerMeter * 1.8, "Sharing leaves four times the room.")
        let (different, others) = try scene(false)
        let result = try TextureSetMaker.combine(others, settings: settings(256) { $0.sharesPlaces = true }, in: different.doc)
        let after = try apply(result.command, different.doc)
        for id in others { XCTAssertEqual(difference(try look(different.doc, id), try look(after, id)), 0) }
    }

    func testRepeatingImageIsDrawnOut() throws {
        let checks = try image("Checks", 32, srgb: true) { x, y in (x < 16) == (y < 16) ? [255, 255, 255, 255] : [0, 0, 0, 255] }
        var tiles = MaterialResource(name: "Tiles")
        tiles.baseColorTexture = TextureBinding(imageID: checks.id)
        var scene = Scene()
        let id = scene.add("Floor", try plane(2, cells: 5, scale: 3), [tiles], images: [checks])
        let result = try TextureSetMaker.combine([id], settings: settings(1024), in: scene.doc), after = try apply(result.command, scene.doc)
        XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id), within: 0.1), 0.05)
    }

    func testCutoutsMeetAtOneCutoff() throws {
        var scene = Scene(), ids = [ObjectID]()
        for (i, cutoff) in [0.2, 0.8].enumerated() {
            let fade = try image("Fade \(i)", 64, srgb: true) { x, _ in [200, 200, 200, UInt8(x * 4)] }
            var leaf = MaterialResource(name: "Leaf \(i)")
            leaf.baseColorTexture = TextureBinding(imageID: fade.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
            leaf.alphaMode = .mask(cutoff: cutoff)
            ids.append(scene.add("Leaf \(i)", try plane(cells: 6), [leaf], images: [fade], at: Transform(translation: [Double(i) * 2, 0, 0])))
        }
        let result = try TextureSetMaker.combine(ids, settings: settings(512), in: scene.doc), after = try apply(result.command, scene.doc)
        XCTAssertEqual(after.materials[result.materialID]?.alphaMode, .mask(cutoff: 0.5))
        for id in ids {
            let before = try look(scene.doc, id), now = try look(after, id)
            let wrong = zip(before.values, now.values).filter { ($0.alpha >= 0.5) != ($1.alpha >= 0.5) }.count
            XCTAssertLessThanOrEqual(wrong, before.values.count / 25)
            XCTAssertTrue(now.values.contains { $0.alpha < 0.5 } && now.values.contains { $0.alpha >= 0.5 })
        }
    }

    /// Copies of one crate in several colors are common. Each look needs its own place, and equal copies stay linked.
    func testCopiesWithDifferentMaterialsGetTheirOwnMesh() throws {
        var scene = Scene(), ids = [ObjectID]()
        let mesh = try cube(), colors = (0..<3).map { MaterialResource(name: "Paint \($0)", baseColorFactor: [Double($0) / 3, 0.4, 0.2, 1]) }
        for i in 0..<6 { ids.append(scene.add("Crate \(i)", mesh, [colors[i % 3]], at: Transform(translation: [Double(i) * 3, 0, 0]))) }
        let result = try TextureSetMaker.combine(ids, settings: settings(256), in: scene.doc)
        let history = TransactionHistory(initialSnapshot: scene.doc)
        XCTAssertTrue(history.commit(command: result.command).isCommitted)
        let after = history.currentSnapshot
        let meshes = ids.compactMap { after.objects[$0]?.kind.meshData?.meshID }
        XCTAssertEqual(Set(meshes).count, 3)
        for i in 0..<3 { XCTAssertEqual(meshes[i], meshes[i + 3]) }
        for id in ids {
            XCTAssertEqual(after.objects[id]?.kind.meshData?.materialSlots, [result.materialID])
            XCTAssertEqual(difference(try look(scene.doc, id), try look(after, id)), 0)
        }
        XCTAssertTrue(result.notes.contains { $0.contains("meshes of their own") })
        XCTAssertEqual(history.undoCount, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.doc.semanticHash())
    }

    // MARK: - Help before it starts

    func testDetailedModelsAreMovedOntoTheirLightCopies() throws {
        var scene = Scene()
        let turned = Quatd(axis: [0, 1, 0], angleRadians: .pi / 2), mesh = try cube()
        let group = scene.add("Group", try fresh(mesh), [nil], at: Transform(translation: [3, 0, 0], rotation: turned, scale: [2, 2, 2]))
        let low = scene.add("Box_low", try fresh(mesh), [nil], at: Transform(translation: [1, 0, 0]))
        let high = scene.add("Box_high", mesh, [nil], at: Transform(translation: [0.2, 0.1, 0], scale: [0.5, 0.5, 0.5]))
        let bolt = scene.add("Box_high_bolt", try fresh(mesh), [nil], at: Transform(translation: [0, 0.5, 0], scale: [0.1, 0.1, 0.1]))
        scene.doc.objects[high]?.parentID = group
        scene.doc.objects[bolt]?.parentID = high
        let pairs = DetailPair.matching(in: scene.doc)
        XCTAssertEqual(pairs, [DetailPair(low: low, high: [high, bolt])])
        let moves = DetailPair.moves(pairs, in: scene.doc)
        XCTAssertEqual(Set(moves.keys), [high], "The bolt follows its parent.")
        let after = try apply(.transformObjects(transforms: moves), scene.doc), place = after.worldMatrix(objectID: high).columns.3
        XCTAssertLessThan(simd_distance(SIMD3(place.x, place.y, place.z), [1, 0, 0]), 1e-9)
        XCTAssertTrue(DetailPair.moves(pairs, in: after).isEmpty)
        // A light copy inside its detailed model would move along.
        scene.doc.objects[low]?.parentID = high
        XCTAssertTrue(DetailPair.moves(pairs, in: scene.doc).isEmpty)
    }

    func testMissingCopiesAreFound() throws {
        var scene = Scene()
        let blade = try cube(), other = try fresh(blade)
        let ids = (0..<4).map { scene.add("Blade \($0)", blade, [nil]) }, crate = scene.add("Crate", other, [nil])
        XCTAssertEqual(TextureSetSettings.missingCopies([ids[1], crate], in: scene.doc), [ids[0], ids[2], ids[3]])
        XCTAssertEqual(TextureSetSettings.missingCopies(ids, in: scene.doc), [])
        XCTAssertThrowsError(try TextureSetMaker.combine([ids[1], crate], settings: settings(), in: scene.doc))
        XCTAssertNoThrow(try TextureSetMaker.combine([ids[1], crate] + TextureSetSettings.missingCopies([ids[1], crate], in: scene.doc), settings: settings(), in: scene.doc))
    }

    func testEverythingThatDoesNotFitIsNamedAtOnce() throws {
        var scene = Scene()
        let paint = MaterialResource(name: "Paint"), lacquer = MaterialResource(name: "Lacquer", clearcoatFactor: 1), bronze = MaterialResource(name: "Bronze", clearcoatFactor: 0.4)
        var glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 0.3])
        glass.alphaMode = .blend
        glass.transmissionFactor = 0.9
        let shared = try cube()
        let crate = scene.add("Crate", try fresh(shared), [paint]), box = scene.add("Box", try fresh(shared), [nil])
        let vase = scene.add("Vase", shared, [lacquer]), twin = scene.add("Twin", shared, [paint]), bowl = scene.add("Bowl", try fresh(shared), [bronze])
        let bottle = scene.add("Bottle", try fresh(shared), [glass]), stand = scene.add("Stand", try fresh(shared), [paint])
        scene.doc.objects[stand]?.locked = true
        let ids = [vase, crate, box, twin, bowl, bottle, stand], misfits = TextureSetMaker.misfits(ids, splits: false, in: scene.doc)
        XCTAssertEqual(misfits.map(\.id), [vase, bowl, bottle, stand, twin], "Objects with one mesh leave together.")
        let reasons = Dictionary(uniqueKeysWithValues: misfits.map { ($0.id, $0.reason) })
        XCTAssertEqual(reasons[vase], "another clear coat")
        XCTAssertEqual(reasons[twin], "the same mesh as ‘Vase’")
        XCTAssertEqual(reasons[bowl], "another clear coat")
        XCTAssertEqual(reasons[bottle], "another transmission and transparency")
        XCTAssertEqual(reasons[stand], "locked")
        // A bake gives each kind a set too. Only what cannot be drawn at all is refused.
        var bake = DetailBakeSettings(maps: [.color], size: 256, padding: 4)
        bake.packs = true
        let high = scene.add("High", try fresh(shared), [paint])
        let kinds = try TextureSetMaker.bake(ids.dropLast().map { DetailPair(low: $0, high: [high]) }, settings: bake, in: scene.doc)
        XCTAssertEqual(kinds.sets.map(\.objectIDs), [[vase], [crate, box, twin], [bowl], [bottle]])
        XCTAssertThrowsError(try TextureSetMaker.bake(ids.map { DetailPair(low: $0, high: [high]) }, settings: bake, in: scene.doc), "A locked object cannot change.")
        // What the button leaves has to go through.
        let rest = ids.filter { reasons[$0] == nil }
        XCTAssertTrue(TextureSetMaker.misfits(rest, splits: false, in: scene.doc).isEmpty)
        XCTAssertNoThrow(try TextureSetMaker.combine(rest, settings: settings(256), in: scene.doc))
        // The larger group stays, whichever comes first.
        XCTAssertEqual(TextureSetMaker.misfits([bowl, crate, box], splits: false, in: scene.doc).map(\.id), [bowl])
    }

    /// One material has one clear coat. Objects with another one get a set of their own, in the same undo step.
    func testEachClearCoatGetsASetOfItsOwn() throws {
        var scene = Scene()
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.7, 0.2, 0.1, 1]), oak = MaterialResource(name: "Oak", baseColorFactor: [0.5, 0.4, 0.2, 1])
        let lacquer = MaterialResource(name: "Lacquer", baseColorFactor: [0.1, 0.1, 0.6, 1], clearcoatFactor: 1)
        var glass = MaterialResource(name: "Glass", baseColorFactor: [0.8, 0.9, 1, 0.3])
        glass.alphaMode = .blend
        let shared = try cube()
        let large = scene.add("Large", try fresh(shared), [paint], at: Transform(scale: [4, 4, 4])), box = scene.add("Box", shared, [oak])
        let vase = scene.add("Vase", shared, [lacquer]), tray = scene.add("Tray", try fresh(shared), [lacquer]), bottle = scene.add("Bottle", try fresh(shared), [glass])
        let ids = [large, box, vase, tray, bottle], plan = TextureSetMaker.plan(ids, in: scene.doc)
        XCTAssertEqual(plan.misfits, [])
        XCTAssertEqual(plan.sets, 3)
        XCTAssertEqual(plan.differences, "clear coat and transparency")

        let result = try TextureSetMaker.combine(ids, settings: settings(512), in: scene.doc), after = try apply(result.command, scene.doc)
        XCTAssertEqual(result.sets.map(\.objectIDs), [[large, box], [vase, tray], [bottle]])
        XCTAssertEqual(result.sets.map(\.name), ["Props", "Props 2", "Props 3"])
        XCTAssertEqual(result.materialsBefore, 4)
        XCTAssertEqual(after.materials[result.sets[1].materialID]?.clearcoatFactor, 1)
        XCTAssertEqual(after.materials[result.sets[2].materialID]?.alphaMode, .blend)
        for set in result.sets { for id in set.objectIDs {
            XCTAssertEqual(after.objects[id]?.kind.meshData?.materialSlots, [set.materialID])
            XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id)), 0.02, scene.doc.objects[id]?.name ?? "")
        } }
        XCTAssertNotEqual(after.objects[box]?.kind.meshData?.meshID, after.objects[vase]?.kind.meshData?.meshID, "Each look has its own place.")
        // Small sets are as sharp as the large one with smaller images.
        XCTAssertEqual(result.sets[0].width, 512)
        XCTAssertLessThanOrEqual(result.sets[2].width, 256)
        for set in result.sets { XCTAssertGreaterThan(set.pointsPerMeter, result.sets[0].pointsPerMeter * 0.85) }

        // The same step again updates the three materials.
        let again = try TextureSetMaker.combine(ids, settings: settings(512), in: after), twice = try apply(again.command, after)
        XCTAssertEqual(again.sets.map(\.materialID), result.sets.map(\.materialID))
        XCTAssertEqual(twice.materials.count, after.materials.count)
        var once = settings(512)
        once.keepsMaps = false
        XCTAssertNoThrow(try apply(TextureSetMaker.combine(ids, settings: once, in: scene.doc).command, scene.doc))
    }

    /// The glass of a lantern goes to the glass of the others, and its metal to the metal, while it stays one object with one mesh.
    func testMaterialsOfOneObjectGoToDifferentSets() throws {
        var scene = Scene()
        let dots = try image("Dots", srgb: true) { x, y in [UInt8(120 + x), UInt8(80 + y * 2), 60, 255] }
        var brass = MaterialResource(name: "Brass", metallicFactor: 1, roughnessFactor: 0.3)
        brass.baseColorTexture = TextureBinding(imageID: dots.id)
        let iron = MaterialResource(name: "Iron", baseColorFactor: [0.2, 0.2, 0.25, 1], metallicFactor: 1, roughnessFactor: 0.6), wood = MaterialResource(name: "Wood", baseColorFactor: [0.5, 0.3, 0.1, 1])
        var glass = MaterialResource(name: "Glass", baseColorFactor: [0.7, 0.9, 1, 0.3], roughnessFactor: 0.1)
        glass.alphaMode = .blend
        var amber = MaterialResource(name: "Amber", baseColorFactor: [1, 0.6, 0.1, 0.4], roughnessFactor: 0.1)
        amber.alphaMode = .blend
        // Smooth, so that normals at the border of glass and metal come from both sides.
        var round = try MeshHandle.uvSphere(radius: 1, segments: 16)
        round = try round.setFaceAttributes(faceIDs: withExtendedLifetime(round) { round.faces.map(\.id) }, smooth: true).get().mesh
        let (middle, foot) = withExtendedLifetime(round) {
            let count = round.faces.count
            return (round.faces.enumerated().filter { $0.offset >= count / 4 && $0.offset < count * 3 / 4 }.map(\.element.id), round.faces.suffix(count / 8).map(\.id))
        }
        round = try round.setFaceAttributes(faceIDs: middle, materialSlot: 1).get().mesh
        round = try round.setFaceAttributes(faceIDs: foot, materialSlot: 2).get().mesh
        let lantern = scene.add("Lantern", round, [brass, glass, iron], images: [dots]), twin = scene.add("Twin", round, [iron, amber, iron], at: Transform(translation: [3, 0, 0]))
        let crate = scene.add("Crate", try fresh(cube()), [wood], at: Transform(translation: [6, 0, 0])), pane = scene.add("Pane", try fresh(cube()), [glass, wood], at: Transform(translation: [9, 0, 0]))
        let ids = [lantern, twin, crate, pane], plan = TextureSetMaker.plan(ids, in: scene.doc)
        XCTAssertEqual(plan.misfits, [])
        XCTAssertEqual(plan.sets, 2)
        XCTAssertEqual(plan.differences, "transparency")
        XCTAssertEqual(TextureSetMaker.misfits([lantern], splits: false, in: scene.doc).map(\.reason), ["materials with a different transparency"])

        for keeps in [true, false] {
            let result = try TextureSetMaker.combine(ids, settings: settings(512) { $0.keepsMaps = keeps }, in: scene.doc), after = try apply(result.command, scene.doc)
            XCTAssertEqual(result.sets.map(\.objectIDs), [[lantern, twin, crate], [lantern, twin, pane]])
            XCTAssertEqual(result.objectIDs, ids, "Each object counts once.")
            let solid = result.sets[0].materialID, clear = result.sets[1].materialID
            XCTAssertEqual(after.materials[solid]?.alphaMode, .opaque)
            XCTAssertEqual(after.materials[clear]?.alphaMode, .blend)
            for id in [lantern, twin] {
                let data = try XCTUnwrap(after.objects[id]?.kind.meshData), mesh = try XCTUnwrap(after.meshes[data.meshID])
                XCTAssertEqual(data.materialSlots, [solid, clear, solid])
                XCTAssertEqual(withExtendedLifetime(mesh) { Set(mesh.faces.map(\.materialSlot)) }, [0, 1], "One slot for each set.")
                XCTAssertEqual(mesh.faceCount, round.faceCount)
                XCTAssertEqual(mesh.vertexCount, round.vertexCount, "It stays in one piece.")
                XCTAssertEqual(mesh.uvLayers.count, keeps ? round.uvLayers.count + 1 : 1)
            }
            XCTAssertEqual(after.objects[pane]?.kind.meshData?.materialSlots, [clear, clear])
            XCTAssertNotEqual(after.objects[lantern]?.kind.meshData?.meshID, after.objects[twin]?.kind.meshData?.meshID)
            for id in ids { XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id)), 0.03, scene.doc.objects[id]?.name ?? "") }

            let again = try TextureSetMaker.combine(ids, settings: settings(512) { $0.keepsMaps = keeps }, in: after)
            XCTAssertEqual(again.sets.map(\.materialID), [solid, clear])
            XCTAssertEqual(try apply(again.command, after).materials.count, after.materials.count)
        }
    }

    /// The glass and the metal of a simple lantern get images each, with and without a new UV map, and are made again together.
    func testDetailGoesToTheSetOfEachMaterial() throws {
        var scene = Scene()
        let brass = MaterialResource(name: "Brass", baseColorFactor: [0.8, 0.6, 0.2, 1], metallicFactor: 1, roughnessFactor: 0.3), wood = MaterialResource(name: "Wood", baseColorFactor: [0.5, 0.3, 0.1, 1])
        var glass = MaterialResource(name: "Glass", baseColorFactor: [0.6, 0.9, 1, 0.3], roughnessFactor: 0.1)
        glass.alphaMode = .blend
        let gray = MaterialResource(name: "Gray")
        var clear = MaterialResource(name: "Clear")
        clear.alphaMode = .blend
        var shape = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        shape = try shape.setFaceAttributes(faceIDs: withExtendedLifetime(shape) { shape.faces.prefix(4).map(\.id) }, materialSlot: 1).get().mesh
        let away = Transform(translation: [3, 0, 0])
        let high = scene.add("Lantern_high", shape.clone(withNewID: MeshID()), [brass, glass]), low = scene.add("Lantern_low", shape, [gray, clear])
        let crateHigh = scene.add("Crate_high", try fresh(cube()), [wood], at: away), crate = scene.add("Crate_low", try fresh(cube()), [nil], at: away)
        let pairs = [DetailPair(low: low, high: [high]), DetailPair(low: crate, high: [crateHigh])]
        for packs in [true, false] {
            for maps in [Set(DetailMap.allCases), [.color, .roughness, .metal]] {
                var bake = DetailBakeSettings(maps: maps, size: 256, padding: 4)
                (bake.packs, bake.name, bake.occlusionSamples) = (packs, "Lantern", 4)
                // Without a new map the crate would lie on the metal, so it stays out.
                let some = packs ? pairs : [pairs[0]]
                let result = try TextureSetMaker.bake(some, settings: bake, in: scene.doc), after = try apply(result.command, scene.doc)
                XCTAssertEqual(result.sets.map(\.objectIDs), [packs ? [low, crate] : [low], [low]])
                XCTAssertEqual(result.sets.map(\.name), ["Lantern", "Lantern 2"])
                XCTAssertEqual(result.overlapping, [])
                guard result.sets.count == 2 else { return }
                let solid = result.sets[0].materialID, seeThrough = result.sets[1].materialID
                XCTAssertEqual(after.materials[solid]?.alphaMode, .opaque)
                XCTAssertEqual(after.materials[seeThrough]?.alphaMode, .blend)
                XCTAssertEqual(after.objects[low]?.kind.meshData?.materialSlots, [solid, seeThrough])
                let mesh = try XCTUnwrap(after.meshes[XCTUnwrap(after.objects[low]?.kind.meshData?.meshID)])
                XCTAssertEqual(mesh.faceCount, shape.faceCount)
                XCTAssertEqual(mesh.uvLayers.count, packs ? shape.uvLayers.count + 1 : shape.uvLayers.count)
                XCTAssertLessThan(difference(try look(scene.doc, high), try look(after, low)), 0.03)

                XCTAssertNotNil(after.materials[solid]?.detailBake)
                XCTAssertEqual(after.materials[solid]?.detailBake, after.materials[seeThrough]?.detailBake)
                XCTAssertTrue(OldBake.find(in: after).isEmpty)
                var changed = after
                changed.materials[seeThrough]?.name = "Panes"
                let key = try XCTUnwrap(changed.objects[high]?.kind.meshData?.meshID)
                changed = try apply(.replaceMesh(meshID: key, newMesh: XCTUnwrap(changed.meshes[key]).applyTransform(Transform(scale: [1, 1.01, 1]).matrix).get().mesh, label: "Taller"), changed)
                let old = OldBake.find(in: changed)
                XCTAssertEqual(old.map { Set($0.materialIDs) }, [[solid, seeThrough]], "One bake, whichever of its materials is asked for.")
                guard case .detail(let again, let settings)? = old.first?.again else { return XCTFail("Cannot be made again.") }
                XCTAssertEqual(again, some)
                let renewed = try TextureSetMaker.bake(again, settings: settings, in: changed)
                XCTAssertEqual(renewed.sets.map(\.materialID), [solid, seeThrough])
                XCTAssertEqual(renewed.sets.map(\.name), ["Lantern", "Panes"])
                XCTAssertTrue(OldBake.find(in: try apply(renewed.command, changed)).isEmpty)
            }
        }
    }

    // MARK: - Surface patterns

    private func patterned(_ pattern: ProceduralSurfacePattern, scale: Double = 0.6, color: SIMD4<Double> = [0.6, 0.45, 0.3, 1]) -> MaterialResource {
        var material = MaterialResource(name: pattern.displayName, baseColorFactor: color, metallicFactor: 0.2, roughnessFactor: 0.5)
        material.surfacePattern = pattern
        material.patternScale = scale
        return material
    }

    /// The thin cracks of the lava need a large image.
    func testPatternedPropsLookTheSame() throws {
        var scene = Scene(), ids = [ObjectID]()
        for (i, pattern) in [ProceduralSurfacePattern.woodGrain, .marble, .obsidianLava, .patinaCopper, .waterRipples, .hammeredMetal].enumerated() {
            let turn = Quatd(axis: simd_normalize([1, Double(i), 0.5]), angleRadians: Double(i) * 0.4)
            ids.append(scene.add("Prop \(i)", try fresh(cube()), [patterned(pattern)],
                                 at: Transform(translation: [Double(i) * 3, 1, 0], rotation: turn, scale: i % 2 == 0 ? [1, 1, 1] : [1.6, 0.5, 1.1])))
        }
        let result = try TextureSetMaker.combine(ids, settings: settings(2048), in: scene.doc), after = try apply(result.command, scene.doc)
        let made = try XCTUnwrap(after.materials[result.materialID])
        XCTAssertEqual(made.surfacePattern, .none)
        XCTAssertNotNil(made.normalTexture)
        XCTAssertGreaterThan(made.emissiveFactor.max(), 1, "The lava has to glow.")
        for (i, id) in ids.enumerated() {
            XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id), within: 0.05), 0.05, "prop \(i)")
        }
        XCTAssertEqual(result.notes.filter { $0.contains("Surface patterns") }.count, 1)
    }

    /// A pattern keeps its size on the object, so a larger copy shows more of it.
    func testCopiesInOtherSizesKeepTheirPattern() throws {
        var scene = Scene()
        let mesh = try cube(), wood = patterned(.woodGrain)
        let ids = [1.0, 1.0, 1.7].enumerated().map { scene.add("Crate \($0)", mesh, [wood], at: Transform(translation: [Double($0) * 4, 0, 0], scale: [$1, $1, $1])) }
        let after = try apply(TextureSetMaker.combine(ids, settings: settings(1024), in: scene.doc).command, scene.doc)
        let meshes = ids.compactMap { after.objects[$0]?.kind.meshData?.meshID }
        XCTAssertEqual(meshes[0], meshes[1])
        XCTAssertNotEqual(meshes[0], meshes[2])
        for id in ids { XCTAssertLessThan(difference(try look(scene.doc, id), try look(after, id), within: 0.05), 0.05) }
    }

    /// A bake says when faces of one object share their place, and packing takes them apart.
    func testABakeNamesFacesThatLieOnEachOther() throws {
        let box = try cube(), quarter = try XCTUnwrap(box.uvCoordinates(layerID: box.renderUVLayerID))
        // Every side of the box shows the whole square, as a crate with one repeated plank picture does.
        var stacked = quarter
        for face in box.faces {
            for (i, c) in (Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)).enumerated() {
                stacked[c] = [SIMD2(0.1, 0.1), SIMD2(0.9, 0.1), SIMD2(0.9, 0.9), SIMD2(0.1, 0.9)][i % 4]
            }
        }
        var scene = Scene()
        let red = MaterialResource(name: "Red", baseColorFactor: [0.8, 0.1, 0.1, 1])
        let high = scene.add("Box_high", try fresh(cube()), [red]), low = scene.add("Box_low", try fresh(box).replacingActiveUVs(stacked), [nil])
        var bake = DetailBakeSettings()
        bake.size = 256
        bake.maps = [.color]
        bake.packs = false
        let folded = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc)
        XCTAssertEqual(folded.overlapping, [low])
        XCTAssertTrue(folded.notes.contains { $0.contains("6 of 6 faces of ‘Box_low’") }, "\(folded.notes)")
        bake.packs = true
        let apart = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc)
        XCTAssertEqual(apart.overlapping, [])
        XCTAssertFalse(apart.notes.contains { $0.contains("lie on each other") }, "\(apart.notes)")
    }

    /// A bake remembers its models. Changing one of them marks it, moving both together does not.
    func testABakeKnowsWhenItsModelChanged() throws {
        var scene = Scene()
        let red = MaterialResource(name: "Red", baseColorFactor: [0.8, 0.1, 0.1, 1]), away = Transform(translation: [2, 0, 0.3])
        let high = scene.add("Box_high", try fresh(cube()), [red], at: away), low = scene.add("Box_low", try fresh(cube()), [nil], at: away)
        let other = scene.add("Other", try fresh(cube()), [red])
        var bake = DetailBakeSettings()
        (bake.size, bake.maps) = (64, [.color])
        let made = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc)
        let baked = try apply(made.command, scene.doc)
        XCTAssertEqual(baked.materials[made.materialID]?.detailBake?.parts.map(\.low.object), [low])
        XCTAssertTrue(OldBake.find(in: baked).isEmpty)
        XCTAssertEqual(OldBake.find([low], current: true, in: baked).first?.again, .detail([DetailPair(low: low, high: [high])], bake))

        func change(_ id: ObjectID, _ make: (MeshHandle) throws -> MeshHandle) throws -> DocumentSnapshot {
            let key = try XCTUnwrap(baked.objects[id]?.kind.meshData?.meshID)
            return try apply(.replaceMesh(meshID: key, newMesh: make(XCTUnwrap(baked.meshes[key])), label: "Change"), baked)
        }
        let taller: (MeshHandle) throws -> MeshHandle = { try $0.applyTransform(Transform(scale: [1, 1.2, 1]).matrix).get().mesh }
        let shape = try change(low, taller), detail = try change(high, taller)
        XCTAssertEqual(OldBake.find(in: shape).map(\.reasons), [[.shape]])
        XCTAssertEqual(OldBake.find(in: detail).map(\.reasons), [[.detail]])
        XCTAssertEqual(OldBake.find([low], light: false, in: shape).first?.objectIDs, [low])
        XCTAssertTrue(OldBake.find([other], in: shape).isEmpty)
        XCTAssertTrue(OldBake.find([low], light: true, in: shape).isEmpty)
        let map = try change(low) { mesh in try mesh.replacingActiveUVs(XCTUnwrap(mesh.uvCoordinates()).map { $0 * 0.5 }) }
        XCTAssertEqual(OldBake.find(in: map).map(\.reasons), [[.shape]], "The images no longer lie where the map says.")

        let turned = Transform(translation: [-1, 4, 0.7], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 33), scale: [2, 2, 2])
        let both = try apply(.transformObjects(transforms: [low: turned, high: turned], label: "Move"), baked)
        XCTAssertTrue(OldBake.find(in: both).isEmpty)
        let one = try apply(.setTransform(objectID: high, transform: turned), baked)
        XCTAssertEqual(OldBake.find(in: one).map(\.reasons), [[.detail]])

        // Without its detailed model a bake still fits, but it cannot be made again.
        let alone = try apply(.deleteObjects(objectIDs: [high], keepChildren: false), baked)
        XCTAssertTrue(OldBake.find(in: alone).isEmpty)
        let gone = try apply(.deleteObjects(objectIDs: [high], keepChildren: false), shape), stuck = try XCTUnwrap(OldBake.find(in: gone).first)
        XCTAssertNil(stuck.again)
        XCTAssertTrue(stuck.message.contains("no longer in the project"), stuck.message)
        XCTAssertTrue(OldBake.find(in: try apply(OldBake.keeping(stuck, in: gone), gone)).isEmpty)

        // Made again under a new name, it is the same material.
        var renamed = shape
        renamed.materials[made.materialID]?.name = "Crate Look"
        guard case .detail(let pairs, let settings)? = OldBake.find(in: renamed).first?.again else { return XCTFail("Cannot be made again.") }
        let again = try apply(try TextureSetMaker.bake(pairs, settings: settings, in: renamed).command, renamed)
        XCTAssertEqual(again.objects[low]?.kind.meshData?.materialSlots.first, made.materialID)
        XCTAssertTrue(OldBake.find(in: again).isEmpty)

        // Projects from before this have no record.
        var earlier = shape
        earlier.materials[made.materialID]?.detailBake = nil
        XCTAssertTrue(OldBake.find(in: earlier).isEmpty)
    }

    func testBakedLightKnowsWhenItsSceneChanged() throws {
        var scene = Scene()
        let floor = scene.add("Floor", try fresh(cube()), [MaterialResource(name: "Gray")], at: Transform(scale: [4, 0.1, 4]))
        let box = scene.add("Box", try fresh(cube()), [MaterialResource(name: "Gray")], at: Transform(translation: [0, 0.6, 0]))
        let lamp = SceneObject(name: "Lamp", collectionID: scene.doc.rootCollectionID, transform: Transform(translation: [0, 3, 0]), kind: .light(LightData(kind: .point, intensity: 10)))
        scene.doc = try apply(.addObject(object: lamp, mesh: nil), scene.doc)
        let settings = LightBakeSettings(size: 64, samples: 1, bounces: 0, padding: 2)
        func bake(_ ids: [ObjectID], _ settings: LightBakeSettings, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
            try apply(LightBaker.bake(ids, settings: settings, in: doc) { points, _ in points.map { _ in SIMD4(0.5, 0.5, 0.5, 1) } }.command, doc)
        }
        let baked = try bake([floor, box], settings, scene.doc)
        XCTAssertTrue(OldBake.find(in: baked).isEmpty)

        let moved = try apply(.setTransform(objectID: box, transform: Transform(translation: [1, 0.6, 0])), baked), old = try XCTUnwrap(OldBake.find(in: moved).first)
        XCTAssertEqual(old.objectIDs, [box])
        XCTAssertEqual(old.reasons, [.place])
        XCTAssertEqual(old.again, .light([floor, box], settings), "Both share one image, so both are traced again.")
        XCTAssertTrue(OldBake.find([floor], in: moved).isEmpty)
        let dark = try apply(.setTransform(objectID: lamp.id, transform: Transform(translation: [0, 5, 0])), baked)
        XCTAssertEqual(OldBake.find(in: dark).map(\.reasons), [[.lamps]])
        XCTAssertEqual(Set(OldBake.find(in: dark).flatMap(\.objectIDs)), [floor, box])
        var renamed = baked
        renamed.objects[lamp.id]?.name = "Sun"
        XCTAssertTrue(OldBake.find(in: renamed).isEmpty)
        XCTAssertTrue(OldBake.find(in: try bake([floor, box], settings, moved)).isEmpty)

        // The size, warmth and reach of a lamp change what it lights. The group it is mixed in does not.
        func shaped(_ change: (inout LightShaping) -> Void) throws -> [Set<OldBake.Reason>] {
            var next = baked
            guard case .light(var light) = try XCTUnwrap(next.objects[lamp.id]).kind else { return [] }
            change(&light.shaping)
            next.objects[lamp.id]?.kind = .light(light)
            return OldBake.find(in: next).map(\.reasons)
        }
        XCTAssertEqual(try shaped { $0.sourceRadius = 0.2 }, [[.lamps]])
        XCTAssertEqual(try shaped { $0.temperatureKelvin = 3000 }, [[.lamps]])
        XCTAssertEqual(try shaped { $0.exposureStops = 1 }, [[.lamps]])
        XCTAssertEqual(try shaped { $0.reach = .except([box]) }, [[.lamps]])
        XCTAssertEqual(try shaped { $0.group = "Warm" }, [])
        var outside = baked
        outside.environment.sunSky = SunSky()
        XCTAssertEqual(OldBake.find(in: outside).map(\.reasons), [[.lamps]])
        let sunny = try bake([floor, box], settings, outside)
        XCTAssertTrue(OldBake.find(in: sunny).isEmpty)
        var evening = sunny
        evening.environment.sunSky?.placement = .angles(elevation: 5, azimuth: 135)
        XCTAssertEqual(OldBake.find(in: evening).map(\.reasons), [[.lamps]])
    }

    func testPatternsAreBakedFromDetail() throws {
        var scene = Scene()
        let place = Transform(scale: [1.5, 0.8, 1])
        let high = scene.add("Box_high", try fresh(cube()), [patterned(.woodGrain)], at: place), low = scene.add("Box_low", try fresh(cube()), [nil], at: place)
        var bake = DetailBakeSettings()
        bake.size = 512
        bake.maps = [.color, .roughness, .metal, .glow, .normal]
        let after = try apply(TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc).command, scene.doc)
        XCTAssertLessThan(difference(try look(scene.doc, high), try look(after, low), within: 0.05), 0.05)
    }

    /// The view multiplies materials by painted point colors, so they have to count exactly once.
    func testPaintedPointColorsCountOnce() throws {
        let paint = SIMD4<Float>(0.8, 0.2, 0.1, 1), white = MaterialResource(name: "White", baseColorFactor: .one)
        func painted() throws -> MeshHandle {
            let mesh = try fresh(cube())
            return try mesh.addingColorLayer(name: "Paint", colors: [SIMD4<Float>](repeating: paint, count: mesh.cornerCount))
        }
        func colors(_ doc: DocumentSnapshot, _ id: ObjectID) throws -> [SIMD4<Float>]? {
            try XCTUnwrap(doc.meshes[XCTUnwrap(doc.objects[id]?.kind.meshData).meshID]).cornerColors()
        }
        // An ordinary set leaves them on the objects, and its image stays white.
        var scene = Scene()
        let mesh = try painted()
        let props = [scene.add("Painted", mesh, [white]), scene.add("Plain", try fresh(cube()), [white], at: Transform(translation: [2, 0, 0]))]
        let set = try apply(TextureSetMaker.combine(props, settings: settings(), in: scene.doc).command, scene.doc)
        XCTAssertEqual(try colors(set, props[0]), [SIMD4<Float>](repeating: paint, count: mesh.cornerCount))
        XCTAssertNil(try colors(set, props[1]))
        for value in try look(set, props[0]).values { XCTAssertEqual(value.color.y, 1, accuracy: 0.02) }

        // A bake from detail draws them into the image, also when the simple model was reduced from the painted one.
        for packs in [true, false] {
            var scene = Scene()
            let high = scene.add("Box_high", try painted(), [white]), low = scene.add("Box_low", try painted(), [white])
            var bake = DetailBakeSettings()
            (bake.size, bake.maps, bake.packs) = (256, [.color], packs)
            let result = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc), after = try apply(result.command, scene.doc)
            let seen = try look(after, low).values.map(\.color).reduce(.zero, +) / Double(look(after, low).values.count)
            XCTAssertLessThan(simd_distance(seen, SIMD3(0.8, 0.2, 0.1)), 0.04, "\(seen)")
            XCTAssertEqual(try colors(after, low)?.allSatisfy { $0 == .one }, true)
            XCTAssertEqual(try colors(after, high)?.first, paint, "The detailed model keeps its paint.")
            XCTAssertTrue(result.notes.contains { $0.contains("turned white") }, "\(result.notes)")
        }
    }

    /// The processor has to draw patterns with the very code of the shader.
    func testPatternsUseTheShadersOwnCode() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shader = root.appending(path: "Sources/PolyMetal/Shaders/MacPolyShaders.metal"), copy = root.appending(path: "Sources/PolyGeometry/src/pg_surface_pattern_shader.hpp")
        guard FileManager.default.fileExists(atPath: shader.path) else { throw XCTSkip("The source is not on this Mac.") }
        // This line only tells the Metal compiler how exact its math must be. It is no part of the pattern, and C++ has no use for it.
        let metal = try String(contentsOf: shader, encoding: .utf8).replacingOccurrences(of: "#pragma METAL fp math_mode(relaxed)\n", with: "")
        let functions = try String(contentsOf: copy, encoding: .utf8).components(separatedBy: "\n}\n").map { $0 + "\n}\n" }.dropLast()
        XCTAssertEqual(functions.count, 7)
        for function in functions {
            let start = try XCTUnwrap(function.range(of: "\\n(static )?inline ", options: .regularExpression))
            let code = function[start.lowerBound...]
            XCTAssertTrue(metal.contains(code), "Copy this function from the shader again: \(code.prefix(90))")
        }
        for pattern in ProceduralSurfacePattern.allCases where pattern != .none {
            var changed = false
            for i in 0..<50 {
                let p = [Float(i) * 0.13 - 3, Float(i) * 0.07, 1.9 - Float(i) * 0.11]
                var color: [Float] = [0.5, 0.5, 0.5], glow: [Float] = [0, 0, 0], normal: [Float] = [0, 1, 0], roughness: Float = 0.5
                pg_surface_pattern_color(pattern.shaderCode, 2.5, p, &color, &roughness, &glow)
                pg_surface_pattern_bump(pattern.shaderCode, 2.5, p, [0, 1, 0], &normal)
                XCTAssertTrue((color + glow + normal + [roughness]).allSatisfy(\.isFinite), pattern.rawValue)
                if color + glow != [0.5, 0.5, 0.5, 0, 0, 0] { changed = true }
            }
            XCTAssertTrue(changed, pattern.rawValue)
        }
    }

    func testSeeThroughObjectsStaySeeThrough() throws {
        var scene = Scene(), ids = [ObjectID]()
        for i in 0..<2 {
            var glass = MaterialResource(name: "Glass \(i)", baseColorFactor: [0.2, 0.6, 0.9, 0.25 + Double(i) * 0.5])
            glass.alphaMode = .blend
            ids.append(scene.add("Pane \(i)", try plane(), [glass], at: Transform(translation: [Double(i) * 2, 0, 0])))
        }
        let result = try TextureSetMaker.combine(ids, settings: settings(128), in: scene.doc), after = try apply(result.command, scene.doc)
        XCTAssertEqual(after.materials[result.materialID]?.alphaMode, .blend)
        for id in ids { XCTAssertEqual(difference(try look(scene.doc, id), try look(after, id)), 0) }
        // Baking takes opacity from the detailed model.
        let low = scene.add("Light", try plane(), [nil])
        var bake = DetailBakeSettings()
        bake.size = 64
        bake.maps = [.color]
        let baked = try apply(TextureSetMaker.bake([DetailPair(low: low, high: [ids[0]])], settings: bake, in: scene.doc).command, scene.doc)
        XCTAssertEqual(try look(baked, low).values[0].alpha, 0.25, accuracy: 0.01)
    }

    func testFoldedMapsAreUnwrappedAndSaidSo() throws {
        let bare = try fresh(cube()), flat = try bare.replacingUVLayer(bare.renderUVLayerID, coordinates: [SIMD2<Float>](repeating: [0.5, 0.5], count: bare.cornerCount))
        var scene = Scene()
        let id = scene.add("Bare", flat, [MaterialResource(name: "Paint", baseColorFactor: [0.1, 0.6, 0.3, 1])])
        let result = try TextureSetMaker.combine([id], settings: settings(256), in: scene.doc), after = try apply(result.command, scene.doc)
        XCTAssertTrue(result.notes.contains { $0.contains("unwrapped") }, "\(result.notes)")
        // Many objects share one note.
        var many = Scene()
        let ids = try (0..<5).map { index in
            let bare = try fresh(cube())
            let flat = try bare.replacingUVLayer(bare.renderUVLayerID, coordinates: [SIMD2<Float>](repeating: [0.5, 0.5], count: bare.cornerCount))
            return many.add("Bare \(index)", flat, [nil])
        }
        let notes = try TextureSetMaker.combine(ids, settings: settings(256), in: many.doc).notes.filter { $0.contains("unwrapped") }
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes.first?.contains("and 2 more") == true, "\(notes)")
        XCTAssertEqual(difference(try look(scene.doc, id), try look(after, id)), 0)
    }

    func testMakingItAgainKeepsTheMaterial() throws {
        let (scene, ids) = try props()
        let first = try TextureSetMaker.combine(Array(ids.prefix(3)), settings: settings(512), in: scene.doc), once = try apply(first.command, scene.doc)
        let second = try TextureSetMaker.combine(Array(ids.prefix(3)), settings: settings(1024), in: once), twice = try apply(second.command, once)
        XCTAssertEqual(first.materialID, second.materialID)
        XCTAssertEqual(twice.materials.count, once.materials.count)
        for id in ids.prefix(3) { XCTAssertLessThan(difference(try look(scene.doc, id), try look(twice, id), within: 0.05), 0.05) }
    }

    func testOldMapsCanLeave() throws {
        let (scene, ids) = try props()
        let result = try TextureSetMaker.combine(ids, settings: settings(512) { $0.keepsMaps = false }, in: scene.doc), after = try apply(result.command, scene.doc)
        for id in ids { XCTAssertEqual(after.objects[id]?.kind.meshData.flatMap { after.meshes[$0.meshID]?.uvLayers.count }, 1) }
    }

    func testRefusalsSayWhatToDo() throws {
        func fails(_ scene: Scene, _ ids: [ObjectID], _ word: String, line: UInt = #line) {
            XCTAssertThrowsError(try TextureSetMaker.combine(ids, settings: settings(256), in: scene.doc), line: line) {
                XCTAssertTrue("\($0) \($0.localizedDescription)".contains(word), "\($0)", line: line)
            }
        }
        let paint = MaterialResource(name: "Paint"), coat = MaterialResource(name: "Lacquer", clearcoatFactor: 1)
        var glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 0.3])
        glass.alphaMode = .blend
        var scene = Scene()
        let mesh = try cube(), a = scene.add("A", mesh, [paint]), b = scene.add("B", mesh, [paint])
        let c = scene.add("C", try fresh(mesh), [coat]), d = scene.add("D", try fresh(mesh), [glass])
        fails(scene, [], "Choose 1")
        fails(scene, [a], "same mesh")
        let mixed = scene.add("Mixed", try MeshHandle.cube().uvSmartUnwrap().get().mesh, [coat, glass])
        scene.doc.objects[c]?.locked = true
        scene.doc.objects[d]?.locked = true
        fails(scene, [a, b, c, d], "‘D’ (locked)")
        _ = mixed
        // Its pictures lie on the object by size and not by the map, so drawing them by the map would look wrong.
        var oak = MaterialResource(name: "Oak")
        oak.realSize = RealSize(meters: 1.2)
        let e = scene.add("E", try fresh(mesh), [oak])
        fails(scene, [a, b, e], "keeps its real size")
        fails(scene, [e], "Turn off Keep the true size")
        XCTAssertNoThrow(try TextureSetMaker.combine([a, b], settings: settings(256), in: scene.doc))
        scene.doc.objects[a]?.locked = true
        fails(scene, [a, b], "ocked")
    }

    // MARK: - Baking

    func testDetailGoesToTheRightObject() throws {
        var scene = Scene(), pairs = [DetailPair]()
        let looks = [MaterialResource(name: "Gold", baseColorFactor: [0.9, 0.5, 0.1, 1], metallicFactor: 1, roughnessFactor: 0.3),
                     MaterialResource(name: "Lamp", baseColorFactor: [0.1, 0.2, 0.7, 1], metallicFactor: 0, roughnessFactor: 0.7, emissiveFactor: [4, 2, 0])]
        for (i, material) in looks.enumerated() {
            let place = Transform(translation: [Double(i) * 1.02, 0, 0], rotation: Quatd(axis: [0, 1, 0], angleRadians: Double(i)))
            let low = scene.add("Box\(i)_low", try fresh(cube()), [MaterialResource(name: "Clay \(i)", baseColorFactor: [0.5, 0.5, 0.5, 1])], at: place)
            let high = scene.add("Box\(i)_high", try fresh(cube()), [material], at: place)
            pairs.append(DetailPair(low: low, high: [high]))
        }
        XCTAssertEqual(DetailPair.matching(scene.doc.objectOrder, in: scene.doc), pairs)
        var bake = DetailBakeSettings()
        bake.name = "Baked"
        bake.size = 512
        bake.packs = true
        bake.maps = Set(DetailMap.allCases)
        bake.occlusionSamples = 16
        let result = try TextureSetMaker.bake(pairs, settings: bake, in: scene.doc), after = try apply(result.command, scene.doc)
        for (pair, material) in zip(pairs, looks) {
            let seen = try look(after, pair.low)
            for v in seen.values {
                XCTAssertLessThan(simd_abs(v.color - SIMD3(material.baseColorFactor.x, material.baseColorFactor.y, material.baseColorFactor.z)).max(), 0.02)
                XCTAssertEqual(v.roughness, material.roughnessFactor, accuracy: 0.01)
                XCTAssertEqual(v.metal, material.metallicFactor, accuracy: 0.01)
                XCTAssertLessThan(simd_abs(v.glow - material.emissiveFactor).max(), 0.08)
            }
            XCTAssertEqual(after.objects[pair.high[0]], scene.doc.objects[pair.high[0]], "The detailed model stays as it is.")
        }
        XCTAssertLessThan(result.missed, 0.005)
        let made = try XCTUnwrap(after.materials[result.materialID])
        XCTAssertNotNil(result.images["curvature"])
        XCTAssertNotNil(result.images["height"])
        XCTAssertEqual(made.baseColorTexture?.imageID, result.images["color"])
        XCTAssertFalse(made.allTextureBindings.contains { $0.imageID == result.images["curvature"] || $0.imageID == result.images["height"] })
    }

    /// The sliders of a baked material are at 100%, and the image alone says what is metal.
    func testPlainDetailDoesNotBecomeMetal() throws {
        var scene = Scene()
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.7, 0.05, 0.04, 1], metallicFactor: 0, roughnessFactor: 0.35)
        let high = scene.add("Cube_high", try fresh(cube()), [paint]), low = scene.add("Cube_low", try fresh(cube()), [nil])
        var bake = DetailBakeSettings()
        bake.size = 512
        let result = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc), after = try apply(result.command, scene.doc)
        let made = try XCTUnwrap(after.materials[result.materialID]), bytes = try pixels(after, made.metallicRoughnessTexture?.imageID)
        XCTAssertEqual(made.metallicFactor, 1)
        XCTAssertTrue(stride(from: 2, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 0 }, "Blue is metal, and there is none.")
        XCTAssertTrue(stride(from: 1, to: bytes.count, by: 4).allSatisfy { abs(Int(bytes[$0]) - 89) <= 1 }, "Green is roughness.")
    }

    func testBumpsOfTheDetailAreBaked() throws {
        var bump = MaterialResource(name: "Bumpy"), scene = Scene()
        let tilt = try image("Tilt", 32) { _, _ in [204, 128, 230, 255] }
        bump.normalTexture = TextureBinding(imageID: tilt.id)
        let high = scene.add("High", try plane(cells: 3), [bump], images: [tilt], at: Transform(translation: [0, 0.01, 0]))
        // The map of the low plane is turned, so the same direction needs other numbers in its image.
        let base = try plane(), turned = try base.replacingUVLayer(base.renderUVLayerID, coordinates: [[1, 0], [1, 1], [0, 1], [0, 0]])
        let low = scene.add("Low", turned, [nil])
        var bake = DetailBakeSettings()
        bake.size = 128
        bake.packs = false
        bake.maps = [.normal]
        let result = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc), after = try apply(result.command, scene.doc)
        let wanted = try look(scene.doc, high).normals[0]
        XCTAssertLessThan(wanted.y, 0.95)
        for n in try look(after, low).normals { XCTAssertGreaterThan(simd_dot(n, wanted), 0.998) }
        XCTAssertEqual(after.meshes, scene.doc.meshes, "Without packing the meshes stay.")
    }

    /// A mirrored detailed model shows its picture and its bumps the other way round, and the bake has to follow.
    func testMirroredDetailLandsWhereItIsSeen() throws {
        let fade = try image("Fade", 64, srgb: true) { x, y in [UInt8(x * 4), UInt8(y * 4), 90, 255] }
        let tilt = try image("Tilt", 32) { _, _ in [204, 150, 220, 255] }
        var look = MaterialResource(name: "Picture", roughnessFactor: 0.4)
        look.baseColorTexture = TextureBinding(imageID: fade.id, wrapS: .clampToEdge, wrapT: .clampToEdge)
        look.normalTexture = TextureBinding(imageID: tilt.id)
        var scene = Scene()
        let high = scene.add("High", try plane(cells: 7), [look], images: [fade, tilt], at: Transform(translation: [3, 0.01, 0], scale: [-1, 1, 1]))
        let low = scene.add("Low", try plane(cells: 3), [nil], at: Transform(translation: [3, 0, 0]))
        let base = try plane(cells: 3), uv = try XCTUnwrap(base.uvCoordinates(layerID: base.renderUVLayerID))
        let seen = scene.add("Seen", try base.replacingUVLayer(base.renderUVLayerID, coordinates: uv.map { [1 - $0.x, $0.y] }), [look])
        for packs in [false, true] {
            var bake = DetailBakeSettings()
            bake.size = 256
            bake.packs = packs
            let after = try apply(TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc).command, scene.doc)
            XCTAssertEqual(difference(try self.look(scene.doc, seen), try self.look(after, low)), 0, "packs \(packs)")
        }
    }

    func testUnbakedMapsKeepTheirLook() throws {
        var scene = Scene()
        let low = scene.add("Low", try plane(), [MaterialResource(name: "Mine", baseColorFactor: [0.2, 0.7, 0.3, 1], roughnessFactor: 0.4)])
        let high = scene.add("High", try plane(), [MaterialResource(name: "Theirs", baseColorFactor: [1, 0, 0, 1], metallicFactor: 1, roughnessFactor: 0.9)])
        var bake = DetailBakeSettings()
        bake.size = 64
        bake.packs = false
        bake.maps = [.metal]
        let result = try TextureSetMaker.bake([DetailPair(low: low, high: [high])], settings: bake, in: scene.doc)
        let v = try look(try apply(result.command, scene.doc), low).values[0]
        XCTAssertLessThan(simd_abs(v.color - SIMD3(0.2, 0.7, 0.3)).max(), 0.02)
        XCTAssertEqual(v.roughness, 0.4, accuracy: 0.01)
        XCTAssertEqual(v.metal, 1, accuracy: 0.01)
    }

    func testBakingRefusesWhatCannotWork() throws {
        var scene = Scene()
        let low = scene.add("Low", try plane(), [nil]), other = scene.add("Other", try plane(), [nil]), far = scene.add("Far", try plane(), [nil], at: Transform(translation: [0, 50, 0]))
        var bake = DetailBakeSettings()
        bake.size = 64
        bake.packs = false
        bake.maps = [.color]
        XCTAssertThrowsError(try TextureSetMaker.bake([DetailPair(low: low, high: [far])], settings: bake, in: scene.doc))
        XCTAssertThrowsError(try TextureSetMaker.bake([DetailPair(low: low, high: [low])], settings: bake, in: scene.doc))
        XCTAssertThrowsError(try TextureSetMaker.bake([DetailPair(low: low, high: [other]), DetailPair(low: other, high: [far])], settings: bake, in: scene.doc))
        let near = scene.add("Near", try plane(), [nil])
        XCTAssertThrowsError(try TextureSetMaker.bake([DetailPair(low: low, high: [near]), DetailPair(low: other, high: [near])], settings: bake, in: scene.doc),
                             "Both lie on the same place of the map.")
        bake.packs = true
        XCTAssertNoThrow(try TextureSetMaker.bake([DetailPair(low: low, high: [near]), DetailPair(low: other, high: [near])], settings: bake, in: scene.doc))
    }
}
