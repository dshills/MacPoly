import Foundation
import PolyExchange
import XCTest

final class BlendProjectTests: XCTestCase {
    private func rejected(_ bytes: Data, contains detail: String? = nil) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let input = dir.appendingPathComponent("source.blend")
        try bytes.write(to:input)
        XCTAssertThrowsError(try BlendProject(from:input)) { error in
            if let detail { XCTAssertTrue(error.localizedDescription.contains(detail),error.localizedDescription) }
        }
        XCTAssertEqual(try Data(contentsOf:input),bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path),["source.blend"])
    }

    func testUnsupportedVersionAndArchitecture() throws {
        try rejected(Data("BLENDER-v410".utf8),contains:"Unsupported Blender version")
        try rejected(Data("BLENDER17-01v0600".utf8),contains:"Unsupported Blender version")
        try rejected(Data("BLENDER17-01V0503".utf8),contains:"Unsupported Blender version")
        try rejected(Data("not a project".utf8),contains:"signature")
    }

    func testMalformedHeaderAndUnknownLayout() throws {
        let project = Data("BLENDER17-01v0503".utf8)
        try rejected(project,contains:"ENDB")
        try rejected(project + Data("DATA".utf8) + Data(repeating:255,count:28))
        let end = Data("ENDB".utf8) + Data(repeating:0,count:28)
        var schema = Data("DNA1".utf8) + Data(repeating:0,count:28)
        schema[16] = 4
        schema.append(Data("SDNA".utf8))
        try rejected(project+schema+end,contains:"SDNA layout")
        try rejected(project+schema+end+Data([0]),contains:"ENDB")
        try rejected(project+schema+schema+end)
    }

    func testCompressionCannotSkipValidation() throws {
        // A gzip stream containing just the Blender 5.3 file header.
        let gzip = Data([31,139,8,0,0,0,0,0,0,255,115,242,113,245,115,113,13,50,52,215,
                         53,48,44,51,48,53,48,6,0,147,198,105,67,17,0,0,0])
        try rejected(gzip,contains:"ENDB")
        try rejected(gzip.dropLast(1),contains:"gzip")
        try rejected(gzip+gzip)
        try rejected(Data([0x28,0xb5,0x2f,0xfd,0xff]))
    }

    func testZstandardFrameLimitsAndChecksums() throws {
        // Zstandard single-segment frame, one raw block. An incomplete
        // Blender header must reach the same ENDB check as a plain file.
        let magic = Data([0x28,0xb5,0x2f,0xfd])
        let header = Data("BLENDER17-01v0503".utf8)
        let raw = Data([0x89,0,0]) + header
        let frame = magic + Data([0x20,17]) + raw
        let seek = Data([0x5e,0x2a,0x4d,0x18,0,0,0,0])
        try rejected(frame + seek,contains:"ENDB")
        try rejected(frame.dropLast(),contains:"Zstandard")
        try rejected(frame + Data([0]),contains:"Zstandard")
        try rejected(magic + Data([0,0]) + raw,contains:"Zstandard") // no size
        try rejected(magic + Data([0xa0,1,0,0,0x20]) + raw,contains:"Zstandard") // 512 MiB + 1
        try rejected(magic + Data([0x24,17]) + raw + Data(repeating:0,count:4),contains:"Zstandard")
        var frames = frame
        for _ in 0..<4095 { frames.append(seek) }
        try rejected(frames,contains:"ENDB")
        try rejected(frames + seek,contains:"Zstandard")
    }

    func testEditPlanRoundTripAndMalformedValues() throws {
        let edits = BlendChanges(sourceSHA256:"pin",values:["SCStage/frameEnd":50])
        let copy = try JSONDecoder().decode(BlendChanges.self,from:JSONEncoder().encode(edits))
        XCTAssertEqual(copy.sourceSHA256,"pin")
        XCTAssertEqual(copy.values,edits.values)
        let invalid = BlendChanges(sourceSHA256:"pin",values:["SCStage/frameEnd":.infinity])
        XCTAssertThrowsError(try JSONEncoder().encode(invalid))
    }
}
