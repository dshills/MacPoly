@testable import PolyCore
import PolyGeometry
import XCTest
import simd

/// Two squares that meet along x = 0. Their UV pieces lie apart, are turned, and differ four times in area.
struct PaintFixture {
    var doc: DocumentSnapshot
    let object: ObjectID
    let material: MaterialID
    let mesh: MeshHandle
    /// Looks down on X and Y from +Z. 200 points show 2 meters.
    let view: PaintView

    static let positions: [SIMD3<Double>] = [[-1, -0.5, 0], [0, -0.5, 0], [0, 0.5, 0], [-1, 0.5, 0], [1, -0.5, 0], [1, 0.5, 0]]

    static func seamMesh() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [4, 4], faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2],
                                    cornerUVs: [[0.02, 0.02], [0.52, 0.02], [0.52, 0.52], [0.02, 0.52],
                                          [0.6, 0.85], [0.6, 0.6], [0.85, 0.6], [0.85, 0.85]]).get().mesh
    }

    init(_ change: (inout MaterialResource, inout DocumentSnapshot) throws -> Void = { _, _ in }) throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Paint")
        mesh = try Self.seamMesh()
        let meshID = mesh.meshID
        var made = MaterialResource(name: "Clay")
        made.baseColorFactor = [0.5, 0.25, 0.75, 1]
        made.roughnessFactor = 0.4
        made.metallicFactor = 0.2
        try change(&made, &doc)
        let host = SceneObject(name: "Board", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: meshID, materialSlots: [made.id])))
        doc.meshes[meshID] = mesh
        doc.materials[made.id] = made
        doc.objects[host.id] = host
        doc.objectOrder.append(host.id)
        doc.collections[doc.rootCollectionID]?.objectIDs = [host.id]
        self.doc = doc
        object = host.id
        material = made.id
        view = try Self.view()
    }

    static func view() throws -> PaintView {
        // Depth grows away from the eye at z = 10.
        let m = simd_double4x4(rows: [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, -1 / 20.0, 0.5], [0, 0, 0, 1]])
        return try XCTUnwrap(PaintView(viewProjection: m, size: [200, 200]))
    }
    static func at(_ x: Double, _ y: Double) -> SIMD2<Double> { [(x + 1) * 100, (1 - y) * 100] }

    var stack: PaintStack? { doc.paintStacks[material] }

    func start(size: Int? = 512, layers: [PaintLayer] = [PaintLayer(name: "Paint")]) throws -> PaintStack {
        var stack = try PaintStack.start(for: doc.materials[material]!, images: doc.images, renderUVLayer: mesh.renderUVLayerID, tiles: [1001], size: size)
        for layer in layers { stack = try stack.applying(.add(layer)) }
        return stack
    }
    func surface(_ stack: PaintStack) throws -> PaintSurface {
        try PaintSurface(mesh: mesh, transform: matrix_identity_double4x4, width: stack.width, height: stack.height, isTiled: stack.isTiled)
    }
    mutating func apply(_ change: PaintLayersChange) throws {
        doc = try DocumentReducer.apply(command: .setPaintLayers(change), to: doc, selection: .init()).get().snapshot
    }
    /// Commits a new version of the stack.
    @discardableResult
    mutating func commit(_ stack: PaintStack) throws -> PaintLayersChange {
        let change = try PaintCompositor(images: doc.images).change("Paint", materialID: material, name: "Clay", from: self.stack, to: stack, images: doc.images)
        try apply(change)
        return change
    }
    func pixels(_ map: PaintMap = .color, tile: Int = 1001) throws -> [UInt8] {
        let image = try XCTUnwrap(stack?.maps[map]?[tile].flatMap { doc.images[$0] })
        if let known = Self.decoded[image.sha256] { return known }
        let made = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: map == .color)).bytes
        Self.decoded = [image.sha256: made]
        return made
    }
    nonisolated(unsafe) private static var decoded: [String: [UInt8]] = [:]
    /// Pixel under a place on the board.
    func pixel(_ x: Double, _ y: Double, map: PaintMap = .color, surface: PaintSurface) throws -> [UInt8] {
        let ray = try XCTUnwrap(view.ray(at: Self.at(x, y))), hit = try XCTUnwrap(surface.hit(origin: ray.origin, direction: ray.direction))
        let i = (hit.y * surface.width + hit.x) * 4
        return Array(try pixels(map)[i..<i + 4])
    }
}

final class PaintLayerTests: XCTestCase {
    private func hard(_ change: (inout PaintBrush) -> Void = { _ in }) -> PaintBrush {
        var brush = PaintBrush()
        brush.sizing = .scene; brush.radius = 0.2; brush.hardness = 1; brush.pressureSizes = false
        brush.values = PaintValues(color: [1, 0, 0])
        change(&brush)
        return brush
    }

    /// Texels of the stack's surface with their world positions.
    private func texels(_ surface: PaintSurface) throws -> [(place: PaintPlace, index: Int, at: SIMD3<Double>)] {
        try surface.prepare(slot: 0)
        let patch = try surface.faces(nil, slot: 0)
        var made: [(PaintPlace, Int, SIMD3<Double>)] = []
        var buffer = [PGPaintTexel](repeating: .init(), count: PaintBlock.texels)
        for (i, place) in patch.places.enumerated() {
            _ = patch.read(i, into: &buffer)
            for (n, t) in buffer.enumerated() where t.facing > -1.5 { made.append((place, n, patch.origin + SIMD3(Double(t.x), Double(t.y), Double(t.z)))) }
        }
        return made
    }

    // MARK: PAINT-07

    func testDabCoversADiskOnTheSurfaceAcrossASeam() throws {
        let f = try PaintFixture(), stack = try f.start(), surface = try f.surface(stack)
        let brush = hard()
        let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: brush, view: f.view)
        try stroke.move(to: PaintFixture.at(0.02, 0))
        let painted = try stroke.result().layers[0].planes[.color]!
        var inside = 0, left = 0
        for t in try texels(surface) {
            let p = t.at, d = hypot(p.x - 0.02, p.y), covered = painted[t.place].map { $0.pixels.bytes[t.index * 4 + 3] } ?? 0
            // Texels of the margin continue the plane of their piece, so the same rule holds for them.
            if d < 0.195 { XCTAssertEqual(covered, 255, "\(p)"); inside += 1; if p.x < 0 { left += 1 } }
            if d > 0.205 { XCTAssertEqual(covered, 0, "\(p)") }
        }
        XCTAssertGreaterThan(inside, 1500)
        XCTAssertGreaterThan(left, 700)
        XCTAssertLessThan(left, inside)
    }

    func testStrokeKeepsItsWidthWherePiecesDifferInScale() throws {
        var f = try PaintFixture()
        let stack = try f.start(), surface = try f.surface(stack)
        for sizing in PaintBrush.Sizing.allCases {
            let brush = hard { $0.sizing = sizing; $0.radius = sizing == .screen ? 10 : 0.1 }
            let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: brush, view: f.view)
            for x in [-0.8, -0.3, 0.4, 0.8] { try stroke.move(to: PaintFixture.at(x, 0)) }
            var g = f
            try g.commit(try stroke.result())
            for x in stride(from: -0.78, through: 0.78, by: 0.02) {
                XCTAssertEqual(try g.pixel(x, 0, surface: surface)[..<3], [255, 0, 0], "\(sizing) \(x)")
                for y in [-0.08, 0.08] { XCTAssertEqual(try g.pixel(x, y, surface: surface)[..<3], [255, 0, 0], "\(sizing) \(x)") }
                for y in [-0.13, 0.13] { XCTAssertNotEqual(try g.pixel(x, y, surface: surface)[..<3], [255, 0, 0], "\(sizing) \(x)") }
            }
            if sizing == .scene { f = g }
        }
    }

    func testMirrorPaintsTheOtherSide() throws {
        var f = try PaintFixture()
        let stack = try f.start(), surface = try f.surface(stack)
        let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]),
                                     brush: hard { $0.mirrors = true; $0.radius = 0.1 }, view: f.view)
        try stroke.move(to: PaintFixture.at(0.6, 0.2))
        try f.commit(try stroke.result())
        XCTAssertEqual(try f.pixel(0.6, 0.2, surface: surface)[..<3], [255, 0, 0])
        XCTAssertEqual(try f.pixel(-0.6, 0.2, surface: surface)[..<3], [255, 0, 0])
        XCTAssertNotEqual(try f.pixel(-0.6, -0.2, surface: surface)[..<3], [255, 0, 0])
    }

    func testSurfaceWithoutUVsIsRefused() throws {
        let flat = try MeshHandle.buildFromRaw(positions: PaintFixture.positions, faceCornerCounts: [4, 4], faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2]).get().mesh
        let f = try PaintFixture(), stack = try f.start()
        let surface = try PaintSurface(mesh: flat, transform: matrix_identity_double4x4, width: 512, height: 512, isTiled: false)
        XCTAssertEqual(try surface.prepare(slot: 0), [])
        XCTAssertThrowsError(try stack.filling(.object, layer: stack.layers[0].id, values: .init(color: [1, 0, 0]), surface: surface, slot: 0, compositor: .init(images: [:]))) {
            XCTAssertTrue($0.localizedDescription.contains("Unwrap"), $0.localizedDescription)
        }
    }

    // MARK: PAINT-01

    func testBlendModesMixInLinearLight() throws {
        var f = try PaintFixture { m, _ in m.baseColorFactor = [0.4, 0.4, 0.4, 1] }
        let surface = try f.surface(try f.start())
        let gray = 0.2140411 // sRGB 0.5 in linear light
        let expected: [PaintBlend: Double] = [.normal: gray, .multiply: 0.4 * gray, .screen: 0.4 + gray - 0.4 * gray, .overlay: 2 * 0.4 * gray,
                                              .add: 0.4 + gray, .subtract: 0.4 - gray, .color: 0.4]
        for blend in PaintBlend.allCases {
            var g = f
            let layer = PaintLayer(name: "Mix", opacity: 0.5, blend: blend)
            let stack = try g.start(layers: [layer]).filling(.object, layer: layer.id, values: .init(color: [128 / 255.0, 128 / 255.0, 128 / 255.0]), surface: surface, slot: 0,
                                                             compositor: .init(images: [:]))
            try g.commit(stack)
            let found = Double(ColorService.sRGBToLinear(Float(try g.pixel(0.5, 0, surface: surface)[0]) / 255))
            let mix = blend == .normal ? 0.2158605 : expected[blend]!
            XCTAssertEqual(found, 0.4 + 0.5 * (mix - 0.4), accuracy: 0.004, blend.rawValue)
        }
        f.doc = DocumentSnapshot.makeEmpty(name: "")
    }

    func testLayerListEdits() throws {
        var f = try PaintFixture()
        let a = PaintLayer(name: "A"), b = PaintLayer(name: "B")
        var stack = try f.start(layers: [a, b])
        let surface = try f.surface(stack), compositor = PaintCompositor(images: [:])
        func fill(_ s: PaintStack, _ id: UUID, _ c: SIMD3<Double>) throws -> PaintStack {
            try s.filling(.object, layer: id, values: .init(color: c), surface: surface, slot: 0, compositor: compositor)
        }
        stack = try fill(fill(stack, a.id, [1, 0, 0]), b.id, [0, 1, 0])
        try f.commit(stack)
        XCTAssertEqual(try f.pixel(0.5, 0, surface: surface), [0, 255, 0, 255])
        func check(_ edit: PaintLayerEdit, _ color: [UInt8], _ line: UInt = #line) throws {
            var g = f
            try g.commit(try stack.applying(edit))
            XCTAssertEqual(try g.pixel(0.5, 0, surface: surface), color, line: line)
        }
        try check(.move(a.id, to: 1), [255, 0, 0, 255])
        try check(.change(b.id, isVisible: false), [255, 0, 0, 255])
        try check(.remove(b.id), [255, 0, 0, 255])
        try check(.mask(b.id, .hide), [255, 0, 0, 255])
        try check(.mask(b.id, .reveal), [0, 255, 0, 255])
        try check(.clear(b.id), [255, 0, 0, 255])
        let copied = try stack.applying(.duplicate(a.id))
        XCTAssertEqual(copied.layers.map(\.name), ["A", "A Copy", "B"])
        XCTAssertEqual(copied.layers[0].planes, copied.layers[1].planes)
        // Merging keeps the look of two Normal layers.
        let soft = try stack.applying(.change(b.id, opacity: 0.4))
        var one = f, two = f
        try one.commit(soft)
        try two.commit(try soft.applying(.mergeDown(b.id)))
        XCTAssertEqual(two.stack?.layers.count, 1)
        for (x, y) in zip(try one.pixels(), try two.pixels()) { XCTAssertEqual(Int(x), Int(y), accuracy: 1); if abs(Int(x) - Int(y)) > 1 { break } }
        XCTAssertThrowsError(try stack.applying(.mergeDown(a.id)))
        XCTAssertThrowsError(try stack.applying(.move(a.id, to: 5)))
        XCTAssertThrowsError(try stack.applying(.remove(UUID())))
        XCTAssertThrowsError(try f.commit(try stack.applying(.change(a.id, opacity: 2))))
    }

    /// The shared budget may let go of an unpacked block at any time, also while a merge reads it.
    func testMergingHoldsItsBlocksWithoutTheSharedBudget() throws {
        let budget = PaintBlock.unpacked.totalCostLimit
        PaintBlock.unpacked.totalCostLimit = 1
        defer { PaintBlock.unpacked.totalCostLimit = budget }
        let places = (0..<1024).map { PaintPlace(tile: 1001, x: $0 % 32, y: $0 / 32) }
        func layer(_ name: String, _ color: (Int) -> UInt32) -> PaintLayer {
            var made = PaintLayer(name: name)
            made.planes[.color] = Dictionary(uniqueKeysWithValues: places.indices.map { (places[$0], PaintBlock(uniform: 0xFF00_0000 | color($0))) })
            return made
        }
        // The top layer covers everything, so it is all that is left.
        let top = layer("Top") { UInt32($0) * 37 + 5 }
        let stack = try PaintFixture().start(size: 4096, layers: [layer("Below") { 0xFFFFFF - UInt32($0) * 91 }, top])
        let merged = try stack.applying(.mergeDown(top.id)).layers[0].planes[.color] ?? [:]
        let wrong = places.filter { merged[$0]?.uniform != top.planes[.color]?[$0]?.uniform }
        XCTAssertTrue(wrong.isEmpty, "\(wrong.count) of \(places.count) blocks are wrong")
    }

    func testMaskIsPaintedAndInverted() throws {
        var f = try PaintFixture()
        let layer = PaintLayer(name: "Paint")
        var stack = try f.start(layers: [layer])
        let surface = try f.surface(stack), compositor = PaintCompositor(images: [:])
        stack = try stack.filling(.object, layer: layer.id, values: .init(color: [1, 0, 0]), surface: surface, slot: 0, compositor: compositor).applying(.mask(layer.id, .reveal))
        let stroke = try PaintStroke(stack: stack, layer: layer.id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.mask = 0 }, view: f.view)
        try stroke.move(to: PaintFixture.at(0, 0))
        let masked = try stroke.result()
        try f.commit(masked)
        XCTAssertNotEqual(try f.pixel(0.05, 0, surface: surface)[0], 255)
        XCTAssertEqual(try f.pixel(0.5, 0, surface: surface)[0], 255)
        try f.commit(try masked.applying(.mask(layer.id, .invert)))
        XCTAssertEqual(try f.pixel(0.05, 0, surface: surface)[0], 255)
        XCTAssertNotEqual(try f.pixel(0.5, 0, surface: surface)[0], 255)
        let bare = try stack.applying(.mask(layer.id, .remove))
        XCTAssertThrowsError(try PaintStroke(stack: bare, layer: layer.id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.mask = 0 }, view: f.view))
    }

    // MARK: PAINT-02

    func testOneStrokePaintsEveryChannelAndHeightBecomesBumps() throws {
        var f = try PaintFixture()
        let stack = try f.start().applying(.bump(0.05)), surface = try f.surface(stack)
        let brush = hard { $0.values = PaintValues(color: [0, 0, 1], roughness: 0.9, metalness: 1, height: 1); $0.radius = 0.3; $0.hardness = 0.2 }
        let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: brush, view: f.view)
        try stroke.move(to: PaintFixture.at(-0.5, 0))
        try f.commit(try stroke.result())
        XCTAssertEqual(try f.pixel(-0.5, 0, surface: surface)[..<3], [0, 0, 255])
        let finish = try f.pixel(-0.5, 0, map: .finish, surface: surface)
        XCTAssertEqual(Int(finish[1]), 230, accuracy: 1)
        XCTAssertEqual(Int(finish[2]), 255, accuracy: 1)
        let far = try f.pixel(0.8, 0.4, map: .finish, surface: surface)
        XCTAssertEqual(Int(far[1]), 102, accuracy: 1)
        XCTAssertEqual(Int(far[2]), 51, accuracy: 1)
        // This piece runs with U along +X and V along +Y. The slope left of the top rises toward +U, so its normal leans to -U.
        let left = try f.pixel(-0.65, 0, map: .normal, surface: surface), right = try f.pixel(-0.35, 0, map: .normal, surface: surface)
        XCTAssertLessThan(left[0], 120)
        XCTAssertGreaterThan(right[0], 135)
        XCTAssertEqual(try f.pixel(0.8, 0.4, map: .normal, surface: surface), [128, 128, 255, 255])
        let material = f.doc.materials[f.material]!
        XCTAssertEqual(material.normalScale, 1)
        XCTAssertEqual(material.roughnessFactor, 1)
        // One switched off channel stays as it was.
        var g = try PaintFixture()
        let rough = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]),
                                    brush: hard { $0.values = PaintValues(roughness: 0) }, view: g.view)
        try rough.move(to: PaintFixture.at(-0.5, 0))
        try g.commit(try rough.result())
        XCTAssertNil(g.stack?.maps[.color])
        XCTAssertEqual(try g.pixel(-0.5, 0, map: .finish, surface: surface)[1], 0)
        XCTAssertEqual(Int(try g.pixel(-0.5, 0, map: .finish, surface: surface)[2]), 51, accuracy: 1)
        XCTAssertThrowsError(try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]),
                                             brush: hard { $0.values = PaintValues() }, view: f.view))
    }

    // MARK: PAINT-03

    private func image(_ size: Int, _ color: [UInt8]) throws -> PolyCore.ImageResource {
        let bytes = Data((0..<size * size).flatMap { i in i % 7 == 0 ? [10, 200, 30, 255] : color })
        return PolyCore.ImageResource(name: "Original", format: .png, width: size, height: size, encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: bytes, width: size, height: size).get())
    }

    func testRemovingLayersRestoresTheMaterialAndUndoWorks() throws {
        let color = try image(256, [200, 100, 50, 255]), finish = try image(128, [0, 90, 180, 255])
        let f = try PaintFixture { m, doc in
            doc.images = [color.id: color, finish.id: finish]
            m.baseColorFactor = [1, 1, 1, 1]
            m.baseColorTexture = TextureBinding(imageID: color.id)
            m.metallicRoughnessTexture = TextureBinding(imageID: finish.id)
            m.emissiveFactor = [2, 1, 0]
        }
        let before = f.doc, history = TransactionHistory(initialSnapshot: f.doc)
        func run(_ change: PaintLayersChange) throws {
            guard case .committed = history.commit(command: .setPaintLayers(change)) else { return XCTFail("The step failed.") }
        }
        var stack = try f.start(size: nil)
        XCTAssertEqual(stack.width, 256)
        let surface = try f.surface(stack)
        let compositor = PaintCompositor(images: f.doc.images)
        func change(_ to: PaintStack) throws -> PaintLayersChange {
            try PaintCompositor(images: history.currentSnapshot.images)
                .change("Paint", materialID: f.material, name: "Clay", from: history.currentSnapshot.paintStacks[f.material], to: to, images: history.currentSnapshot.images)
        }
        // An empty layer leaves the maps alone.
        try run(change(stack))
        XCTAssertEqual(history.currentSnapshot.materials, before.materials)
        var hashes = [history.currentSnapshot.semanticHash()]
        for x in [-0.6, 0.0, 0.6] {
            let stroke = try PaintStroke(stack: history.currentSnapshot.paintStacks[f.material]!, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: compositor,
                                         brush: hard { $0.values = PaintValues(color: [1, 0, 0], roughness: 0.1) }, view: f.view)
            try stroke.move(to: PaintFixture.at(x, 0))
            stack = try stroke.result()
            try run(change(stack))
            hashes.append(history.currentSnapshot.semanticHash())
        }
        XCTAssertEqual(Set(hashes).count, 4)
        // Unpainted texels keep the original pixels.
        let made = history.currentSnapshot.materials[f.material]!.baseColorTexture!.imageID
        let pixels = try XCTUnwrap(ColorService.decodeRGBA8(data: history.currentSnapshot.images[made]!.encodedBytes, isSRGB: true)).bytes
        XCTAssertEqual(Array(pixels[..<16]), [10, 200, 30, 255, 200, 100, 50, 255, 200, 100, 50, 255, 200, 100, 50, 255])
        // A stroke in history costs less than the whole maps do.
        for i in (0..<3).reversed() {
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), hashes[i])
        }
        for i in 1...3 { _ = try history.redo().get(); XCTAssertEqual(history.currentSnapshot.semanticHash(), hashes[i]) }
        try run(.remove(history.currentSnapshot.paintStacks[f.material]!, from: f.material, keepingMaps: false))
        XCTAssertEqual(history.currentSnapshot.semanticHash(), before.semanticHash())
        XCTAssertEqual(history.currentSnapshot.images, before.images)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hashes[3])
        // Flattening keeps the look.
        let look = history.currentSnapshot.materials
        try run(.remove(history.currentSnapshot.paintStacks[f.material]!, from: f.material, keepingMaps: true))
        XCTAssertEqual(history.currentSnapshot.materials, look)
        XCTAssertTrue(history.currentSnapshot.paintStacks.isEmpty)
    }

    func testStackSurvivesItsFileAndDamageIsFound() throws {
        let f = try PaintFixture()
        var stack = try f.start(layers: [PaintLayer(name: "Unten", opacity: 0.3, blend: .overlay, hasMask: true), PaintLayer(name: "Oben")])
        let surface = try f.surface(stack)
        for layer in stack.layers {
            let stroke = try PaintStroke(stack: stack, layer: layer.id, surface: surface, slot: 0, compositor: .init(images: [:]),
                                         brush: hard { $0.values = PaintValues(color: [1, 0.5, 0], metalness: 1, height: 0.8); $0.hardness = 0 }, view: f.view)
            try stroke.move(to: PaintFixture.at(0, 0))
            stack = try stroke.result()
        }
        stack = try stack.applying(.mask(stack.layers[0].id, .hide))
        var g = f
        try g.commit(stack)
        stack = g.stack!
        let data = try stack.encoded()
        XCTAssertEqual(try PaintStack(encoded: data), stack)
        XCTAssertEqual(try PaintStack(encoded: data).encoded(), data)
        for bad in [Data(), data.dropLast(), data + [0], Data(data.prefix(9)) + data.dropFirst(10)] { XCTAssertThrowsError(try PaintStack(encoded: bad)) }
        var flipped = data
        flipped[data.count - 40] ^= 0xFF
        XCTAssertThrowsError(try { let s = try PaintStack(encoded: flipped); if s != stack { throw PaintStack.damaged } }())
    }

    func testCommandsCannotLeaveLayersBehind() throws {
        var f = try PaintFixture()
        let stack = try f.start(), surface = try f.surface(stack)
        try f.commit(try stack.filling(.object, layer: stack.layers[0].id, values: .init(color: [1, 0, 0]), surface: surface, slot: 0, compositor: .init(images: [:])))
        func run(_ c: DocumentCommand) throws -> DocumentSnapshot { try DocumentReducer.apply(command: c, to: f.doc, selection: .init()).get().snapshot }
        var material = f.doc.materials[f.material]!
        material.emissiveFactor = [3, 1, 0]
        XCTAssertNotNil(try run(.updateMaterial(material: material)).paintStacks[f.material])
        material.baseColorTexture = nil
        XCTAssertThrowsError(try run(.updateMaterial(material: material))) { XCTAssertTrue($0.localizedDescription.contains("paint layers"), $0.localizedDescription) }
        // A stale step changes nothing.
        XCTAssertThrowsError(try run(.setPaintLayers(.remove(stack, from: f.material, keepingMaps: false))))
        // A copy gets its own maps.
        let copy = MaterialID(), doubled = try run(.duplicateMaterial(materialID: f.material, newID: copy))
        XCTAssertTrue(doubled.paintStacks[copy]!.generatedImageIDs.isDisjoint(with: doubled.paintStacks[f.material]!.generatedImageIDs))
        XCTAssertEqual(doubled.paintStacks[copy]?.layers, doubled.paintStacks[f.material]?.layers)
        XCTAssertEqual(try run(.removeUnusedResources).images, f.doc.images)
        // Locked objects are not painted.
        var locked = f.doc
        locked.objects[f.object]?.locked = true
        let removal = PaintLayersChange.remove(f.stack!, from: f.material, keepingMaps: false, objectID: f.object)
        XCTAssertThrowsError(try DocumentReducer.apply(command: .setPaintLayers(removal), to: locked, selection: .init()).get())
    }

    // MARK: PAINT-04 and PAINT-05

    func testTipsShapeAndPicturesColorTheBrush() throws {
        for tip in PaintTip.allCases where tip != .round {
            let picture = try XCTUnwrap(tip.picture)
            let mean = stride(from: 0, to: picture.bytes.count, by: 4).reduce(0) { $0 + Int(picture.bytes[$1]) } / (picture.width * picture.height)
            XCTAssertTrue((8..<240).contains(mean), "\(tip) \(mean)")
        }
        // White on the left half, nothing on the right.
        let half = PaintPicture(name: "Half", width: 2, height: 1, rgba: [255, 255, 255, 255, 0, 0, 0, 255])!
        let two = PaintPicture(name: "Two", width: 2, height: 1, rgba: [0, 255, 0, 255, 0, 0, 255, 255])!
        func paint(_ change: (inout PaintBrush) -> Void, _ moves: [SIMD2<Double>] = [PaintFixture.at(-0.5, 0)]) throws -> (PaintFixture, PaintSurface) {
            var f = try PaintFixture()
            let stack = try f.start(), surface = try f.surface(stack)
            let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: hard(change), view: f.view)
            for m in moves { try stroke.move(to: m) }
            try f.commit(try stroke.result())
            return (f, surface)
        }
        var (f, s) = try paint { $0.tip = half }
        XCTAssertEqual(try f.pixel(-0.65, 0, surface: s)[0], 255)
        XCTAssertNotEqual(try f.pixel(-0.35, 0, surface: s)[0], 255)
        // Turned half around.
        (f, s) = try paint { $0.tip = half; $0.angle = 180 }
        XCTAssertNotEqual(try f.pixel(-0.65, 0, surface: s)[0], 255)
        XCTAssertEqual(try f.pixel(-0.35, 0, surface: s)[0], 255)
        // Following a stroke to the left turns it as well. The left half of the tip trails.
        (f, s) = try paint({ $0.tip = half; $0.followsStroke = true; $0.spacing = 4 }, [PaintFixture.at(-0.5, 0), PaintFixture.at(-0.51, 0)])
        XCTAssertEqual(try f.pixel(-0.35, 0, surface: s)[0], 255)
        XCTAssertNotEqual(try f.pixel(-0.65, 0, surface: s)[0], 255)
        (f, s) = try paint { $0.picture = two }
        XCTAssertEqual(try f.pixel(-0.65, 0, surface: s)[..<3], [0, 255, 0])
        XCTAssertEqual(try f.pixel(-0.35, 0, surface: s)[..<3], [0, 0, 255])
        // Wide spacing leaves gaps, scatter leaves the line, light pressure paints smaller.
        (f, s) = try paint({ $0.radius = 0.05; $0.spacing = 3 }, [PaintFixture.at(-0.8, 0), PaintFixture.at(-0.2, 0)])
        XCTAssertEqual(try f.pixel(-0.5, 0, surface: s)[0], 255)
        XCTAssertNotEqual(try f.pixel(-0.65, 0, surface: s)[0], 255)
        (f, s) = try paint({ $0.radius = 0.03; $0.scatter = 3 }, [PaintFixture.at(-0.8, 0), PaintFixture.at(-0.2, 0)])
        var off = 0
        for y in stride(from: 0.05, to: 0.17, by: 0.01) { for x in stride(from: -0.8, to: -0.2, by: 0.02) where try f.pixel(x, y, surface: s)[0] == 255 { off += 1 } }
        XCTAssertGreaterThan(off, 5)
        XCTAssertThrowsError(try paint { $0.spacing = 0 })
    }

    func testPressureChangesSizeAndStrength() throws {
        let f = try PaintFixture(), stack = try f.start(), surface = try f.surface(stack)
        func covered(_ pressure: Double, _ change: (inout PaintBrush) -> Void) throws -> (count: Int, most: UInt8) {
            let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: hard(change), view: f.view)
            try stroke.move(to: PaintFixture.at(-0.5, 0), pressure: pressure)
            let blocks = try stroke.result().layers[0].planes[.color]!.values
            let alphas = blocks.flatMap { b in (0..<PaintBlock.texels).map { b.pixels.bytes[$0 * 4 + 3] } }
            return (alphas.filter { $0 > 0 }.count, alphas.max() ?? 0)
        }
        let full = try covered(1) { $0.pressureSizes = true }, light = try covered(0.3) { $0.pressureSizes = true }
        XCTAssertLessThan(light.count, full.count / 3)
        XCTAssertEqual(try covered(0.5) { $0.pressureStrengthens = true }.most, 128)
    }

    func testStencilPaintsThroughThePicture() throws {
        var f = try PaintFixture()
        let stack = try f.start(), surface = try f.surface(stack)
        // Red, green / blue, clear.
        let picture = PaintPicture(name: "Four", width: 2, height: 2, rgba: [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 0, 0, 0, 0])!
        let stencil = PaintStencil(picture: picture, center: PaintFixture.at(0, 0), size: [100, 60])
        let brush = hard { $0.radius = 2; $0.values = PaintValues(color: [1, 1, 1], roughness: 1) }
        let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: brush, view: f.view, stencil: stencil)
        try stroke.move(to: PaintFixture.at(0.1, 0))
        try f.commit(try stroke.result())
        XCTAssertEqual(try f.pixel(-0.4, 0.2, surface: surface)[..<3], [255, 0, 0])
        XCTAssertEqual(try f.pixel(0.4, 0.2, surface: surface)[..<3], [0, 255, 0])
        XCTAssertEqual(try f.pixel(-0.4, -0.2, surface: surface)[..<3], [0, 0, 255])
        let bare = try f.pixel(0.8, 0.4, surface: surface)
        XCTAssertEqual(try f.pixel(0.4, -0.2, surface: surface), bare)
        XCTAssertEqual(Int(try f.pixel(0.4, 0.2, map: .finish, surface: surface)[1]), 255)
        XCTAssertEqual(Int(try f.pixel(0.4, -0.2, map: .finish, surface: surface)[1]), 102, accuracy: 1)
        // A quarter turn clockwise moves red from the top left to the top right.
        let map = PaintStencil(picture: picture, center: [50, 50], size: [20, 20], angle: 90).map
        let p = SIMD3<Double>(55, 45, 1)
        XCTAssertEqual(simd_dot(map.u, p), 0.25, accuracy: 1e-9)
        XCTAssertEqual(simd_dot(map.v, p), 0.25, accuracy: 1e-9)
    }

    // MARK: PAINT-06

    func testFillRegions() throws {
        let f = try PaintFixture()
        let base = try f.start(), id = base.layers[0].id, surface = try f.surface(base), compositor = PaintCompositor(images: [:])
        func hit(_ x: Double, _ y: Double) throws -> PaintSurface.Hit {
            let ray = f.view.ray(at: PaintFixture.at(x, y))!
            return try XCTUnwrap(surface.hit(origin: ray.origin, direction: ray.direction))
        }
        func filled(_ region: PaintRegion, on stack: PaintStack? = nil) throws -> PaintFixture {
            var g = f
            try g.commit(try (stack ?? base).filling(region, layer: id, values: .init(color: [0, 0, 1]), surface: surface, slot: 0, compositor: compositor))
            return g
        }
        func isBlue(_ g: PaintFixture, _ x: Double, _ y: Double) throws -> Bool { Array(try g.pixel(x, y, surface: surface)[..<3]) == [0, 0, 255] }
        let whole = try filled(.object)
        XCTAssertTrue(try isBlue(whole, -0.5, 0) && isBlue(whole, 0.5, 0))
        XCTAssertLessThan(whole.stack!.storedBytes, 4096, "Even paint takes almost no space.")
        for region in [PaintRegion.island(try hit(0.5, 0)), .faces([try hit(0.5, 0).faceID])] {
            let one = try filled(region)
            XCTAssertTrue(try isBlue(one, 0.01, 0) && isBlue(one, 0.99, 0.49))
            XCTAssertFalse(try isBlue(one, -0.02, 0))
        }
        // A red band across the seam is one connected area. A second band apart from it is not.
        let bands = try PaintStroke(stack: base, layer: id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.radius = 0.08 }, view: f.view)
        try bands.move(to: PaintFixture.at(-0.4, 0.3)); try bands.move(to: PaintFixture.at(0.4, 0.3))
        let first = try bands.result()
        let second = try PaintStroke(stack: first, layer: id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.radius = 0.08 }, view: f.view)
        try second.move(to: PaintFixture.at(-0.4, -0.3)); try second.move(to: PaintFixture.at(0.4, -0.3))
        let similar = try filled(.similar(try hit(-0.3, 0.3), tolerance: 0.05), on: try second.result())
        XCTAssertTrue(try isBlue(similar, -0.4, 0.3) && isBlue(similar, 0.4, 0.3) && isBlue(similar, 0.005, 0.3) && isBlue(similar, -0.005, 0.3))
        XCTAssertFalse(try isBlue(similar, 0.4, -0.3) || isBlue(similar, 0, 0))
        XCTAssertEqual(try similar.pixel(0.4, -0.3, surface: surface)[..<3], [255, 0, 0])
        XCTAssertThrowsError(try filled(.faces([])))
    }

    func testGradientsFollowTheDrag() throws {
        let f = try PaintFixture()
        let base = try f.start(), id = base.layers[0].id, surface = try f.surface(base)
        func made(_ gradient: PaintGradient) throws -> PaintFixture {
            var g = f
            try g.commit(try base.filling(.object, layer: id, values: .init(color: [1, 1, 1]), gradient: gradient, view: f.view, surface: surface, slot: 0, compositor: .init(images: [:])))
            return g
        }
        func light(_ g: PaintFixture, _ x: Double, _ y: Double) throws -> Double { Double(ColorService.sRGBToLinear(Float(try g.pixel(x, y, surface: surface)[0]) / 255)) }
        let line = try made(PaintGradient(start: PaintFixture.at(-0.8, 0), end: PaintFixture.at(0.8, 0), endColor: [0, 0, 0]))
        for x in stride(from: -0.75, through: 0.75, by: 0.1) { XCTAssertEqual(try light(line, x, 0.2), (0.8 - x) / 1.6, accuracy: 0.02) }
        // The step across the seam is no larger than elsewhere.
        XCTAssertEqual(try light(line, -0.005, 0), try light(line, 0.005, 0), accuracy: 0.015)
        let ring = try made(PaintGradient(isRadial: true, start: PaintFixture.at(0, 0), end: PaintFixture.at(0.4, 0), endColor: [0, 0, 0]))
        for a in stride(from: 0.0, to: 6, by: 0.5) { XCTAssertEqual(try light(ring, 0.2 * cos(a), 0.2 * sin(a)), 0.5, accuracy: 0.03) }
        XCTAssertThrowsError(try made(PaintGradient(start: [5, 5], end: [5, 5])))
    }

    func testSmearBlurAndCloneCrossTheSeam() throws {
        let f = try PaintFixture()
        let base = try f.start(), id = base.layers[0].id, surface = try f.surface(base), compositor = PaintCompositor(images: [:])
        // White on the left piece, black on the right one.
        func hit(_ x: Double) -> PaintSurface.Hit { let r = f.view.ray(at: PaintFixture.at(x, 0))!; return surface.hit(origin: r.origin, direction: r.direction)! }
        var stack = try base.filling(.island(hit(-0.5)), layer: id, values: .init(color: [1, 1, 1]), surface: surface, slot: 0, compositor: compositor)
        stack = try stack.filling(.island(hit(0.5)), layer: id, values: .init(color: [0, 0, 0]), surface: surface, slot: 0, compositor: compositor)
        func light(_ g: PaintFixture, _ x: Double, _ y: Double = 0) throws -> Double { Double(ColorService.sRGBToLinear(Float(try g.pixel(x, y, surface: surface)[0]) / 255)) }
        func run(_ tool: PaintBrush.Tool, _ moves: [SIMD2<Double>], source: PaintSurface.Hit? = nil, on stack: PaintStack) throws -> PaintFixture {
            var g = f
            let stroke = try PaintStroke(stack: stack, layer: id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.tool = tool; $0.radius = 0.15; $0.hardness = 0.7 }, view: f.view,
                                         cloneSource: source)
            for m in moves { try stroke.move(to: m) }
            try g.commit(try stroke.result())
            return g
        }
        let smeared = try run(.smear, [PaintFixture.at(-0.2, 0), PaintFixture.at(0.3, 0)], on: stack)
        XCTAssertGreaterThan(try light(smeared, 0.1), 0.3)
        XCTAssertLessThan(try light(smeared, 0.1, 0.3), 0.01)
        let blurred = try run(.blur, [PaintFixture.at(0, -0.1), PaintFixture.at(0, 0.1), PaintFixture.at(0, -0.1), PaintFixture.at(0, 0.1)], on: stack)
        XCTAssertGreaterThan(try light(blurred, 0.02), 0.15)
        XCTAssertLessThan(try light(blurred, -0.02), 0.85)
        XCTAssertGreaterThan(try light(blurred, -0.02), try light(blurred, 0.02))
        // A green spot on the left, copied to the right.
        let spot = try PaintStroke(stack: stack, layer: id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.radius = 0.06; $0.values.color = [0, 1, 0] }, view: f.view)
        try spot.move(to: PaintFixture.at(-0.5, 0))
        let copied = try run(.clone, [PaintFixture.at(0.5, 0)], source: hit(-0.5), on: try spot.result())
        XCTAssertEqual(try copied.pixel(0.5, 0, surface: surface)[..<3], [0, 255, 0])
        XCTAssertEqual(try light(copied, 0.59), 1, accuracy: 0.1)
        XCTAssertLessThan(try light(copied, 0.7), 0.01)
        XCTAssertThrowsError(try run(.clone, [PaintFixture.at(0.5, 0)], on: stack))
    }

    // MARK: Libraries and wear

    func testLinkedMaterialsBringTheirLayers() throws {
        var f = try PaintFixture()
        let stack = try f.start(), id = stack.layers[0].id, surface = try f.surface(stack), compositor = PaintCompositor(images: [:])
        try f.commit(try stack.filling(.object, layer: id, values: .init(color: [1, 0, 0]), surface: surface, slot: 0, compositor: compositor))
        func apply(_ c: DocumentCommand, _ d: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: c, to: d, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty()
        var shot = try apply(try LibraryService.prepare(.link, source: f.doc, path: "a.macpoly", destination: empty).command(), empty)
        let link = try XCTUnwrap(shot.libraryLinks.first), local = link.localID(f.material)
        let brought = try XCTUnwrap(shot.paintStacks[local])
        XCTAssertEqual(brought.layers, f.stack?.layers)
        XCTAssertTrue(brought.isShown(by: shot.materials[local]!))
        // An update upstream arrives without questions, layers and pixels together.
        try f.commit(try f.stack!.filling(.object, layer: id, values: .init(color: [0, 1, 0]), surface: surface, slot: 0, compositor: compositor))
        f.doc.generation += 1
        let plan = try LibraryService.prepare(.resync(link.id), source: f.doc, path: "a.macpoly", destination: shot)
        XCTAssertTrue(plan.conflicts.isEmpty)
        shot = try apply(try plan.command(), shot)
        XCTAssertEqual(shot.paintStacks[local]?.layers, f.stack?.layers)
        XCTAssertEqual(shot.images[link.localID(f.stack!.maps[.color]![1001]!)]?.sha256, f.doc.images[f.stack!.maps[.color]![1001]!]?.sha256)
        // Links without paint keep the baseline they always had.
        let plain = try PaintFixture().doc
        let bare = try apply(try LibraryService.prepare(.link, source: plain, path: "a.macpoly", destination: empty).command(), empty)
        XCTAssertFalse(bare.libraryLinks[0].records.contains { $0.fields["paint layers"] != nil })
    }

    func testPaintLiesBelowWear() throws {
        var f = try PaintFixture()
        let original = f.doc.materials[f.material]!
        let images = (0..<2).map { PolyCore.ImageResource(name: "\($0)", format: .png, width: 1, height: 1, encodedBytes: Data([UInt8($0)])) }
        let worn = SurfaceWear.wornMaterial(from: original, id: MaterialID(), name: "Worn", baseColor: images[0].id, metallicRoughness: images[1].id, uvLayerID: nil)
        let record = SurfaceWear(recipe: SurfaceWearPreset.wood.recipe(size: 2), slots: [.init(index: 0, original: f.material, worn: worn.id, images: images.map(\.id))],
                                 slotCount: 1, uvLayerID: 0, source: "x")
        f.doc = try DocumentReducer.apply(command: .setSurfaceWear(objectID: f.object, wear: record, materials: [worn], images: images), to: f.doc, selection: .init()).get().snapshot
        let stack = try f.start(), surface = try f.surface(stack)
        let painted = try stack.filling(.object, layer: stack.layers[0].id, values: .init(color: [1, 0, 0]), surface: surface, slot: 0, compositor: .init(images: [:]))
        let wrong = try PaintCompositor(images: [:]).change("", materialID: worn.id, name: "", from: nil, to: painted, images: [:])
        XCTAssertThrowsError(try DocumentReducer.apply(command: .setPaintLayers(wrong), to: f.doc, selection: .init()).get()) {
            XCTAssertTrue($0.localizedDescription.contains("wear"), $0.localizedDescription)
        }
        try f.commit(painted)
        XCTAssertEqual(f.doc.objects[f.object]?.kind.meshData?.materialSlots, [worn.id], "The wear stays on.")
        // Taking the wear off shows the paint.
        let bare = try DocumentReducer.apply(command: .setSurfaceWear(objectID: f.object, wear: nil, materials: [], images: []), to: f.doc, selection: .init()).get().snapshot
        XCTAssertEqual(bare.objects[f.object]?.kind.meshData?.materialSlots, [f.material])
        XCTAssertNotNil(bare.materials[f.material]?.baseColorTexture)
        XCTAssertEqual(bare.paintStacks[f.material], f.stack)
    }

    // MARK: Maps

    func testTilesNodesAndOtherUVMaps() throws {
        // Every tile of a set gets its own flattened image.
        let a = try image(64, [200, 0, 0, 255]), b = try image(64, [0, 0, 200, 255])
        var f = try PaintFixture { m, doc in
            doc.images = [a.id: a, b.id: b]
            m.baseColorFactor = [1, 1, 1, 1]
            m.baseColorTexture = TextureBinding(imageID: a.id, udimTiles: [1002: b.id])
        }
        let tiled = try MeshHandle.buildFromRaw(positions: PaintFixture.positions, faceCornerCounts: [4, 4], faceVertexIndices: [0, 1, 2, 3, 1, 4, 5, 2],
                                                cornerUVs: [[0.02, 0.02], [0.98, 0.02], [0.98, 0.98], [0.02, 0.98], [1.02, 0.02], [1.98, 0.02], [1.98, 0.98], [1.02, 0.98]]).get().mesh
        let surface = try PaintSurface(mesh: tiled, transform: matrix_identity_double4x4, width: 64, height: 64, isTiled: true)
        XCTAssertEqual(try surface.prepare(slot: 0), [1001, 1002])
        var stack = try PaintStack.start(for: f.doc.materials[f.material]!, images: f.doc.images, renderUVLayer: 0, tiles: [1001, 1002]).applying(.add(PaintLayer(name: "Paint")))
        let compositor = PaintCompositor(images: f.doc.images)
        let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: compositor, brush: hard { $0.values.color = [0, 1, 0] }, view: f.view)
        try stroke.move(to: PaintFixture.at(0, 0))
        stack = try stroke.result()
        try f.commit(stack)
        let binding = try XCTUnwrap(f.doc.materials[f.material]?.baseColorTexture)
        XCTAssertEqual(binding.udimTiles?.count, 1)
        let first = try f.pixels(tile: 1001), second = try f.pixels(tile: 1002)
        XCTAssertEqual(Array(first[(32 * 64 + 60) * 4..<(32 * 64 + 60) * 4 + 3]), [0, 255, 0])
        XCTAssertEqual(Array(second[(32 * 64 + 4) * 4..<(32 * 64 + 4) * 4 + 3]), [0, 255, 0])
        XCTAssertEqual(Array(second[4..<7]), [0, 0, 200])

        var material = MaterialResource(name: "Nodes")
        material.shaderGraph = ShaderNodeGraph()
        XCTAssertThrowsError(try PaintStack.start(for: material, images: [:], renderUVLayer: 0, tiles: [1001]))
        material = MaterialResource(name: "Bumps")
        material.normalTexture = TextureBinding(imageID: a.id, uvLayerID: 3)
        material.baseColorTexture = TextureBinding(imageID: a.id)
        let half = try PaintStack.start(for: material, images: [a.id: a], renderUVLayer: 0, tiles: [1001]).applying(.add(PaintLayer(name: "Paint")))
        XCTAssertNotNil(half.heightProblem)
        XCTAssertThrowsError(try PaintStroke(stack: half, layer: half.layers[0].id, surface: PaintSurface(mesh: f.mesh, transform: matrix_identity_double4x4, width: 64, height: 64, isTiled: false),
                                             slot: 0, compositor: compositor, brush: hard { $0.values = PaintValues(height: 1) }, view: f.view))
    }

    func testPNGBandsMatchAWholeFile() throws {
        let width = 300, height = 290
        var pixels = (0..<width * height * 4).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 7)) }
        for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = 255 }
        func file(_ p: [UInt8]) -> Data {
            let layout = PaintPNG.Layout(width: width, height: height)
            return p.withUnsafeBufferPointer { b in
                PaintPNG.file(layout, bands: (0..<layout.bands).map { PaintPNG.band(b.baseAddress! + $0 * 128 * width * 4, width: width, rows: layout.rows($0)) })
            }
        }
        let old = file(pixels)
        XCTAssertEqual(ColorService.decodeRGBA8(data: old, isSRGB: true)?.bytes, pixels)
        XCTAssertEqual(ColorService.decodeRGBA8(data: old, isSRGB: false)?.bytes, pixels)
        pixels[200 * width * 4] ^= 0x55
        let new = file(pixels)
        func image(_ d: Data) -> PolyCore.ImageResource { PolyCore.ImageResource(id: ImageID(bytes16: [UInt8](repeating: 1, count: 16)), name: "", format: .png, width: width, height: height, encodedBytes: d) }
        let patch = PaintPNG.Patch(old: image(old), new: image(new))
        XCTAssertLessThan(patch.estimatedBytes, old.count)
        XCTAssertEqual(try patch.applying(to: image(old), forward: true).encodedBytes, new)
        XCTAssertEqual(try patch.applying(to: image(new), forward: false).encodedBytes, old)
        XCTAssertThrowsError(try patch.applying(to: image(new), forward: true))
        XCTAssertNil(PaintPNG.parse(try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: width, height: height).get()))
    }

    func testPreviewMatchesTheResult() throws {
        var f = try PaintFixture()
        let stack = try f.start(), surface = try f.surface(stack)
        let brush = hard { $0.values = PaintValues(color: [1, 1, 0], height: 1); $0.hardness = 0.1 }
        let empty = try PaintCompositor(images: [:]).change("", materialID: f.material, name: "", from: nil,
                                                            to: stack.filling(.object, layer: stack.layers[0].id, values: .init(color: [0, 0, 0], height: 0.5), surface: surface, slot: 0,
                                                                              compositor: .init(images: [:])), images: [:])
        let stroke = try PaintStroke(stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: .init(images: [:]), brush: brush, view: f.view, maps: empty.after!.maps)
        try stroke.move(to: PaintFixture.at(-0.2, 0))
        _ = stroke.takePreviewRegions()
        try stroke.move(to: PaintFixture.at(0.2, 0))
        let live = stroke.takePreviewRegions(replay: true)
        XCTAssertTrue(stroke.takePreviewRegions().isEmpty)
        try f.commit(try stroke.result())
        for map in [PaintMap.color, .normal] {
            let whole = try f.pixels(map)
            let mine = live.filter { $0.imageID == empty.after!.maps[map]![1001] }
            XCTAssertFalse(mine.isEmpty)
            for r in mine {
                for y in 0..<r.height {
                    let i = ((r.y + y) * 512 + r.x) * 4
                    XCTAssertEqual(Array(r.bytes[y * r.width * 4..<(y + 1) * r.width * 4]), Array(whole[i..<i + r.width * 4]))
                }
            }
        }
    }

    func testStrokeStaysClosedWhereTheSurfaceTurnsAway() throws {
        // A square that leans back by 84 degrees, so ten points on the canvas are a hundred on the surface.
        let lean = 84 * Double.pi / 180
        let mesh = try MeshHandle.buildFromRaw(positions: [[-0.5, -1, 0], [0.5, -1, 0], [0.5, 1, 0], [-0.5, 1, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                               cornerUVs: [[0.25, 1], [0.75, 1], [0.75, 0], [0.25, 0]]).get().mesh
        let turn = simd_double4x4(rows: [[1, 0, 0, 0], [0, cos(lean), -sin(lean), 0], [0, sin(lean), cos(lean), 0], [0, 0, 0, 1]])
        let layer = PaintLayer(name: "Paint"), clay = MaterialResource(name: "Clay")
        let stack = try PaintStack.start(for: clay, images: [:], renderUVLayer: mesh.renderUVLayerID, tiles: [1001], size: 512).applying(.add(layer))
        let surface = try PaintSurface(mesh: mesh, transform: turn, width: 512, height: 512, isTiled: false)
        let compositor = PaintCompositor(images: [:])
        var brush = PaintBrush()
        brush.radius = 5
        brush.hardness = 1
        brush.values = PaintValues(color: [1, 0, 0])
        let stroke = try PaintStroke(stack: stack, layer: layer.id, surface: surface, slot: 0, compositor: compositor, brush: brush, view: PaintFixture.view())
        try stroke.move(to: PaintFixture.at(0, 0.08))
        try stroke.move(to: PaintFixture.at(0, -0.08))
        let made = try XCTUnwrap(stroke.result().layers.first?.planes[.color])
        func alpha(_ x: Int, _ y: Int) -> UInt8 {
            let side = PaintBlock.side
            return made[PaintPlace(tile: 1001, x: x / side, y: y / side)]?.pixels.bytes[(y % side * side + x % side) * 4 + 3] ?? 0
        }
        // Eight texels beside the middle, a stroke of separate dabs has notches.
        for y in 80..<430 { for x in [248, 256, 264] { XCTAssertGreaterThan(alpha(x, y), 250, "\(x), \(y)") } }
    }

    func testIncrementalDabsUpdateOnlyChangedTexelsIncludingNormalEdges() throws {
        var f = try PaintFixture()
        let layer = PaintLayer(name: "Enamel", opacity: 0.8), stack = try f.start(layers: [layer])
        let surface = try f.surface(stack), tools = PaintCompositor(images: [:])
        let base = PaintValues(color: [0.2, 0.5, 0.75], roughness: 0.2, metalness: 0.1, height: 0.5)
        try f.commit(stack.filling(.object, layer: layer.id, values: base, surface: surface, slot: 0, compositor: tools))
        let initial = try XCTUnwrap(f.stack)
        var shown: [ImageID: [UInt8]] = [:]
        for map in PaintMap.allCases {
            shown[try XCTUnwrap(initial.maps[map]?[1001])] = try f.pixels(map)
        }
        var brush = PaintBrush()
        brush.radius = 5
        brush.values = PaintValues(color: [1, 0.35, 0.01], roughness: 0.7, metalness: 1, height: 0.76)
        let stroke = try PaintStroke(stack: initial, layer: layer.id, surface: surface, slot: 0,
                                     compositor: .init(images: f.doc.images), brush: brush, view: f.view)
        // Cross a block corner in the left UV island, then the rotated seam.
        for x in [-0.58, -0.54, -0.43, 0.02, 0.18] {
            try stroke.move(to: PaintFixture.at(x, -0.04))
            let regions = stroke.takePreviewRegions()
            XCTAssertFalse(regions.isEmpty)
            if x == -0.58 {
                XCTAssertLessThan(regions.reduce(0) { $0 + $1.bytes.count }, PaintBlock.bytes)
            }
            for r in regions {
                for j in 0..<r.height {
                    let a = ((r.y + j) * initial.width + r.x) * 4, b = j * r.width * 4
                    shown[r.imageID]!.replaceSubrange(a..<(a + r.width * 4), with: r.bytes[b..<(b + r.width * 4)])
                }
            }
        }
        try f.commit(stroke.result())
        for map in PaintMap.allCases {
            let expected = try f.pixels(map)
            XCTAssertTrue(shown[initial.maps[map]![1001]!] == expected, "All preview pixels match the saved \(map) map.")
        }
    }

}
