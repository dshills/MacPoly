@testable import PolyCore
import PolyGeometry
import XCTest
import simd

/// Rules between paint layers and the rest of the document.
final class PaintDocumentTests: XCTestCase {
    private func solid(_ rgb: [UInt8], size: Int = 256) throws -> PolyCore.ImageResource {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data((0..<size * size).flatMap { _ in rgb + [255] }), width: size, height: size).get()
        return PolyCore.ImageResource(name: "Solid", format: .png, width: size, height: size, encodedBytes: png)
    }

    func testReplacingTheOriginalImageFlattensAgain() throws {
        let red = try solid([200, 0, 0]), blue = try solid([0, 0, 200])
        var f = try PaintFixture { m, doc in
            doc.images[red.id] = red
            m.baseColorFactor = .one
            m.baseColorTexture = TextureBinding(imageID: red.id)
        }
        let layer = PaintLayer(name: "Paint"), start = try f.start(size: nil, layers: [layer]), surface = try f.surface(start), hit = try XCTUnwrap(surface.hit(origin: [-0.5, 0, 5], direction: [0, 0, -1]))
        try f.commit(start.filling(.island(hit), layer: layer.id, values: .init(color: [0, 1, 0]), surface: surface, slot: 0, compositor: PaintCompositor(images: f.doc.images)))
        XCTAssertEqual(try f.pixel(0.5, 0, surface: surface)[..<3], [200, 0, 0])
        let history = TransactionHistory(initialSnapshot: f.doc), before = f.doc.semanticHash()
        XCTAssertTrue(try history.commit(command: .relinkImage(imageID: red.id, newImage: blue)).isCommitted)
        f.doc = history.currentSnapshot
        XCTAssertEqual(try f.pixel(0.5, 0, surface: surface)[..<3], [0, 0, 200], "The map shows the new picture.")
        XCTAssertEqual(try f.pixel(-0.5, 0, surface: surface)[..<3], [0, 255, 0], "The paint stays.")
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), before)
        // A picture that cannot be read changes nothing.
        let broken = PolyCore.ImageResource(name: "Broken", format: .png, width: 256, height: 256, encodedBytes: Data([1, 2, 3]))
        XCTAssertThrowsError(try DocumentReducer.apply(command: .relinkImage(imageID: red.id, newImage: broken), to: f.doc, selection: .init()).get())
    }

    func testPaintStopsBeforeTheProjectCannotBeSaved() throws {
        // Sixteen 4K pictures are all that one project can hold.
        func fill(_ count: Int) throws -> PaintFixture {
            try PaintFixture { _, doc in
                for i in 0..<count {
                    let image = PolyCore.ImageResource(name: "Big \(i)", format: .png, width: 4096, height: 4096, encodedBytes: Data([UInt8(i)]))
                    doc.images[image.id] = image
                }
            }
        }
        for (count, fits) in [(15, true), (16, false)] {
            var f = try fill(count)
            let stack = try f.start(size: 256), surface = try f.surface(stack)
            let filled = try stack.filling(.object, layer: stack.layers[0].id, values: .init(color: [1, 0, 0]), surface: surface, slot: 0, compositor: PaintCompositor(images: [:]))
            if fits { XCTAssertNoThrow(try f.commit(filled)) } else {
                XCTAssertThrowsError(try f.commit(filled)) { XCTAssertTrue($0.localizedDescription.contains("1 GB"), $0.localizedDescription) }
            }
        }
    }
}
