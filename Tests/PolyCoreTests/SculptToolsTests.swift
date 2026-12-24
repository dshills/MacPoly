import CoreGraphics
import ImageIO
import PolyCore
import UniformTypeIdentifiers
import XCTest
import simd

final class SculptToolsTests: XCTestCase {
    private typealias V = SIMD3<Double>

    private func ball(_ segments: Int = 64, _ rings: Int = 40) throws -> MeshHandle {
        try MeshHandle.uvSphere(radius: 1, segments: UInt32(segments), rings: UInt32(rings)).commitTriangulate().get().mesh
    }

    /// A flat square of triangles, facing up.
    private func plate(_ n: Int = 60, size: Double = 2) throws -> MeshHandle {
        try MeshHandle.plane(width: size, depth: size, segX: UInt32(n), segZ: UInt32(n)).commitTriangulate().get().mesh
    }

    /// A long thin body along X, from -2 to 2.
    private func bar() throws -> MeshHandle {
        let ball = try mirroredBall()
        return try ball.rebuildingWithPositions(positions(ball).map { V(2 * $0.x, 0.3 * $0.y, 0.3 * $0.z) }).get()
    }

    /// A ball whose faces are mirrored across X as well as its points.
    private func mirroredBall() throws -> MeshHandle {
        let mesh = try ball(), all = positions(mesh), index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        var points: [V] = [], place: [V: UInt32] = [:], corners: [UInt32] = []
        func point(_ p: V) -> UInt32 {
            let key = V(abs(p.x) < 1e-9 ? 0 : p.x, p.y, p.z)
            if let i = place[key] { return i }
            points.append(key)
            place[key] = UInt32(points.count - 1)
            return UInt32(points.count - 1)
        }
        for face in mesh.faces {
            let p = (0..<3).map { all[index[mesh.corners[Int(face.cornerStart) + $0].vertexID]!] }
            guard p.allSatisfy({ $0.x > -1e-9 }) else { continue }
            corners += p.map(point)
            corners += p.reversed().map { point(V(-$0.x, $0.y, $0.z)) }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 3, count: corners.count / 3), faceVertexIndices: corners).get().mesh
    }

    private func positions(_ mesh: MeshHandle) -> [V] { mesh.vertices.map { V(pgVec3d: $0.position) } }

    private func sample(_ p: V, _ n: V = V(0, 1, 0)) -> SculptSample { SculptSample(position: p, normal: n) }

    private func run(_ mesh: MeshHandle, _ brush: MultiresBrush, _ points: [V], normal: V = V(0, 1, 0), picture: StampPicture? = nil,
                     up: V = V(0, 0, -1), radial: Int = 1, faceSet: UInt32? = nil) throws -> MeshHandle {
        let stroke = try SculptStroke(.mesh(mesh), brush: brush, radialCount: radial, picture: picture, faceSet: faceSet, up: up)
        try stroke.run(points.map { sample($0, normal) }, view: -normal)
        return try stroke.finish().mesh
    }

    private func moved(_ a: MeshHandle, _ b: MeshHandle) -> [Int] {
        zip(positions(a), positions(b)).enumerated().filter { simd_distance($1.0, $1.1) > 1e-12 }.map(\.offset)
    }

    /// Every point has a partner on the other side of X.
    private func mirrorError(_ mesh: MeshHandle) -> Double {
        let all = positions(mesh)
        var cells: [SIMD3<Int>: [V]] = [:]
        func cell(_ p: V) -> SIMD3<Int> { SIMD3(Int(floor(p.x * 20)), Int(floor(p.y * 20)), Int(floor(p.z * 20))) }
        for p in all { cells[cell(p), default: []].append(p) }
        var worst = 0.0
        for p in all {
            let q = V(-p.x, p.y, p.z), c = cell(q)
            var best = Double.infinity
            for x in -1...1 { for y in -1...1 { for z in -1...1 { for r in cells[c &+ SIMD3(x, y, z)] ?? [] { best = min(best, simd_distance(q, r)) } } } }
            worst = max(worst, best)
        }
        return worst
    }

    // MARK: SCULPT-03 stamps

    func testEveryBuiltInStampShapesTheSurface() throws {
        let mesh = try plate()
        let plain = try run(mesh, MultiresBrush(kind: .draw, radius: 0.5, strength: 1), [V(0, 0, 0)])
        for pattern in SculptStampPattern.allCases {
            let picture = pattern.picture
            XCTAssertGreaterThan(picture.pixels.max()! - picture.pixels.min()!, 0.5, pattern.rawValue)
            let result = try run(mesh, MultiresBrush(kind: .draw, radius: 0.5, strength: 1, options: .init(stamp: .init(pattern: pattern))), [V(0, 0, 0)])
            XCTAssertNotEqual(result.contentHashHex, plain.contentHashHex)
            XCTAssertFalse(moved(mesh, result).isEmpty)
            for (a, b) in zip(positions(result), positions(plain)) { XCTAssertLessThanOrEqual(a.y, b.y + 1e-12) }
        }
    }

    func testAPictureLandsTheRightWayUp() throws {
        // White in the upper right quarter only.
        let picture = try StampPicture(name: "Quarter", width: 64, height: 64, pixels: (0..<4096).map { $0 / 64 < 32 && $0 % 64 >= 32 ? 1 : 0 })
        let mesh = try plate()
        let result = try run(mesh, MultiresBrush(kind: .draw, radius: 0.5, strength: 1, options: .init(stamp: .init())), [V(0, 0, 0)], picture: picture)
        // Seen from above with -Z up on the screen, right is +X.
        for i in moved(mesh, result) where positions(result)[i].y > 1e-3 {
            XCTAssertGreaterThan(positions(result)[i].x, -0.03)
            XCTAssertLessThan(positions(result)[i].z, 0.03)
        }
        // A quarter turn to the left moves it to the upper left.
        let turned = try run(mesh, MultiresBrush(kind: .draw, radius: 0.5, strength: 1, options: .init(stamp: .init(angle: 90))), [V(0, 0, 0)], picture: picture)
        let high = positions(turned).max { $0.y < $1.y }!
        XCTAssertLessThan(high.x, 0)
        XCTAssertLessThan(high.z, 0)
    }

    func testAMirroredStampIsReflected() throws {
        let picture = try StampPicture(name: "Quarter", width: 64, height: 64, pixels: (0..<4096).map { $0 / 64 < 32 && $0 % 64 >= 32 ? 1 : 0 })
        let mesh = try plate()
        var brush = MultiresBrush(kind: .draw, radius: 0.35, strength: 1, symmetryX: true, options: .init(stamp: .init()))
        for center in [V(0.5, 0, 0), V(0, 0, 0), V(0.1, 0, 0)] {
            let result = try run(mesh, brush, [center], picture: picture)
            XCTAssertLessThan(mirrorError(result), 1e-9, "\(center)")
        }
        brush.options?.stamp?.placement = .along
        XCTAssertLessThan(mirrorError(try run(mesh, brush, [V(0.4, 0, -0.4), V(0.6, 0, 0.3)], picture: picture)), 1e-9)
    }

    func testARolledStampStaysFixedOnTheSurface() throws {
        // Stripes across the stroke keep their distance, however the stroke is cut into dabs.
        let picture = try StampPicture(name: "Stripes", width: 32, height: 32, pixels: (0..<1024).map { ($0 / 32) % 16 < 8 ? 1 : 0 })
        let mesh = try plate(120)
        func heights(_ spacing: Double) throws -> [Double] {
            let brush = MultiresBrush(kind: .layer, radius: 0.2, strength: 1, options: .init(stamp: .init(placement: .rolled), spacing: spacing, layerHeight: 0.1))
            let result = try run(mesh, brush, [V(-0.7, 0, 0), V(0.7, 0, 0)], picture: picture)
            return positions(result).filter { abs($0.z) < 0.02 && abs($0.x) < 0.45 }.map(\.y)
        }
        let a = try heights(0.1), b = try heights(0.23)
        XCTAssertGreaterThan(a.filter { $0 > 0.08 }.count, a.count / 4)
        XCTAssertGreaterThan(a.filter { $0 < 0.02 }.count, a.count / 4)
        let differ = zip(a, b).filter { abs($0 - $1) > 0.05 }.count
        XCTAssertLessThan(differ, a.count / 6)
    }

    func testDragPlacesOneStampAndCanMoveIt() throws {
        let mesh = try plate(), brush = MultiresBrush(kind: .draw, radius: 0.1, strength: 1, options: .init(stamp: .init(pattern: .scales, placement: .drag)))
        let stroke = try SculptStroke(.mesh(mesh), brush: brush)
        for size in [0.1, 0.7, 0.4] { try stroke.place(sample(V(0.1, 0, 0)), radius: size, up: V(1, 0, 0), view: V(0, -1, 0)) }
        let dragged = try stroke.finish().mesh
        let once = try SculptStroke(.mesh(mesh), brush: brush)
        try once.place(sample(V(0.1, 0, 0)), radius: 0.4, up: V(1, 0, 0), view: V(0, -1, 0))
        XCTAssertEqual(dragged.contentHashHex, try once.finish().mesh.contentHashHex)
        for i in moved(mesh, dragged) { XCTAssertLessThan(simd_distance(positions(mesh)[i], V(0.1, 0, 0)), 0.4) }
        XCTAssertThrowsError(try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .grab, radius: 0.2, strength: 1, options: brush.options)))
    }

    func testRandomTurnsRepeatForTheSameStroke() throws {
        let mesh = try plate()
        let brush = MultiresBrush(kind: .draw, radius: 0.2, strength: 1, options: .init(stamp: .init(pattern: .cracks, randomTurn: 1), spacing: 1))
        let line = [V(-0.6, 0, 0), V(0.6, 0, 0)]
        XCTAssertEqual(try run(mesh, brush, line).contentHashHex, try run(mesh, brush, line).contentHashHex)
        var straight = brush
        straight.options?.stamp?.randomTurn = 0
        XCTAssertNotEqual(try run(mesh, brush, line).contentHashHex, try run(mesh, straight, line).contentHashHex)
    }

    func testPicturesAreBounded() throws {
        XCTAssertThrowsError(try StampPicture(name: "Large", width: 1025, height: 4, pixels: .init(repeating: 0, count: 4100)))
        XCTAssertThrowsError(try StampPicture(name: "Short", width: 4, height: 4, pixels: [0]))
        XCTAssertThrowsError(try StampPicture(name: "Broken", width: 1, height: 1, pixels: [.nan]))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appending(path: "note.png")
        try Data("not a picture".utf8).write(to: text)
        XCTAssertThrowsError(try StampPicture(contentsOf: text))
        let url = folder.appending(path: "Wide.png")
        let context = try XCTUnwrap(CGContext(data: nil, width: 3000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 500, width: 1500, height: 500)) // upper left; the rest stays clear
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let picture = try StampPicture(contentsOf: url)
        XCTAssertEqual(picture.name, "Wide")
        XCTAssertLessThanOrEqual(max(picture.width, picture.height), StampPicture.maximumSide)
        XCTAssertGreaterThan(picture.pixels[10 * picture.width + 10], 0.95)
        XCTAssertLessThan(picture.pixels[(picture.height - 10) * picture.width + 10], 0.05)
        XCTAssertLessThan(picture.pixels[10 * picture.width + picture.width - 10], 0.05)
    }

    // MARK: SCULPT-02 automatic masks

    func testStrokesStayInTheFaceSetWhereTheyStart() throws {
        let mesh = try plate()
        let centers = mesh.faces.map { f in (0..<3).reduce(V.zero) { $0 + V(pgVec3d: mesh.findVertex(id: mesh.corners[Int(f.cornerStart) + $1].vertexID)!.position) } / 3 }
        let split = try mesh.settingFaceSetValues(centers.map { $0.x < 0 ? 1 << 8 : 2 << 8 })
        for kind in [SculptBrushKind.draw, .smooth, .grab, .mask, .elasticGrab, .layer, .nudge] {
            var brush = MultiresBrush(kind: kind, radius: 0.5, strength: 1)
            brush.options = .init(autoMask: .faceSet)
            let start = kind == .smooth ? try run(split, MultiresBrush(kind: .draw, radius: 0.3, strength: 1), [V(-0.2, 0, 0)]) : split
            let result = try run(start, brush, [V(-0.2, 0, 0), V(-0.1, 0.05, 0), V(0.2, 0.1, 0)])
            var any = false
            for (a, b) in zip(start.vertices, result.vertices) where a.position.x != b.position.x || a.position.y != b.position.y || a.mask != b.mask {
                XCTAssertLessThan(a.position.x, 1e-9, kind.rawValue)
                any = true
            }
            XCTAssertTrue(any, kind.rawValue)
        }
    }

    func testConnectedPartsAndBordersAreRespected() throws {
        let one = try plate(), other = try one.rebuildingWithPositions(positions(one).map { $0 + V(0, 0.1, 0) }).get()
        let both = try one.join(secondary: other).get().mesh
        var brush = MultiresBrush(kind: .draw, radius: 0.5, strength: 1)
        XCTAssertTrue(moved(both, try run(both, brush, [V(0, 0, 0)])).contains { positions(both)[$0].y > 0.05 })
        brush.options = .init(autoMask: .connected)
        let result = try run(both, brush, [V(0, 0, 0)])
        XCTAssertFalse(moved(both, result).isEmpty)
        for i in moved(both, result) { XCTAssertLessThan(positions(both)[i].y, 0.05) }

        brush.options = .init(autoMask: .openBorders)
        let edge = try run(one, brush, [V(1, 0, 0)])
        XCTAssertFalse(moved(one, edge).isEmpty)
        for i in moved(one, edge) { XCTAssertLessThan(positions(one)[i].x, 1 - 1e-6) }
        brush.options = nil
        XCTAssertTrue(moved(one, try run(one, brush, [V(1, 0, 0)])).contains { positions(one)[$0].x > 1 - 1e-6 })
    }

    func testCavitiesAndEdgesAreProtected() throws {
        // A groove along Z in the middle of a plate.
        let flat = try plate(120)
        let mesh = try flat.rebuildingWithPositions(positions(flat).map { V($0.x, -0.1 * exp(-pow($0.x / 0.05, 2)), $0.z) }).get()
        func rise(_ autoMask: SculptAutoMask) throws -> (groove: Double, far: Double) {
            let result = try run(mesh, MultiresBrush(kind: .draw, radius: 0.6, strength: 1, options: .init(autoMask: autoMask)), [V(0.0, 0, 0)])
            let d = zip(positions(mesh), positions(result)).map { ($0, $1.y - $0.y) }
            return (d.filter { abs($0.0.x) < 0.01 && abs($0.0.z) < 0.1 }.map(\.1).max()!, d.filter { abs(abs($0.0.x) - 0.3) < 0.02 && abs($0.0.z) < 0.1 }.map(\.1).max()!)
        }
        let open = try rise([]), guarded = try rise(.cavities), edges = try rise(.edges)
        XCTAssertLessThan(guarded.groove, 0.2 * open.groove)
        XCTAssertGreaterThan(guarded.far, 0.9 * open.far)
        XCTAssertGreaterThan(edges.groove, 0.9 * open.groove)
    }

    func testOptionsAreChecked() throws {
        let mesh = try plate(8)
        for options in [SculptBrushOptions(creaseAmount: 2), .init(spacing: 0), .init(layerHeight: .infinity), .init(planeAngle: 0),
                        .init(stamp: .init(scale: 0)), .init(stamp: .init(randomTurn: 2)), .init(autoMask: SculptAutoMask(rawValue: 1 << 9))] {
            XCTAssertThrowsError(try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .draw, radius: 0.2, strength: 1, options: options)))
        }
        XCTAssertThrowsError(try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .pose, radius: 0.2, strength: 1, options: .init(stamp: .init()))))
        XCTAssertThrowsError(try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .draw, radius: 0.2, strength: 1), radialCount: 0))
    }

    func testABrushSavedEarlierKeepsItsBytes() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let old = #"{"frontFaceOnly":false,"invert":false,"kind":"draw","radius":0.5,"strength":1,"symmetryX":true}"#
        let brush = try JSONDecoder().decode(MultiresBrush.self, from: Data(old.utf8))
        XCTAssertNil(brush.options)
        XCTAssertEqual(String(decoding: try encoder.encode(brush), as: UTF8.self), old)
        var modern = brush
        modern.options = .init(autoMask: [.faceSet, .edges], stamp: .init(pattern: .skin, placement: .rolled), spacing: 0.5)
        XCTAssertEqual(try JSONDecoder().decode(MultiresBrush.self, from: encoder.encode(modern)), modern)
    }

    // MARK: SCULPT-04 brushes

    func testLayerStopsAtOneHeight() throws {
        let mesh = try plate(), brush = MultiresBrush(kind: .layer, radius: 0.3, strength: 1, options: .init(layerHeight: 0.05))
        let line = [V(-0.5, 0, 0), V(0.5, 0, 0), V(-0.5, 0, 0), V(0.5, 0, 0)]
        let top = positions(try run(mesh, brush, line)).map(\.y).max()!
        XCTAssertEqual(top, 0.05, accuracy: 1e-9)
        var down = brush
        down.invert = true
        XCTAssertEqual(positions(try run(mesh, down, line)).map(\.y).min()!, -0.05, accuracy: 1e-9)
    }

    func testBlobFillNudgeAndScrapeDoWhatTheyName() throws {
        let mesh = try plate()
        let blob = try run(mesh, MultiresBrush(kind: .blob, radius: 0.4, strength: 1), [V(0, 0, 0)])
        for i in moved(mesh, blob) {
            let a = positions(mesh)[i], b = positions(blob)[i]
            XCTAssertGreaterThan(b.y, 0)
            XCTAssertGreaterThanOrEqual(simd_length(V(b.x, 0, b.z)), simd_length(V(a.x, 0, a.z)) - 1e-12)
        }
        let wavy = try mesh.rebuildingWithPositions(positions(mesh).map { V($0.x, 0.05 * sin(12 * $0.x), $0.z) }).get()
        let filled = try run(wavy, MultiresBrush(kind: .fill, radius: 0.5, strength: 1), [V(-0.2, 0, 0), V(0.2, 0, 0)])
        for i in moved(wavy, filled) { XCTAssertGreaterThan(positions(filled)[i].y, positions(wavy)[i].y - 0.02) }
        let hollow = positions(wavy).indices.filter { abs(positions(wavy)[$0].x + 0.1309) < 0.03 && abs(positions(wavy)[$0].z) < 0.1 }
        for i in hollow { XCTAssertGreaterThan(positions(filled)[i].y, positions(wavy)[i].y) }

        let nudged = try run(mesh, MultiresBrush(kind: .nudge, radius: 0.4, strength: 1), [V(0, 0, 0), V(0.2, 0.1, 0)])
        XCTAssertFalse(moved(mesh, nudged).isEmpty)
        for i in moved(mesh, nudged) { XCTAssertEqual(positions(nudged)[i].y, 0, accuracy: 1e-9) }
    }

    func testMultiplaneScrapeLeavesARidge() throws {
        let mesh = try plate(100)
        let dome = try mesh.rebuildingWithPositions(positions(mesh).map { V($0.x, 0.3 * (1 - $0.z * $0.z), $0.z) }).get()
        let brush = MultiresBrush(kind: .multiplaneScrape, radius: 0.45, strength: 1, options: .init(planeAngle: 70))
        let line = (0..<4).flatMap { _ in [V(-0.6, 0.3, 0), V(0.6, 0.3, 0)] }
        let result = try run(dome, brush, line)
        func height(_ z: Double) -> Double { positions(result).filter { abs($0.x) < 0.02 && abs($0.z - z) < 0.011 }.map(\.y).max()! }
        // The slope beside the ridge is far steeper than the dome was, and both sides match.
        XCTAssertGreaterThan(height(0) - height(0.16), 0.05)
        XCTAssertGreaterThan(height(0) - height(-0.16), 0.05)
        XCTAssertEqual(height(0.16), height(-0.16), accuracy: 0.03)
    }

    func testSlideRelaxKeepsTheShape() throws {
        // Crowd the points of a ball toward one side, on the ball.
        let ball = try ball()
        let crowded = try ball.rebuildingWithPositions(positions(ball).map { simd_normalize($0 + V(0.12 * sin(5 * $0.y), 0, 0)) }).get()
        let result = try run(crowded, MultiresBrush(kind: .slideRelax, radius: 0.6, strength: 1, invert: true), Array(repeating: V(0, 0, 1), count: 1), normal: V(0, 0, 1))
        XCTAssertGreaterThan(moved(crowded, result).count, 50)
        for i in moved(crowded, result) { XCTAssertEqual(simd_length(positions(result)[i]), 1, accuracy: 0.01) }
    }

    func testPoseBendsALimbAroundItsJoint() throws {
        let mesh = try bar(), brush = MultiresBrush(kind: .pose, radius: 1, strength: 1)
        let result = try run(mesh, brush, [V(1.9, 0.09, 0), V(1.7, 0.9, 0), V(1.4, 1.3, 0)])
        let before = positions(mesh), after = positions(result)
        // The far side does not move, the end turns and keeps its size.
        for i in before.indices where before[i].x < 0.2 { XCTAssertLessThan(simd_distance(before[i], after[i]), 1e-9) }
        let end = before.indices.filter { before[$0].x > 1.9 }
        XCTAssertGreaterThan(end.map { after[$0].y }.min()!, 0.4)
        let a = end.first!, b = end.last!
        XCTAssertEqual(simd_distance(before[a], before[b]), simd_distance(after[a], after[b]), accuracy: 1e-6)

        var mirrored = brush
        mirrored.symmetryX = true
        XCTAssertLessThan(mirrorError(try run(mesh, mirrored, [V(1.9, 0.09, 0), V(1.7, 0.9, 0)])), 1e-9)

        // A face set names the limb exactly.
        let centers = mesh.faces.map { f in V(pgVec3d: mesh.findVertex(id: mesh.corners[Int(f.cornerStart)].vertexID)!.position).x }
        let split = try mesh.settingFaceSetValues(centers.map { $0 > 1 ? 1 << 8 : 0 })
        var bySet = MultiresBrush(kind: .pose, radius: 0.3, strength: 1, options: .init(autoMask: .faceSet))
        let posed = try run(split, bySet, [V(1.9, 0.09, 0), V(1.7, 0.9, 0)])
        for i in moved(split, posed) { XCTAssertGreaterThan(before[i].x, 0.7) }
        XCTAssertTrue(moved(split, posed).contains { before[$0].x < 1.2 })
        bySet.options = nil
        bySet.radius = 40
        XCTAssertThrowsError(try run(mesh, bySet, [V(1.9, 0.09, 0), V(1.7, 0.9, 0)])) { XCTAssertTrue($0.localizedDescription.contains("no joint"), $0.localizedDescription) }
    }

    func testEveryBrushIsSymmetric() throws {
        let mesh = try mirroredBall()
        XCTAssertTrue(try mesh.inspect().get().isWatertight)
        // Cloth Fold always took its folds from the side of the pointer. Its results stay as they were.
        for kind in SculptBrushKind.allCases where kind != .faceSet && kind != .clothFold {
            // These fit their plane on the side of the pointer, also as before, so across the middle they are only close.
            let oneSided = [.clayStrips, .flatten, .scrape].contains(kind)
            for start in [V(0.35, 0.3, 0.9), V(0.05, 0.3, 0.95)] {
                let brush = MultiresBrush(kind: kind, radius: kind == .pose ? 0.7 : 0.3, strength: 0.6, symmetryX: true)
                let a = simd_normalize(start), b = simd_normalize(start + V(0.08, 0.15, 0))
                let result = try run(mesh, brush, [a, b], normal: a)
                XCTAssertFalse(kind != .mask && moved(mesh, result).isEmpty, kind.rawValue)
                XCTAssertLessThan(mirrorError(result), oneSided && start.x < 0.3 ? 0.01 : 1e-9, kind.rawValue)
            }
        }
    }

    func testRadialCopiesOfAGrabMoveTogether() throws {
        let mesh = try plate()
        let result = try run(mesh, MultiresBrush(kind: .grab, radius: 0.25, strength: 1), [V(0.6, 0, 0), V(0.6, 0.2, 0)], radial: 4)
        for p in [V(0.6, 0, 0), V(-0.6, 0, 0), V(0, 0, 0.6), V(0, 0, -0.6)] {
            XCTAssertEqual(positions(result).filter { simd_distance(V($0.x, 0, $0.z), p) < 0.05 }.map(\.y).max()!, 0.2, accuracy: 0.02)
        }
    }

    // MARK: SCULPT-07 every kind of surface

    func testNewToolsWorkOnLevelsAndDynamicDetail() throws {
        let cage = MeshHandle.cube(size: V(2, 2, 2)), sculpt = try MultiresSculpt(cage: cage, levels: 4)
        let mesh = try ball(32, 20)
        for kind in [SculptBrushKind.layer, .blob, .fill, .nudge, .slideRelax, .multiplaneScrape, .pose, .draw] {
            var brush = MultiresBrush(kind: kind, radius: kind == .pose ? 0.6 : 0.3, strength: 0.7, symmetryX: true)
            brush.options = .init(autoMask: kind == .pose ? [] : .connected, stamp: kind.takesStamp ? .init(pattern: .skin, placement: .along) : nil)
            let surface = try XCTUnwrap(sculpt.activeMesh.vertices.map { V(pgVec3d: $0.position) }.max { simd_dot($0, V(0.3, 0.3, 0.9)) < simd_dot($1, V(0.3, 0.3, 0.9)) })
            let line = [surface, surface + V(0.05, 0.12, 0)].map { sample($0, simd_normalize(surface)) }
            let levels = try SculptStroke(.levels(sculpt, cage: cage), brush: brush)
            try levels.run(line, view: nil)
            guard case .levels(let edited) = try levels.finish() else { return XCTFail() }
            XCTAssertNotEqual(edited, sculpt, kind.rawValue)
            XCTAssertLessThan(mirrorError(edited.activeMesh), 1e-6, kind.rawValue)

            let p = simd_normalize(V(0.3, 0.3, 0.9))
            let dynamic = try SculptStroke(.dynamic(mesh, edgeLength: 0.08), brush: brush)
            try dynamic.run([p, p + V(0.05, 0.12, 0)].map { sample($0, p) }, view: nil)
            let result = try dynamic.finish().mesh
            XCTAssertNotEqual(result.contentHashHex, mesh.contentHashHex, kind.rawValue)
            XCTAssertTrue(result.validate().isValid)
            XCTAssertTrue(try result.inspect().get().isWatertight)
            if kind.keepsTopology { XCTAssertEqual(result.vertexCount, mesh.vertexCount) }
        }
    }

    func testAutomaticMasksLastForAWholeDynamicStroke() throws {
        let mesh = try ball(32, 20)
        let split = try mesh.settingFaceSetValues(mesh.faces.map { f in
            (0..<3).reduce(0.0) { $0 + mesh.findVertex(id: mesh.corners[Int(f.cornerStart) + $1].vertexID)!.position.y } < 0 ? 1 << 8 : 2 << 8
        })
        // The stroke crosses into the lower half. Only the upper set may rise.
        let stroke = try SculptStroke(.dynamic(split, edgeLength: 0.06), brush: MultiresBrush(kind: .draw, radius: 0.3, strength: 1, options: .init(autoMask: .faceSet)))
        let points = (0..<8).map { V(0, 0.35 - 0.1 * Double($0), 1) }.map(simd_normalize)
        try stroke.run(points.map { sample($0, $0) }, view: nil)
        let result = try stroke.finish().mesh
        XCTAssertGreaterThan(result.faceCount, split.faceCount)
        XCTAssertEqual(Set(result.faceSetValues), [1 << 8, 2 << 8])
        let radii = result.vertices.map { V(pgVec3d: $0.position) }
        XCTAssertGreaterThan(radii.filter { $0.y > 0.1 }.map(simd_length).max()!, 1.02)
        XCTAssertLessThan(radii.filter { $0.y < -0.1 }.map(simd_length).max()!, 1.0001)
    }
}
