import Foundation
import PolyCore
import PolyJobs
import PolyMetal
import XCTest

final class SequenceFramingTests: XCTestCase {
    private typealias Pixel = SIMD4<Float>

    func testFitAndFillSamplePixelCentersWithoutChangingAspect() throws {
        let pixels: [Pixel] = (0..<8).map { Pixel(Float($0), 0, 0, 1) }
        let film = SequenceMedia.film(width:4,height:2,pixels:pixels)
        let fit = try SequenceMedia.pixels(SequenceMedia.resize(film,width:4,height:4,framing:.fit))
        XCTAssertEqual(Array(fit[4..<12]),pixels)
        XCTAssertTrue((fit.prefix(4)+fit.suffix(4)).allSatisfy { $0 == .zero })
        let fill = try SequenceMedia.pixels(SequenceMedia.resize(film,width:2,height:2,framing:.fill))
        XCTAssertEqual(fill,[pixels[1],pixels[2],pixels[5],pixels[6]])
        let portrait = SequenceMedia.film(width:2,height:4,pixels:pixels)
        let square = try SequenceMedia.pixels(SequenceMedia.resize(portrait,width:2,height:2,framing:.fill))
        XCTAssertEqual(square,Array(pixels[2..<6]))
        let full = try SequenceMedia.pixels(SequenceMedia.resize(portrait,width:2,height:2))
        XCTAssertEqual(full.map { $0.x },[1,2,5,6])
    }

    func testChangingFramingBetweenCutsInvalidatesStillCacheAndRequiresVersionTwo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("wide.png")
        let red = SequenceMedia.film(width:32,height:16,pixels:Array(repeating:Pixel(1,0,0,1),count:512))
        try CompositeIO.write(red,to:file)
        let asset = SequenceAsset("wide.png",kind:.still)
        var full = SequenceStrip("First",source:.asset(asset.id),start:0,duration:1)
        var wide = SequenceStrip("Second",source:.asset(asset.id),start:1,duration:1)
        var edit = SequenceTimeline(width:32,height:32,rate:try RationalRate(24),
            root:.init(name:"Framing",duration:2,strips:[full,wide]),assets:[asset])
        XCTAssertFalse(String(decoding:try edit.encoded(),as:UTF8.self).contains("\"framing\""))
        full.framing = .fill
        wide.framing = .fit
        edit.root.strips = [full,wide]
        XCTAssertThrowsError(try edit.validate())
        edit.formatVersion = 2
        let saved = try JSONDecoder().decode(SequenceTimeline.self,from:edit.encoded())
        XCTAssertEqual(saved,edit)
        let renderer = try SequenceRenderer(timeline:saved,root:root)
        let first = try await SequenceMedia.pixels(renderer.frame(0))
        let second = try await SequenceMedia.pixels(renderer.frame(1))
        XCTAssertTrue(first.allSatisfy { $0.w == 1 })
        XCTAssertEqual(second.filter { $0.w == 1 }.count,512)
        XCTAssertTrue(second.prefix(256).allSatisfy { $0 == .zero })
        edit.assets[0].kind = .sound
        XCTAssertThrowsError(try edit.validate())
    }
}
