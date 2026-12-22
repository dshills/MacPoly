import XCTest
import simd
@testable import PolyCore

final class TileSurfaceTests: XCTestCase {
    func testWarmHistoryValidatesSourceAndSurvivesEviction() throws {
        let canvas = TexturePaintCanvas(width: 32, height: 32)
        var image = try canvas.makeImageResource().get()
        let binding = TextureBinding(imageID: image.id)
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        var edits: [(TilePaintPatch, PolyCore.ImageResource, PolyCore.ImageResource)] = []
        // More distinct results than the bounded PNG cache can retain.
        for i in 0..<70 {
            let stroke = try TilePaintStroke(binding: binding, images: [image.id: image])
            let brush = PaintBrushSettings(color: SIMD4(Float(i)/80, 0, 1, 0), radiusPixels: 3, strength: 1)
            for x: Float in [16, 18, 10, 28, 14] {
                try stroke.paint(to: SIMD2(x + 0.5, 16.5) / 32, brush: brush, channels: .rgba)
            }
            try stroke.bleed(mesh: mesh)
            let edit = try XCTUnwrap(stroke.patches().first)
            let next = try edit.applying(to: image, forward: true)
            XCTAssertEqual(next, try stroke.preview()[image.id])
            if i == 1 {
                var stale = image
                stale.encodedBytes[0] ^= 1
                XCTAssertThrowsError(try edit.applying(to: stale, forward: true))
                stale = image
                stale.width += 1
                XCTAssertThrowsError(try edit.applying(to: stale, forward: true))
                stale = image
                stale.isMissingOrCorrupt = true
                XCTAssertThrowsError(try edit.applying(to: stale, forward: true))
                stale = image
                stale.format = .jpeg
                XCTAssertThrowsError(try edit.applying(to: stale, forward: true))
            }
            XCTAssertNil(edit.original)
            edits.append((edit, image, next))
            image = next
        }
        for (edit, before, after) in edits {
            XCTAssertEqual(try edit.applying(to: after, forward: false), before)
            XCTAssertEqual(try edit.applying(to: before, forward: true), after)
        }
    }

    func testLargeBleedBoundsFallBackToSourceWithoutGrowingHistory() throws {
        let image = try TexturePaintCanvas(width: 1536, height: 1536).makeImageResource().get()
        let stroke = try TilePaintStroke(binding: .init(imageID: image.id), images: [image.id: image])
        let brush = PaintBrushSettings(color: SIMD4(1, 0, 0, 1), radiusPixels: 5, strength: 1)
        try stroke.paint(to: SIMD2(0.01, 0.01), brush: brush)
        try stroke.paint(to: SIMD2(0.99, 0.99), brush: brush)
        // Two disjoint dabs span a bounding rectangle larger than 8 MiB.
        try stroke.bleed(mesh: .plane(width: 2, depth: 2, segX: 1, segZ: 1))
        let patch = try XCTUnwrap(stroke.patches().first)
        XCTAssertLessThan(patch.estimatedBytes, 8192)
        let result = try patch.applying(to: image, forward: true)
        XCTAssertEqual(result, try stroke.preview()[image.id])
        XCTAssertEqual(try patch.applying(to: result, forward: false), image)
    }

    func testCustomPNGEncodingRestoredExactly() throws {
        var image = try TexturePaintCanvas(width: 64, height: 64).makeImageResource().get()
        // Additional data after the PNG end marker is discarded by ImageIO.
        image.encodedBytes.append(contentsOf: [1, 2, 3])
        image.sha256 = ImageResource.computeSHA256Hex(image.encodedBytes)
        let stroke = try TilePaintStroke(binding: .init(imageID: image.id), images: [image.id: image])
        try stroke.paint(to: SIMD2(0.5, 0.5), brush: .init(color: .one, radiusPixels: 5))
        let patch = try XCTUnwrap(stroke.patches().first)
        XCTAssertEqual(patch.original, image.encodedBytes)
        let result = try patch.applying(to: image, forward: true)
        XCTAssertEqual(try patch.applying(to: result, forward: false), image)
    }

    func testCoalescedPreviewRegionsReplayWithoutConsumingUndoSpans() throws {
        let image = try TexturePaintCanvas(width: 64, height: 64).makeImageResource().get()
        let stroke = try TilePaintStroke(binding: .init(imageID: image.id), images: [image.id: image])
        let brush = PaintBrushSettings(color: SIMD4(1,0,0,0), radiusPixels: 0.5, strength: 1)
        func dab(_ x: Float, _ y: Float) throws {
            try stroke.paint(to: SIMD2(x + 0.5, y + 0.5) / 64, brush: brush, channels: .rgba)
        }
        try dab(4, 2)
        try dab(9, 5)
        let first = try XCTUnwrap(stroke.takePreviewRegions().first)
        XCTAssertEqual(first.imageID, image.id)
        XCTAssertEqual([first.x, first.y, first.width, first.height], [4,2,6,4])
        XCTAssertEqual(first.bytes.count, 96)
        XCTAssertEqual(Array(first.bytes.prefix(4)), [255,0,0,0])
        XCTAssertEqual(Array(first.bytes.suffix(4)), [255,0,0,0])
        XCTAssertTrue(try stroke.takePreviewRegions().isEmpty)
        try dab(14, 7)
        let latest = try XCTUnwrap(stroke.takePreviewRegions().first)
        XCTAssertEqual(latest.bytes, [255,0,0,0])
        let replay = try XCTUnwrap(stroke.takePreviewRegions(replay: true).first)
        XCTAssertEqual([replay.x, replay.y, replay.width, replay.height], [4,2,11,6])
        let patch = try XCTUnwrap(stroke.patches().first)
        XCTAssertEqual(patch.spans.count, 3)
        XCTAssertEqual(try patch.applying(to: image, forward: true), try stroke.preview()[image.id])
    }

    func testPaintingAcrossFourTilesIsOneSparseTransaction() throws {
        var doc = DocumentSnapshot.makeDefault(name: "Tiles")
        let id = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let size = 256
        let canvas = TexturePaintCanvas(width: size, height: size, fillColor: SIMD4(0.1,0.2,0.3,1))
        var ids: [Int: ImageID] = [:]
        for tile in [1001,1002,1011,1012,1013] {
            let image = try canvas.makeImageResource(name: "Paint.\(tile).png").get()
            ids[tile] = image.id
            doc.images[image.id] = image
        }
        let binding = TextureBinding(imageID: try XCTUnwrap(ids[1001]), udimTiles: ids)
        let mat = MaterialResource(name: "Canvas", baseColorTexture: binding)
        doc.materials[mat.id] = mat
        data.materialSlots = [mat.id]
        doc.objects[id]?.kind = .mesh(data)
        let stroke = try TilePaintStroke(binding: binding, images: doc.images, budget: size*size*4)
        let brush = PaintBrushSettings(color: SIMD4(1,0,0,0), radiusPixels: 6, strength: 1, hardness: 1)
        try stroke.paint(from: SIMD2(0.97,1), to: SIMD2(1.03,1), brush: brush, channels: .red)
        XCTAssertEqual(stroke.residentTileCount, 1)
        XCTAssertEqual(stroke.touchedTiles, [1001,1002,1011,1012])
        let regions = try stroke.takePreviewRegions()
        XCTAssertEqual(Set(regions.map(\.imageID)), Set([1001,1002,1011,1012].compactMap { ids[$0] }))
        XCTAssertEqual(stroke.residentTileCount, 1)
        let patches = try stroke.patches()
        let history = TransactionHistory(initialSnapshot: doc, budgetBytes: 32 << 10)
        let command = DocumentCommand.paintTiles(objectID: id, patches: patches)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let after = history.currentSnapshot.images
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertFalse(history.commit(command: command).isCommitted)
        XCTAssertEqual(after, history.currentSnapshot.images)
        for (tile, imageID) in ids {
            let img = try XCTUnwrap(after[imageID])
            if tile == 1013 { XCTAssertEqual(img, doc.images[imageID]); continue }
            let bytes = try XCTUnwrap(ColorService.decodeRGBA8(data: img.encodedBytes, isSRGB: true)).bytes
            let x = tile % 2 == 1 ? size-1 : 0
            let y = tile < 1011 ? size-1 : 0
            let i = 4 * (y * size + x)
            XCTAssertEqual(Array(bytes[i..<i+4]), [255,51,77,255])
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.images, doc.images)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.images, after)
    }

    func testBleedExtendsFourPixelsWithoutChangingMaskedChannels() throws {
        let plane = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        let uv = try XCTUnwrap(plane.uvCoordinates()).map { $0 * 0.5 + 0.25 }
        let mesh = try plane.replacingUVLayer(plane.activeUVLayerID, coordinates: uv)
        let canvas = TexturePaintCanvas(width: 64, height: 64, fillColor: SIMD4(0,0.2,0,1))
        let image = try canvas.makeImageResource().get()
        let stroke = try TilePaintStroke(binding: .init(imageID: image.id), images: [image.id: image])
        try stroke.paint(to: SIMD2(16.5/64, 32.5/64), brush: .init(color: .one, radiusPixels: 0.5, strength: 1),
                         channels: .red)
        try stroke.bleed(mesh: mesh, margin: 4)
        let painted = try XCTUnwrap(stroke.preview()[image.id])
        let data = try XCTUnwrap(ColorService.decodeRGBA8(data: painted.encodedBytes, isSRGB: true)).bytes
        let edge = 4 * (32 * 64 + 12)
        XCTAssertEqual(Array(data[(edge-4)..<(edge+4)]), [0,51,0,255,255,51,0,255])
    }

    func testMaskCloneAndMissingTiles() throws {
        let canvas = TexturePaintCanvas(width: 32, height: 32)
        let img = try canvas.makeImageResource(name: "Blank").get()
        let binding = TextureBinding(imageID: img.id, udimTiles: [:])
        let stroke = try TilePaintStroke(binding: binding, images: [img.id: img])
        try stroke.paint(to: SIMD2(0.5,0.5), brush: .init(radiusPixels: 2), mask: { _ in 0 })
        try stroke.paint(to: SIMD2(0.5,0.5), brush: .init(radiusPixels: 2), cloneOffset: .zero)
        XCTAssertTrue(try stroke.patches().isEmpty)
        try stroke.paint(to: SIMD2(1.5,0.5), brush: .init(radiusPixels: 2))
        XCTAssertEqual(stroke.missingTiles, [1002])
        XCTAssertThrowsError(try stroke.paint(to: SIMD2(.nan,1), brush: .init()))
        XCTAssertThrowsError(try TilePaintStroke(binding: binding, images: [:]))
    }

    func testBakeSelectedMapAndReflectedNormal() throws {
        let base = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        let uv = try XCTUnwrap(base.uvCoordinates()).map { $0 * 0.75 + SIMD2<Float>(1.125, 0.125) }
        let low = try base.addingUVLayer(name: "Normal", coordinates: uv)
        let layer = try XCTUnwrap(low.uvLayers.first { $0.name == "Normal" }?.id)
        let high = MeshHandle.plane(width: 2.5, depth: 2.5, segX: 8, segZ: 8)
        var reflected = matrix_identity_double4x4
        reflected.columns.0.x = -1
        reflected.columns.0.y = 0.1
        let result = try low.bakeTile(from: high, highToLow: reflected, mapType: .tangentNormal,
                                      width: 64, height: 64, tile: 1002, uvLayerID: layer, margin: 4)
        XCTAssertEqual(result.covered, 48*48)
        XCTAssertEqual(result.overlaps, 0)
        XCTAssertEqual(result.misses, 0)
        XCTAssertEqual(result.marginPixels, 56*56 - 48*48)
        let i = 4 * (32 * 64 + 32)
        XCTAssertGreaterThan(result.rgba8[i+2], 250)
        XCTAssertEqual(Double(result.rgba8[i]), 140, accuracy: 1)
        XCTAssertEqual(Double(result.rgba8[i+1]), 128, accuracy: 1)
        var translation = matrix_identity_double4x4
        translation.columns.3.y = 0.3
        let miss = try base.bakeTile(from: high, highToLow: translation, mapType: .height, width: 32, height: 32)
        XCTAssertEqual(miss.misses, 1024)
        translation.columns.3.y = 0.5
        let cage = try base.applyTransform(translation).get().mesh
        translation.columns.3.y = 0.3
        let guided = try base.bakeTile(from: high, highToLow: translation, mapType: .height, width: 32, height: 32, cage: cage)
        XCTAssertEqual(guided.misses, 0)
        XCTAssertThrowsError(try base.bakeTile(from: high, mapType: .height, width: 32, height: 32, cage: high))
    }
}
