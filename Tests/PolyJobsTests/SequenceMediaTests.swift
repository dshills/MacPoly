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

    /// One impulse per speaker and a final coincident peak. No playback or external media.
    private func speakerTimeline(in root: URL, layoutTag: AudioChannelLayoutTag) throws -> SequenceTimeline {
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: layoutTag))
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let writer = try AVAudioFile(forWriting: root.appendingPathComponent("speakers.wav"), settings: settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        buffer.frameLength = 1600
        let planes = try XCTUnwrap(buffer.floatChannelData)
        for c in 0..<Int(format.channelCount) {
            for i in 0..<1600 { planes[c][i] = i == 600 + c ? 0.5 : 0 }
            planes[c][606] = 1
        }
        try writer.write(from: buffer)
        writer.close()
        let asset = SequenceAsset("speakers.wav", kind: .sound)
        let strip = SequenceStrip("Voices", source: .asset(asset.id), start: 0, duration: 1)
        return SequenceTimeline(width: 32, height: 32, rate: try RationalRate(30),
            root: .init(name: "Mix", duration: 1, strips: [strip]), assets: [asset])
    }

    func testSurroundCenterAndSurroundsReachStereoWAVWithoutClipping() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var timeline = try speakerTimeline(in: root, layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A)
        let mixer = try SequenceMixer(timeline: timeline, root: root)
        let url = root.appendingPathComponent("mix.wav")
        try mixer.write(to: url)
        let result = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        XCTAssertEqual(result.processingFormat.channelCount, 2)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: result.processingFormat, frameCapacity: 1600))
        try result.read(into: buffer)
        XCTAssertEqual(buffer.frameLength, 1600)
        let planes = try XCTUnwrap(buffer.floatChannelData)
        let front: Float = 0.20710678
        let side: Float = 0.14644661
        let expected: [[Float]] = [[front, 0, side, 0, side, 0, 1], [0, front, side, 0, 0, side, 1]]
        let preview = try mixer.scrub(frame: 0)
        for c in 0..<2 {
            for (i, want) in expected[c].enumerated() {
                XCTAssertEqual(planes[c][600 + i], want, accuracy: 0.000001)
                XCTAssertEqual(preview[c][600 + i], want, accuracy: 0.000001)
            }
        }
        let mono = try SequenceMixer(timeline: timeline, root: root, channels: 1)
        XCTAssertEqual(try mono.samples(start: 602, count: 1)[0][0], side, accuracy: 0.000001)
        let discrete = try SequenceMixer(timeline: timeline, root: root, channels: 6)
        let full = try discrete.samples(start: 600, count: 6)
        for c in 0..<6 {
            for i in 0..<6 { XCTAssertEqual(full[c][i], i == c ? 0.5 : 0) }
        }
        timeline.root.strips[0].pan = 1
        timeline.root.strips[0].gain = 0.5
        let balanced = try SequenceMixer(timeline: timeline, root: root).samples(start: 602, count: 1)
        XCTAssertEqual(balanced[0][0], 0)
        XCTAssertEqual(balanced[1][0], side / 2, accuracy: 0.000001)
    }

    func testUnsupportedChannelReductionRefusesInsteadOfDroppingSpeakers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let timeline = try speakerTimeline(in: root, layoutTag: kAudioChannelLayoutTag_Quadraphonic)
        XCTAssertThrowsError(try SequenceMixer(timeline: timeline, root: root)) { error in
            XCTAssertTrue(error.localizedDescription.contains("from 4 to 2 channels"))
        }
        let discrete = try SequenceMixer(timeline: timeline, root: root, channels: 4)
        XCTAssertEqual(try discrete.samples(start: 603, count: 1)[3][0], 0.5)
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
