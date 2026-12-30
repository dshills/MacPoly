@testable import PolyCore
import PolyGeometry
import XCTest
import simd

/// Strokes and fills at the borders of UV squares, and brushes with a direction on the mirrored side.
final class PaintFixStrokeTests: XCTestCase {
    /// The board of `PaintFixture`, with a place in the map for every corner: left then right, each counterclockwise from its lower left.
    private struct Board {
        let mesh: MeshHandle, surface: PaintSurface, compositor: PaintCompositor, view: PaintView, images: [ImageID: PolyCore.ImageResource]
        var stack: PaintStack
        var layer: UUID { stack.layers[0].id }

        init(_ uvs: [SIMD2<Float>], tiles: [Int] = [1001], isTiled: Bool = false, size: Int = 256, image: PolyCore.ImageResource? = nil, isSplit: Bool = false) throws {
            let p = PaintFixture.positions
            // Split leaves a gap between the sides. Edges at one place count as one surface.
            mesh = try MeshHandle.buildFromRaw(positions: isSplit ? p + [p[1] + [0.1, 0, 0], p[2] + [0.1, 0, 0]] : p, faceCornerCounts: [4, 4],
                                               faceVertexIndices: [0, 1, 2, 3] + (isSplit ? [6, 4, 5, 7] : [1, 4, 5, 2]), cornerUVs: uvs).get().mesh
            var clay = MaterialResource(name: "Clay")
            clay.baseColorFactor = .one
            clay.baseColorTexture = image.map { TextureBinding(imageID: $0.id) }
            images = image.map { [$0.id: $0] } ?? [:]
            stack = try PaintStack.start(for: clay, images: images, renderUVLayer: mesh.renderUVLayerID, tiles: tiles, isTiled: isTiled, size: size)
                .applying(.add(PaintLayer(name: "Paint")))
            surface = try PaintSurface(mesh: mesh, transform: matrix_identity_double4x4, width: size, height: size, isTiled: isTiled)
            compositor = PaintCompositor(images: images)
            view = try PaintFixture.view()
        }
        func hit(_ x: Double, _ y: Double) throws -> PaintSurface.Hit {
            let ray = try XCTUnwrap(view.ray(at: PaintFixture.at(x, y)))
            return try XCTUnwrap(surface.hit(origin: ray.origin, direction: ray.direction))
        }
        /// Copy all four channels before releasing the owner of the temporary buffer.
        static func rgba(_ pixels: PaintPixels, at offset: Int) -> [UInt8] {
            withExtendedLifetime(pixels) {
                Array(UnsafeBufferPointer(start: pixels.bytes + offset, count: 4))
            }
        }
        /// What the layer holds under a place on the board.
        func paint(_ x: Double, _ y: Double) throws -> [UInt8] {
            let hit = try hit(x, y), side = PaintBlock.side
            guard let block = stack.layers[0].planes[.color]?[PaintPlace(tile: try XCTUnwrap(hit.tile), x: hit.x / side, y: hit.y / side)] else { return [0, 0, 0, 0] }
            let i = (hit.y % side * side + hit.x % side) * 4
            return Self.rgba(block.pixels, at: i)
        }
        /// The maps as a commit writes them, by tile.
        func flattened() throws -> [Int: PolyCore.ImageResource] {
            let change = try compositor.change("Paint", materialID: MaterialID(), name: "Clay", from: nil, to: stack, images: images)
            return try XCTUnwrap(change.after?.maps[.color]).mapValues { id in change.images.first { $0.id == id }! }
        }
        mutating func stroke(_ places: [SIMD2<Double>], from source: PaintSurface.Hit? = nil, _ change: (inout PaintBrush) -> Void) throws {
            var brush = PaintBrush()
            brush.sizing = .scene; brush.radius = 0.2; brush.hardness = 1; brush.pressureSizes = false
            brush.values = PaintValues(color: [1, 0, 0])
            change(&brush)
            let stroke = try PaintStroke(stack: stack, layer: layer, surface: surface, slot: 0, compositor: compositor, brush: brush, view: view, cloneSource: source)
            for place in places { try stroke.move(to: place) }
            stack = try stroke.result()
        }
    }
    private static func square(_ u: ClosedRange<Float>, _ v: ClosedRange<Float>) -> [SIMD2<Float>] {
        [[u.lowerBound, v.lowerBound], [u.upperBound, v.lowerBound], [u.upperBound, v.upperBound], [u.lowerBound, v.upperBound]]
    }
    private static let apart = square(0.1...0.45, 0.2...0.8) + square(0.55...0.9, 0.2...0.8)

    // MARK: UV squares

    func testStrokeAtTheBorderOfAUVSquareStays() throws {
        let red = PolyCore.ImageResource(name: "Red", format: .png, width: 1, height: 1,
                                         encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([255, 0, 0, 255]), width: 1, height: 1).get())
        // Both pieces fill the first square up to u = 1 and v = 1. No other square belongs to the layers.
        let uvs = Self.square(0...0.5, 0...1) + Self.square(0.5...1, 0...1)
        // This one runs a little over the border, which does not make the next square part of the layers either.
        let over = Self.square(0...0.5, 0...1) + Self.square(0.5...1.01, 0...1.01)
        XCTAssertEqual(try Board(uvs, isTiled: true).surface.prepare(slot: 0), [1001])
        var board = try Board(uvs, isTiled: true, image: red)
        for layout in [uvs, over] {
            for tool in [PaintBrush.Tool.paint, .smear, .blur, .erase] {
                board = try Board(layout, isTiled: true, image: red)
                try board.stroke([PaintFixture.at(0.2, 0.4), PaintFixture.at(0.9, 0.4)]) { $0.values = PaintValues(color: [0, 1, 0]) }
                for (x, y) in [(0.9, 0.4), (0.97, 0.4), (0.9, 0.48), (0.97, 0.48)] { XCTAssertEqual(try board.paint(x, y), [0, 255, 0, 255], "\(x) \(y)") }
                if tool != .paint { try board.stroke([PaintFixture.at(0.85, 0.35), PaintFixture.at(0.95, 0.45)]) { $0.tool = tool; $0.values = PaintValues(color: [0, 1, 0]) } }
                XCTAssertEqual(Set(board.stack.layers[0].planes[.color, default: [:]].keys.map(\.tile)), [1001], "\(tool)")
                XCTAssertNoThrow(try board.flattened(), "\(tool)")
            }
        }
        // Clone reads there as well. A square without an image must not lighten the copy.
        board = try Board(uvs, isTiled: true, image: red)
        XCTAssertNoThrow(try board.stroke([PaintFixture.at(-0.5, 0)], from: try board.hit(0.98, 0.48)) { $0.tool = .clone })
        for (x, y) in [(-0.5, 0.0), (-0.49, 0.01), (-0.6, -0.1)] { XCTAssertEqual(try board.paint(x, y), [255, 0, 0, 255], "\(x) \(y)") }
    }

    /// Objects that share a material each have their own square. Paint on one leaves the squares of the others alone.
    func testPaintStaysInTheSquaresOfItsObject() throws {
        let tiles = [1001, 1002, 1003]
        var others = try Board(Self.square(1...2, 0...1) + Self.square(2...3, 0...1), tiles: tiles, isTiled: true)
        others.stack = try others.stack.filling(.object, layer: others.layer, values: .init(color: [0, 1, 0]), surface: others.surface, slot: 0, compositor: others.compositor)
        // This object ends exactly where the second square begins.
        var mine = try Board(Self.square(0...0.5, 0...1) + Self.square(0.5...1, 0...1), tiles: tiles, isTiled: true)
        mine.stack = try others.stack.filling(.object, layer: others.layer, values: .init(color: [0, 1, 0]), surface: mine.surface, slot: 0, compositor: mine.compositor)
        let before = try mine.flattened()
        XCTAssertEqual(before.count, 3)
        let start = mine.stack, right = try mine.hit(0.5, 0), left = try mine.hit(-0.5, 0)
        let drag = PaintGradient(start: PaintFixture.at(-1, 0), end: PaintFixture.at(1, 0), endColor: [0, 0, 1])
        func check(_ name: String) throws {
            let after = try mine.flattened()
            XCTAssertNotEqual(after[1001]?.encodedBytes, before[1001]?.encodedBytes, name)
            for tile in [1002, 1003] { XCTAssertEqual(after[tile]?.encodedBytes, before[tile]?.encodedBytes, "\(name) \(tile)") }
        }
        let regions: [(String, PaintRegion)] = [("object", .object), ("faces", .faces([left.faceID, right.faceID])), ("island", .island(right)), ("similar", .similar(right, tolerance: 0.1))]
        for (name, region) in regions {
            for gradient in [nil, drag] {
                mine.stack = try start.filling(region, layer: mine.layer, values: .init(color: [1, 0, 0]), gradient: gradient, view: mine.view, surface: mine.surface, slot: 0,
                                               compositor: mine.compositor)
                try check(gradient == nil ? name : "\(name) gradient")
            }
        }
        for tool in [PaintBrush.Tool.paint, .erase] {
            mine.stack = start
            try mine.stroke([PaintFixture.at(0.95, 0)]) { $0.tool = tool }
            try check("\(tool)")
        }
    }

    func testSimilarFillCrossesSeamsOnTheBorderOfTheMap() throws {
        func turned(_ uvs: [SIMD2<Float>]) -> [SIMD2<Float>] { uvs.map { [$0.y, $0.x] } }
        // The pieces meet on the surface at x = 0. In the map that edge is at the far border for one and elsewhere for the other.
        let wrapped = Self.square(0.6...1, 0.2...0.8) + Self.square(0...0.4, 0.2...0.8)
        let far = Self.square(0.6...1, 0.2...0.8) + Self.square(1.2...1.6, 0.2...0.8)
        let cases: [(String, [SIMD2<Float>], [Int])] = [("u", wrapped, [1001]), ("v", turned(wrapped), [1001]), ("tiles u", far, [1001, 1002]), ("tiles v", turned(far), [1001, 1011]),
                                                        ("inside", Self.apart, [1001])]
        for (name, uvs, tiles) in cases {
            for x in [-0.5, 0.5] {
                var board = try Board(uvs, tiles: tiles, isTiled: tiles.count > 1)
                board.stack = try board.stack.filling(.similar(try board.hit(x, 0), tolerance: 0.1), layer: board.layer, values: .init(color: [0, 0, 1]), surface: board.surface, slot: 0,
                                                      compositor: board.compositor)
                for place in [-0.9, -0.01, 0.01, 0.9] { XCTAssertEqual(try board.paint(place, 0.3), [0, 0, 255, 255], "\(name) from \(x) at \(place)") }
            }
        }
        // Paint of another color along the seam still parts the sides.
        var board = try Board(wrapped)
        try board.stroke([PaintFixture.at(0, -0.499), PaintFixture.at(0, 0.499)]) { $0.radius = 0.1 }
        board.stack = try board.stack.filling(.similar(try board.hit(-0.5, 0), tolerance: 0.1), layer: board.layer, values: .init(color: [0, 0, 1]), surface: board.surface, slot: 0,
                                              compositor: board.compositor)
        XCTAssertEqual(try board.paint(-0.9, 0), [0, 0, 255, 255])
        XCTAssertEqual(try board.paint(0, 0), [255, 0, 0, 255])
        XCTAssertEqual(try board.paint(0.9, 0), [0, 0, 0, 0])
    }

    func testSimilarFillFollowsAPieceOverTheBorderOfASquare() throws {
        func turned(_ uvs: [SIMD2<Float>]) -> [SIMD2<Float>] { uvs.map { [$0.y, $0.x] } }
        // One piece. Its faces meet on the border, or one of them lies across it.
        let meeting = Self.square(0.6...1, 0.2...0.8) + Self.square(1...1.4, 0.2...0.8), across = Self.square(0.5...0.9, 0.2...0.8) + Self.square(0.9...1.3, 0.2...0.8)
        let cases: [(String, [SIMD2<Float>], [Int])] = [("meeting u", meeting, [1001, 1002]), ("meeting v", turned(meeting), [1001, 1011]), ("across u", across, [1001, 1002]),
                                                        ("across v", turned(across), [1001, 1011]), ("one image", across, [1001]), ("one image v", turned(across), [1001])]
        for (name, uvs, tiles) in cases {
            for x in [-0.5, 0.9] {
                var board = try Board(uvs, tiles: tiles, isTiled: tiles.count > 1)
                board.stack = try board.stack.filling(.similar(try board.hit(x, 0), tolerance: 0.1), layer: board.layer, values: .init(color: [0, 0, 1]), surface: board.surface, slot: 0,
                                                      compositor: board.compositor)
                for place in [-0.95, -0.01, 0.01, 0.2, 0.3, 0.95] { XCTAssertEqual(try board.paint(place, 0.3), [0, 0, 255, 255], "\(name) from \(x) at \(place)") }
            }
        }
        // Pieces that are neighbors in the map but not on the surface stay apart.
        for (uvs, tiles) in [(meeting, [1001, 1002]), (turned(meeting), [1001, 1011])] {
            var board = try Board(uvs, tiles: tiles, isTiled: true, isSplit: true)
            board.stack = try board.stack.filling(.similar(try board.hit(-0.5, 0), tolerance: 0.1), layer: board.layer, values: .init(color: [0, 0, 1]), surface: board.surface, slot: 0,
                                                  compositor: board.compositor)
            XCTAssertEqual(try board.paint(-0.5, 0.3), [0, 0, 255, 255])
            XCTAssertEqual(try board.paint(0.5, 0.3), [0, 0, 0, 0])
        }
    }

    // MARK: Mirror

    func testMirroredTipsAndPicturesAreReflected() throws {
        // An arrow that points up and is heavier on its left.
        let rows = ["...##...", "..####..", ".######.", "########", "...##...", "...##...", "..###...", "..###..."]
        let arrow = PaintPicture(name: "Arrow", width: 8, height: 8, rgba: rows.flatMap { $0.flatMap { c -> [UInt8] in c == "#" ? [255, 255, 255, 255] : [0, 0, 0, 255] } })!
        let four = PaintPicture(name: "Four", width: 2, height: 2, rgba: [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255])!
        let changes: [(String, (inout PaintBrush) -> Void)] = [
            ("tip", { $0.tip = arrow }), ("turned tip", { $0.tip = arrow; $0.angle = 35 }), ("picture", { $0.picture = four }), ("turned picture", { $0.picture = four; $0.angle = -50 }),
            ("both", { $0.tip = arrow; $0.picture = four }), ("following", { $0.tip = arrow; $0.followsStroke = true; $0.spacing = 4 })
        ]
        for (name, change) in changes {
            var board = try Board(Self.apart, size: 512)
            try board.stroke([PaintFixture.at(0.5, 0), PaintFixture.at(0.505, 0.005)]) { $0.mirrors = true; $0.radius = 0.3; $0.spacing = 4; change(&$0) }
            var painted = 0, wrong = 0, count = 0
            for y in stride(from: -0.29, through: 0.29, by: 0.02) {
                for x in stride(from: 0.21, through: 0.79, by: 0.02) {
                    let one = try board.paint(x, y), other = try board.paint(-x, y)
                    if one[3] > 128 { painted += 1 }
                    count += 1
                    if zip(one, other).contains(where: { abs(Int($0) - Int($1)) > 90 }) { wrong += 1 }
                }
            }
            XCTAssertGreaterThan(painted, 150, name)
            // The two sides do not share their texel centers, so a few places on hard edges differ.
            XCTAssertLessThan(wrong, count / 25, name)
        }
        var board = try Board(Self.apart, size: 512)
        try board.stroke([PaintFixture.at(0.5, 0)]) { $0.mirrors = true; $0.radius = 0.3; $0.tip = arrow }
        for x in [0.5, -0.5] {
            XCTAssertGreaterThan(try board.paint(x, 0.27)[3], 200, "The point is up at \(x).")
            XCTAssertGreaterThan(try board.paint(x + 0.2, 0.03)[3], 200)
            XCTAssertLessThan(try board.paint(x + 0.2, -0.1)[3], 50, "The shaft is down at \(x).")
        }
    }

    /// Clone keeps its content upright under a tip on both sides.
    func testMirroredCloneWithATipCopiesUpright() throws {
        // Red above green along v.
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([0, 255, 0, 255, 255, 0, 0, 255]), width: 1, height: 2).get()
        let bands = PolyCore.ImageResource(name: "Bands", format: .png, width: 1, height: 2, encodedBytes: png)
        var board = try Board(Self.square(0.1...0.45, 0...1) + Self.square(0.55...0.9, 0...1), size: 512, image: bands)
        let tip = PaintPicture(name: "Full", width: 1, height: 1, rgba: [255, 255, 255, 255])!
        // Decode the reference separately. The clone stroke must still prepare its own base.
        let reference = PaintCompositor(images: board.images)
        try reference.prepare(board.stack, map: .color)
        func band(_ row: Int) -> [UInt8] {
            let place = PaintPlace(tile: 1001, x: 2, y: row)
            return Board.rgba(reference.pixels(board.stack, map: .color, place: place), at: 0)
        }
        let above = band(3), below = band(0)
        XCTAssertEqual(above, [255, 0, 0, 255])
        XCTAssertEqual(below, [0, 255, 0, 255])
        try board.stroke([PaintFixture.at(0.5, 0)], from: try board.hit(0.5, 0)) { $0.tool = .clone; $0.mirrors = true; $0.tip = tip }
        for x in [0.5, -0.5] {
            XCTAssertEqual(try board.paint(x, 0.1), above, "\(x)")
            XCTAssertEqual(try board.paint(x, -0.1), below, "\(x)")
        }
    }
}
