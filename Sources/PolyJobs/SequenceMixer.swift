import AVFoundation
import Foundation
import PolyCore

/// Pull-based 48 kHz mixer. Every strip boundary is converted from its
/// absolute rational time once. A split preserves its parent's phase.
public final class SequenceMixer {
    public static let sampleRate = 48_000
    public let channels, sampleCount: Int
    private let rate: RationalRate
    private let audioRate: RationalRate
    private let layers: [Sound]

    private struct Mapping {
        var scale: Double
        var bias: Double
        func local(_ sample: Int) -> Double { Double(sample) * scale + bias }
        func boundary(_ local: Int) -> Int {
            let x = ceil((Double(local)-bias) / scale - 1e-8)
            return Int(min(1e15,max(-1e15,x)))
        }
    }

    private struct Automation {
        let strip: SequenceStrip
        let phase: Mapping
    }

    /// Speaker positions for a conventional 5.1 to stereo fold-down. The optional LFE
    /// effects track stays in the surround master, never in the stereo main channels.
    private struct Surround {
        let left, right, center, leftSurround, rightSurround: Int

        static func routing(_ file: AVAudioFile, to outputs: Int) throws -> Self? {
            let inputs = Int(file.processingFormat.channelCount)
            guard inputs > 2, inputs > outputs else { return nil }
            let unsupported = SequenceError("Cannot mix \(file.url.lastPathComponent) from \(inputs) to \(outputs) channels. Supply a stereo mix or retain the source channels.")
            guard inputs == 6, outputs <= 2,
                  let layout = file.fileFormat.channelLayout ?? file.processingFormat.channelLayout else { throw unsupported }
            switch layout.layoutTag {
            case kAudioChannelLayoutTag_MPEG_5_1_A, kAudioChannelLayoutTag_WAVE_5_1_B:
                return Self(left: 0, right: 1, center: 2, leftSurround: 4, rightSurround: 5)
            case kAudioChannelLayoutTag_MPEG_5_1_B, kAudioChannelLayoutTag_MPEG_5_1_E:
                return Self(left: 0, right: 1, center: 4, leftSurround: 2, rightSurround: 3)
            case kAudioChannelLayoutTag_MPEG_5_1_C, kAudioChannelLayoutTag_Ogg_5_1:
                return Self(left: 0, right: 2, center: 1, leftSurround: 3, rightSurround: 4)
            case kAudioChannelLayoutTag_MPEG_5_1_D:
                return Self(left: 1, right: 2, center: 0, leftSurround: 3, rightSurround: 4)
            case kAudioChannelLayoutTag_UseChannelBitmap:
                // WAV speaker masks for L/R/C/LFE with back or side surrounds.
                let mask = layout.layout.pointee.mChannelBitmap.rawValue
                guard mask == 0x3f || mask == 0x60f else { throw unsupported }
                return Self(left: 0, right: 1, center: 2, leftSurround: 4, rightSurround: 5)
            default:
                throw unsupported
            }
        }

        // Center and surrounds sit 3 dB below the fronts. Reserve enough headroom
        // for coincident full-scale samples, before the editor's gain and balance.
        static let side = Float(0.5).squareRoot()
        static let headroom = 1 / (1 + 2 * side)
    }

    private struct Sound {
        let file: AVAudioFile
        let range: Range<Int>
        let map: Mapping
        let automation: [Automation]
        let surround: Surround?
    }

    public init(timeline: SequenceTimeline, root: URL, channels: Int = 2) throws {
        try timeline.validate()
        guard (1...8).contains(channels) else { throw SequenceError("Choose 1–8 output channels.") }
        self.channels = channels
        rate = timeline.rate
        let audio = try RationalRate(Self.sampleRate)
        audioRate = audio
        func offset(_ index: Int) -> Int { Int(timeline.rate.convert(Int64(index), to: audio)) }
        let count = offset(timeline.root.duration)
        sampleCount = count
        var result = [Sound]()
        let assets = Dictionary(uniqueKeysWithValues: timeline.assets.map { ($0.id,$0) })
        let edits = Dictionary(uniqueKeysWithValues: timeline.nested.map { ($0.id,$0) })
        var files = [UUID: AVAudioFile]()
        var visited = 0
        func prepare(_ edit: SequenceEdit, map: Mapping, range: Range<Int>, controls: [Automation]) throws {
            for strip in edit.strips where !strip.muted {
                visited += 1
                guard visited <= 65_536 else { throw SequenceError("Too many expanded sequence strips.") }
                let lo = max(range.lowerBound, map.boundary(offset(strip.start)))
                let hi = min(range.upperBound, map.boundary(offset(strip.end)))
                guard hi > lo else { continue }
                let origin = offset(strip.start - strip.trimOffset)
                let speed = strip.speed?.value ?? 1
                let phase = Mapping(scale: map.scale, bias: map.bias - Double(origin))
                let gain = controls + [Automation(strip: strip, phase: phase)]
                var next = Mapping(scale: phase.scale*speed, bias: phase.bias*speed + Double(offset(strip.sourceIn)))
                switch strip.source {
                case .nested(let id):
                    guard let nested = edits[id] else { throw SequenceError("Missing nested sound edit.") }
                    try prepare(nested, map: next, range: lo..<hi, controls: gain)
                case .asset(let id):
                    guard let asset = assets[id], asset.kind == .sound else { continue }
                    let url = try asset.url(root: root)
                    let file: AVAudioFile
                    if let cached = files[id] { file = cached }
                    else {
                        do { file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) }
                        catch { throw SequenceError("Offline or unreadable sound \(url.lastPathComponent).") }
                        files[id] = file
                    }
                    let nativeRate = file.processingFormat.sampleRate
                    guard (8_000...192_000).contains(nativeRate), (1...8).contains(file.processingFormat.channelCount) else {
                        throw SequenceError("Sound requires 1–8 channels at 8–192 kHz.")
                    }
                    let ratio = nativeRate / Double(Self.sampleRate)
                    next.scale *= ratio
                    next.bias *= ratio
                    guard next.scale <= 512, next.scale >= 1e-6 else {
                        throw SequenceError("The combined sound speed exceeds the resampling limits.")
                    }
                    let surround = try Surround.routing(file, to: channels)
                    result.append(Sound(file: file, range: lo..<hi, map: next, automation: gain, surround: surround))
                default: break
                }
            }
        }
        try prepare(timeline.root, map: Mapping(scale: 1, bias: 0), range: 0..<count, controls: [])
        layers = result
    }

    public var hasSound: Bool { !layers.isEmpty }

    /// Noninterleaved floating-point planes. Reading an arbitrary block does
    /// not change future timing. Empty audio regions remain silent.
    public func samples(start: Int, count: Int) throws -> [[Float]] {
        guard start >= 0, start <= sampleCount, (1...65536).contains(count), count <= sampleCount-start else {
            throw SequenceError("Invalid sound sample interval.")
        }
        var output = Array(repeating: [Float](repeating: 0, count: count), count: channels)
        for sound in layers {
            let a = max(start, sound.range.lowerBound)
            let b = min(start+count, sound.range.upperBound)
            guard b > a else { continue }
            let file = sound.file
            let first = max(0, Int(floor(sound.map.local(a))))
            let last = min(Int(file.length), Int(floor(sound.map.local(b-1))) + 2)
            if first >= last { continue }
            let length = last - first
            guard length <= 4_194_304,
                  let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(length))
            else { throw SequenceError("Reduce sound speed or request a smaller sample interval.") }
            if file.framePosition != first { file.framePosition = AVAudioFramePosition(first) }
            try file.read(into: pcm, frameCount: AVAudioFrameCount(length))
            guard let planes = pcm.floatChannelData, pcm.frameLength == length else {
                throw SequenceError("Unexpected end of decoded sound.")
            }
            let sourceChannels = Int(file.processingFormat.channelCount)
            for i in a..<b {
                let pos = sound.map.local(i) - Double(first)
                if pos < 0 || pos >= Double(length) { continue }
                let index = Int(pos), next = min(index+1, length-1), mix = Float(pos - Double(index))
                var gain = 1.0, pan = 0.0
                for control in sound.automation {
                    let t = control.phase.local(i) * rate.value / Double(Self.sampleRate)
                    let strip = control.strip
                    if strip.curves.isEmpty {
                        gain *= strip.gain * strip.envelope(at: t)
                        pan = min(1,max(-1,pan + strip.pan))
                    } else {
                        gain *= strip.value(.gain, at: t) * strip.envelope(at: t)
                        pan = min(1,max(-1,pan + strip.value(.pan, at: t)))
                    }
                }
                func source(_ channel: Int) -> Float {
                    let p = planes[channel]
                    return p[index] + mix * (p[next] - p[index])
                }
                if let s = sound.surround {
                    let center = source(s.center)
                    let left = (source(s.left) + Surround.side * (center + source(s.leftSurround))) * Surround.headroom
                    let right = (source(s.right) + Surround.side * (center + source(s.rightSurround))) * Surround.headroom
                    if channels == 1 {
                        output[0][i-start] += Float(gain * 0.5) * (left + right)
                    } else {
                        output[0][i-start] += left * Float(gain * min(1, 1-pan))
                        output[1][i-start] += right * Float(gain * min(1, 1+pan))
                    }
                } else if channels == 1 && sourceChannels > 1 {
                    output[0][i-start] += Float(gain * 0.5) * (source(0)+source(1))
                } else {
                    let count = sourceChannels == 1 ? min(2,channels) : min(sourceChannels,channels)
                    for c in 0..<count {
                        let balance = c == 0 ? min(1,1-pan) : (c == 1 ? min(1,1+pan) : 1)
                        output[c][i-start] += source(min(c,sourceChannels-1)) * Float(gain*balance)
                    }
                }
            }
        }
        return output
    }

    public func scrub(frame: Int) throws -> [[Float]] {
        guard frame >= 0 && frame < 10_000_000 else { throw SequenceError("Invalid scrub frame.") }
        let start = Int(rate.convert(Int64(frame),to: audioRate))
        let stop = Int(rate.convert(Int64(frame+1),to: audioRate))
        return try samples(start: start, count: stop-start)
    }

    public func waveform(bins: Int) throws -> [Float] {
        guard (1...8192).contains(bins) else { throw SequenceError("Invalid waveform bin count.") }
        var peaks = [Float](repeating: 0, count: bins)
        for start in stride(from: 0, to: sampleCount, by: 4096) {
            try Task.checkCancellation()
            let data = try samples(start: start, count: min(4096,sampleCount-start))
            for i in data[0].indices {
                let k = (start+i)*bins/sampleCount
                for channel in data { peaks[k] = max(peaks[k],abs(channel[i])) }
            }
        }
        return peaks
    }

    public func write(to url: URL, cancelled: () -> Bool = { false }) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "wav",
              sampleCount * channels * 4 < 4_294_967_000 else {
            throw SequenceError("Choose a WAV below the RIFF size limit.")
        }
        let tag: AudioChannelLayoutTag
        switch channels {
        case 1: tag = kAudioChannelLayoutTag_Mono
        case 2: tag = kAudioChannelLayoutTag_Stereo
        case 6: tag = kAudioChannelLayoutTag_MPEG_5_1_A
        case 8: tag = kAudioChannelLayoutTag_MPEG_7_1_C
        default: tag = kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
        }
        guard let layout = AVAudioChannelLayout(layoutTag: tag) else {
            throw SequenceError("Unsupported channel layout.")
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
        let staging = url.deletingLastPathComponent().appendingPathComponent(".mix-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: staging) }
        do {
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            let writer = try AVAudioFile(forWriting: staging, settings: settings,
                                         commonFormat: .pcmFormatFloat32, interleaved: false)
            for start in stride(from: 0, to: sampleCount, by: 4096) {
                if cancelled() || Task.isCancelled { throw CancellationError() }
                let count = min(4096, sampleCount-start)
                let data = try samples(start: start, count: count)
                guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                      let planes = pcm.floatChannelData else { throw SequenceError("Cannot allocate audio buffer.") }
                pcm.frameLength = AVAudioFrameCount(count)
                for c in 0..<channels {
                    data[c].withUnsafeBufferPointer { planes[c].update(from: $0.baseAddress!, count: count) }
                }
                try writer.write(from: pcm)
            }
            writer.close()
        }
        guard rename(staging.path,url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
