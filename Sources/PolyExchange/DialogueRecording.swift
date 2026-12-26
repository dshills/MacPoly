import AVFAudio
import Foundation
import PolyCore

/// Convert the local voice envelope into editable OPEN cues. No speech service,
/// transcript or embedded audio is necessary. Each window uses absolute timing.
public enum DialogueRecording {
    public static func cues(from url: URL, start: Int, fps: Double) throws -> String {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat, hz = format.sampleRate
        let duration = Double(file.length) / hz
        guard (1...120).contains(fps), (1...8).contains(format.channelCount),
              (8000...192000).contains(hz), duration > 0, duration <= 60,
              (-1_000_000...1_000_000).contains(start) else {
            throw PolyCoreError.invalidOperation("Choose a voice recording up to one minute at 8–192 kHz and a timeline up to 120 fps.")
        }
        let end = Int(ceil(duration * fps))
        let stride = max(1, Int(ceil(fps / 30)))
        let capacity = AVAudioFrameCount(ceil(hz * Double(stride) / fps) + 1)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              let channels = buffer.floatChannelData else {
            throw PolyCoreError.invalidOperation("Could not read the audio samples.")
        }
        var levels = [(Int, Double)]()
        for frame in Swift.stride(from: 0, to: end, by: stride) {
            try Task.checkCancellation()
            let until = min(file.length, Int64((Double(frame + stride) * hz / fps).rounded()))
            guard until > file.framePosition else { break }
            let count = until - file.framePosition
            guard count <= capacity else { throw PolyCoreError.invalidOperation("Could not line up the audio frames.") }
            try file.read(into: buffer, frameCount: AVAudioFrameCount(count))
            guard buffer.frameLength > 0 else { break }
            var energy = 0.0
            for channel in 0..<Int(format.channelCount) {
                for i in 0..<Int(buffer.frameLength) {
                    let sample = Double(channels[channel][i])
                    energy += sample * sample
                }
            }
            let rms = sqrt(energy / Double(buffer.frameLength) / Double(format.channelCount))
            guard rms.isFinite else { throw PolyCoreError.invalidOperation("Invalid audio samples.") }
            levels.append((frame, rms))
        }
        let sorted = levels.map(\.1).sorted()
        guard let peak = sorted.last, peak > 0.0001 else { throw PolyCoreError.invalidOperation("This recording is silent.") }
        let high = max(peak * 0.18, sorted[Int(Double(sorted.count - 1) * 0.95)])
        var rows = [String]()
        for (frame, level) in levels {
            let open = 0.86 * sqrt(max(0, min(1, (level / high - 0.045) / 0.955)))
            let amount = (open * 100).rounded() / 100
            rows.append(amount == 0 ? "\(frame + start) REST" : "\(frame + start) OPEN \(amount)")
        }
        rows.append("\(start + end) REST")
        return rows.joined(separator: "\n")
    }
}
