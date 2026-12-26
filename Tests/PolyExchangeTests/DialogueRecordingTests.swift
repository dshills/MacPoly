import AVFAudio
import Foundation
import PolyCore
import PolyExchange
import XCTest

final class DialogueRecordingTests: XCTestCase {
    private func write(_ url: URL, silent: Bool) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 24_000))
        buffer.frameLength = 24_000
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<24_000 {
            channels[0][i] = 0
            channels[1][i] = !silent && (6_000..<12_000).contains(i) ? 0.55 : 0
        }
        try file.write(from: buffer)
    }

    func testEnvelopeUsesAllChannelsAndReturnsToRest() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try write(url, silent: false)
        for fps in [24.0, 60.0] {
            let text = try DialogueRecording.cues(from: url, start: 12, fps: fps)
            let marks = try SpeechCues(text).cues
            XCTAssertEqual(marks.first?.frame, 12)
            XCTAssertEqual(marks.first?.weights, .zero)
            XCTAssertEqual(marks.last?.frame, 12 + Int(fps))
            XCTAssertEqual(marks.last?.weights, .zero)
            XCTAssertEqual(marks.map(\.weights.x).max(), 0.86)
            XCTAssertTrue(marks.filter { $0.weights.x > 0 }.allSatisfy { (12 + Int(fps / 4) - 1 ..< 12 + Int(fps / 2)).contains($0.frame) })
        }
        XCTAssertThrowsError(try DialogueRecording.cues(from: url, start: 12, fps: 0))
    }

    func testSilenceNeverCreatesAPerformance() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try write(url, silent: true)
        XCTAssertThrowsError(try DialogueRecording.cues(from: url, start: 0, fps: 24))
    }
}
