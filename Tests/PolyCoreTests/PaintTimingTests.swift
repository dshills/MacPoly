@testable import PolyCore
import PolyGeometry
import XCTest
import simd

/// Set MACPOLY_PAINT_TIMING to print what one dab costs. Only a Release build gives useful numbers.
final class PaintTimingTests: XCTestCase {
    func testDabCost() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_PAINT_TIMING"] != nil else { throw XCTSkip("Set MACPOLY_PAINT_TIMING to measure") }
        // A ball of 100,000 faces with 4096 pixel maps, three layers and every channel.
        let across = 400, down = 250
        var positions = [SIMD3<Double>](), uvs = [SIMD2<Float>](), indices = [UInt32]()
        for j in 0...down {
            for i in 0...across {
                let a = Double(i) / Double(across) * 2 * .pi, b = (0.02 + 0.96 * Double(j) / Double(down)) * .pi
                positions.append([sin(b) * sin(a), cos(b), sin(b) * cos(a)])
            }
        }
        for j in 0..<down {
            for i in 0..<across {
                for (x, y) in [(i, j), (i, j + 1), (i + 1, j + 1), (i + 1, j)] {
                    indices.append(UInt32(y * (across + 1) + x))
                    uvs.append([0.01 + 0.98 * Float(x) / Float(across), 0.01 + 0.98 * Float(y) / Float(down)])
                }
            }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: Array(repeating: 4, count: across * down), faceVertexIndices: indices, cornerUVs: uvs).get().mesh
        let values = PaintValues(color: [0.8, 0.3, 0.1], roughness: 0.4, metalness: 0.2, height: 0.8), clay = MaterialResource(name: "Clay")
        var stack = try PaintStack.start(for: clay, images: [:], renderUVLayer: mesh.renderUVLayerID, tiles: [1001], size: 4096)
        let surface = try PaintSurface(mesh: mesh, transform: matrix_identity_double4x4, width: 4096, height: 4096, isTiled: false), compositor = PaintCompositor(images: [:])
        for (name, blend) in [("A", PaintBlend.normal), ("B", .multiply), ("C", .normal)] {
            let layer = PaintLayer(name: name, blend: blend)
            stack = try stack.applying(.add(layer))
            if name != "C" { stack = try stack.filling(.object, layer: layer.id, values: values, surface: surface, slot: 0, compositor: compositor) }
        }
        _ = try surface.prepare(slot: 0)
        // The app makes missing maps before the first stroke. Without them nothing is flattened for the live view.
        let maps = try XCTUnwrap(compositor.rehearse(stack, values: values)).maps
        for (radius, tip, tool) in [(20.0, PaintTip?.none, PaintBrush.Tool.paint), (40, nil, .paint), (40, .chalk, .paint), (40, nil, .smear), (40, nil, .blur), (100, nil, .paint)] {
            var brush = PaintBrush()
            brush.radius = radius
            brush.tip = tip?.picture
            brush.tool = tool
            brush.values = values
            // Four points per move is a fast stroke on a 120 Hz display.
            let view = try XCTUnwrap(PaintView(viewProjection: simd_double4x4(rows: [[0.9, 0, 0, 0], [0, 0.9, 0, 0], [0, 0, -0.1, 0.5], [0, 0, 0, 1]]), size: [1000, 1000]))
            let stroke = try PaintStroke(stack: stack, layer: stack.layers[2].id, surface: surface, slot: 0, compositor: compositor, brush: brush, view: view, maps: maps)
            var wall = [Double](), cpu = [Double]()
            for i in 0..<400 {
                let t = Double(i) / 400, start = ContinuousClock.now, used = clock()
                try stroke.move(to: [200 + 600 * t, 500 + 150 * sin(t * 9)])
                guard !stroke.takePreviewRegions().isEmpty else { continue }
                wall.append((ContinuousClock.now - start) / .milliseconds(1))
                cpu.append(Double(clock() - used) / Double(CLOCKS_PER_SEC) * 1000)
            }
            XCTAssertGreaterThan(wall.count, 30, "The stroke paints. Wide brushes put down fewer dabs.")
            guard !wall.isEmpty else { continue }
            wall.sort(); cpu.sort()
            print(String(format: "DAB radius %.0f %@ %@: wall p50 %.2f p95 %.2f max %.2f ms, all cores p50 %.2f p95 %.2f ms", radius, tip?.rawValue ?? "round", "\(tool)",
                         wall[wall.count / 2], wall[wall.count * 95 / 100], wall[wall.count - 1], cpu[cpu.count / 2], cpu[cpu.count * 95 / 100]) + ", \(wall.count) moves with dabs")
            XCTAssertLessThanOrEqual(cpu[cpu.count * 95 / 100], 16, "A dab takes at most 16 ms.")
        }
    }

    /// What the interface waits for when a stroke on 4K maps goes into the document.
    func testCommitCost() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_PAINT_TIMING"] != nil else { throw XCTSkip("Set MACPOLY_PAINT_TIMING to measure") }
        var f = try PaintFixture()
        let stack = try f.start(size: 4096), surface = try f.surface(stack), compositor = PaintCompositor(images: [:]), layer = stack.layers[0].id
        // Speckles, so that the images do not shrink to nothing.
        func brushed(_ stack: PaintStack, _ seed: UInt32) throws -> PaintStack {
            var brush = PaintBrush()
            (brush.radius, brush.tip, brush.scatter, brush.seed) = (30, PaintTip.speckle.picture, 1, seed)
            brush.values = PaintValues(color: [0.8, 0.3, 0.1], roughness: 0.4, metalness: 0.2, height: 0.8)
            let stroke = try PaintStroke(stack: stack, layer: layer, surface: surface, slot: 0, compositor: compositor, brush: brush, view: f.view)
            for i in 0..<60 { try stroke.move(to: PaintFixture.at(-0.9 + 0.03 * Double(i), 0.3 * sin(Double(i)))) }
            return try stroke.result()
        }
        try f.commit(try brushed(stack, 1))
        let before = f.doc, tools = PaintCompositor(images: before.images)
        let made = try tools.change("Paint", materialID: f.material, name: "Clay", from: f.stack, to: brushed(f.stack!, 2), images: before.images)
        var plain = made
        plain.patches = [:]
        let after = try DocumentReducer.apply(command: .setPaintLayers(made), to: before, selection: .init()).get().snapshot
        for (name, change) in [("made on the main thread", plain), ("prepared", made)] {
            let start = ContinuousClock.now
            for _ in 0..<5 { _ = PaintLayersDelta(change: change, before: before, after: after) }
            print(String(format: "COMMIT delta %@: %.2f ms, images of %d KB", name, (ContinuousClock.now - start) / .milliseconds(5), made.images.reduce(0) { $0 + $1.encodedBytes.count } / 1024))
        }
        let history = TransactionHistory(initialSnapshot: before), start = ContinuousClock.now
        XCTAssertTrue(try history.commit(command: .setPaintLayers(made)).isCommitted)
        print(String(format: "COMMIT all of it: %.2f ms", (ContinuousClock.now - start) / .milliseconds(1)))
    }
}
