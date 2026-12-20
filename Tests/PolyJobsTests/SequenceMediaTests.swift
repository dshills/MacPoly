import AVFoundation
import PolyCore
import PolyJobs
import PolyMetal
import XCTest

final class SequenceMediaTests: XCTestCase {
    func testProxyKeysAndDeliveryUsesOriginalMedia() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let url = root.appendingPathComponent("source.png")
        let film = SequenceMedia.film(width:32,height:32,pixels:(0..<1024).map { i in
            SIMD4<Float>(i.isMultiple(of:2) ? 1 : 0,0,0,1)
        })
        try CompositeIO.write(film,to:url)
        let media = SequenceAsset("source.png",kind:.still)
        let strip = SequenceStrip("Plate",source:.asset(media.id),start:0,duration:48)
        let timeline = SequenceTimeline(width:32,height:32,rate:try RationalRate(24),
            root:.init(name:"Test",duration:48,strips:[strip]),assets:[media])
        let proxy = try SequenceProxy(directory:root.appendingPathComponent("cache"))
        let reduced = try await SequenceRenderer(timeline:timeline,root:root,preview:proxy).frame(0)
        let original = try await SequenceRenderer(timeline:timeline,root:root).frame(0)
        XCTAssertNotEqual(reduced.channels,original.channels)
        XCTAssertEqual(original.channels,film.channels)
        let old = try proxy.location(for:url,index:0,rate:timeline.rate)
        let alternate = try SequenceProxy(directory:proxy.directory,divisor:4)
        XCTAssertNotEqual(try alternate.location(for:url,index:0,rate:timeline.rate),old)
        try CompositeIO.write(reduced,to:url)
        XCTAssertNotEqual(try proxy.location(for:url,index:0,rate:timeline.rate),old)
    }

    func testScrubWaveformAndSixChannelWAV() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let file = root.appendingPathComponent("pulse.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:48000,channels:1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:48000))
        buffer.frameLength = 48000
        for i in 0..<48000 { buffer.floatChannelData![0][i] = i == 10000 ? 0.75 : 0 }
        let writer = try AVAudioFile(forWriting:file,settings:format.settings)
        try writer.write(from:buffer)
        writer.close()
        let asset = SequenceAsset("pulse.wav",kind:.sound)
        var strip = SequenceStrip("Sync",source:.asset(asset.id),start:0,duration:30)
        strip.pan = -1
        strip.speed = try RationalRate(1,2)
        strip.gain = 0.5
        let timeline = SequenceTimeline(width:32,height:32,rate:try RationalRate(30000,1001),
            root:.init(name:"Test",duration:30,strips:[strip]),assets:[asset])
        let mixer = try SequenceMixer(timeline:timeline,root:root,channels:6)
        let wave = try mixer.waveform(bins:100)
        XCTAssertEqual(wave.max(),0.375)
        let samples = try mixer.samples(start:19999,count:3)
        XCTAssertEqual(samples[0],[0.1875,0.375,0.1875])
        XCTAssertEqual(samples[1],[0,0,0])
        XCTAssertEqual(try mixer.scrub(frame:12)[0].max(),0.375)
        let output = root.appendingPathComponent("surround.wav")
        try mixer.write(to:output)
        let result = try AVAudioFile(forReading:output)
        XCTAssertEqual(result.processingFormat.channelCount,6)
        XCTAssertEqual(result.length,48048)
    }
}
