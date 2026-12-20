import AVFoundation
import CoreMedia
import Foundation
import PolyCore

/// QuickTime carries non-drop source frame numbers. Audio is a 48 kHz mono
/// or stereo PCM source, cut at exact rational frame boundaries and encoded AAC.
struct DeliveryTracks {
    let rate: RationalRate
    let timecode: AVAssetWriterInput?
    let timecodeSample: CMSampleBuffer?
    let sound: AVAudioFile?
    let audio: AVAssetWriterInput?

    init(request: MovieExportRequest, rate: RationalRate, count: Int, writer: AVAssetWriter,
         video: AVAssetWriterInput) throws {
        self.rate = rate
        if let first = request.timecodeStart {
            let frame = CMTime(value: Int64(rate.denominator), timescale: Int32(rate.numerator))
            var description: CMTimeCodeFormatDescription?
            let status = CMTimeCodeFormatDescriptionCreate(allocator: kCFAllocatorDefault,
                timeCodeFormatType: kCMTimeCodeFormatType_TimeCode32, frameDuration: frame,
                frameQuanta: UInt32(rate.value.rounded()), flags: 0, extensions: nil,
                formatDescriptionOut: &description)
            guard status == noErr, let description else { throw DeliveryError("Cannot create timecode format.") }
            let input = AVAssetWriterInput(mediaType: .timecode, outputSettings: nil, sourceFormatHint: description)
            input.mediaTimeScale = CMTimeScale(rate.numerator)
            guard writer.canAdd(input) else { throw DeliveryError("Container cannot store timecode.") }
            writer.add(input)
            guard video.canAddTrackAssociation(withTrackOf: input, type: AVAssetTrack.AssociationType.timecode.rawValue) else {
                throw DeliveryError("Cannot associate the timecode with the video track.")
            }
            video.addTrackAssociation(withTrackOf: input, type: AVAssetTrack.AssociationType.timecode.rawValue)
            self.timecode = input
            let duration = CMTime(value: Int64(count) * Int64(rate.denominator), timescale: Int32(rate.numerator))
            timecodeSample = try withUnsafeBytes(of: Int32(first).bigEndian) {
                try Self.sample(bytes: $0, description: description, duration: duration, start: .zero, count: 1)
            }
        } else {
            timecode = nil
            timecodeSample = nil
        }
        if let url = request.audioURL {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
            let channels = Int(file.processingFormat.channelCount)
            let audioRate = try RationalRate(48_000)
            guard (1...2).contains(channels), file.processingFormat.sampleRate == 48_000,
                  file.length >= rate.convert(Int64(count), to: audioRate) else {
                throw DeliveryError("Supply 48 kHz mono or stereo audio spanning the complete movie.")
            }
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: channels,
                AVSampleRateKey: 48_000, AVEncoderBitRateKey: channels * 96_000
            ], sourceFormatHint: file.processingFormat.formatDescription)
            guard writer.canAdd(input) else { throw DeliveryError("Cannot add AAC audio to this movie.") }
            writer.add(input)
            sound = file
            audio = input
        } else { sound = nil; audio = nil }
    }

    func begin() throws {
        if let timecode, let sample = timecodeSample {
            guard timecode.append(sample) else { throw DeliveryError("Timecode append failed.") }
            timecode.markAsFinished()
        }
    }

    func addAudio(through frame: Int) throws {
        guard let audio, let sound else { return }
        let target = rate.convert(Int64(frame), to: try RationalRate(48_000))
        let first = sound.framePosition
        let frames = AVAudioFrameCount(target - first)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: frames) else {
            throw DeliveryError("Cannot allocate audio frame.")
        }
        try sound.read(into: buffer, frameCount: frames)
        let block = buffer.audioBufferList.pointee.mBuffers
        guard let pointer = block.mData, buffer.frameLength == frames else {
            throw DeliveryError("Unexpected end of audio before frame \(frame).")
        }
        let sample = try Self.sample(bytes: .init(start: pointer, count: Int(block.mDataByteSize)),
            description: sound.processingFormat.formatDescription, duration: CMTime(value: 1, timescale: 48_000),
            start: CMTime(value: first, timescale: 48_000), count: Int(frames))
        guard audio.append(sample) else { throw DeliveryError("Audio append failed at frame \(frame).") }
    }

    func finish() { audio?.markAsFinished() }

    private static func sample(bytes: UnsafeRawBufferPointer, description: CMFormatDescription,
                               duration: CMTime, start: CMTime, count: Int) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: start, decodeTimeStamp: .invalid)
        var size = bytes.count / count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes.count,
            flags: 0, blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block,
                  offsetIntoDestination: 0, dataLength: bytes.count) == noErr,
              CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: description,
                  sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                  sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { throw DeliveryError("Cannot create movie metadata or audio sample.") }
        return sample
    }
}
