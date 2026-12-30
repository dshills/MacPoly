import Foundation
import Darwin
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import CryptoKit
import ImageIO
import PolyCore
import PolyMetal
import PolyStorage

// MARK: - Movie Export Request & Result (V1.1 Native Movie Export)

public enum MovieTransfer: String, Sendable, Codable { case rec709, sRGB }

public struct MovieExportRequest: Sendable {
    public var outputURL: URL
    public var format: MovieOutputFormat
    public var width: Int
    public var height: Int
    public var fps: Int
    public var overwrite: Bool
    public var frameRate: RationalRate?
    public var timecodeStart: Int?
    public var audioURL: URL?
    public var transfer: MovieTransfer = .rec709

    public init(
        outputURL: URL,
        format: MovieOutputFormat,
        width: Int,
        height: Int,
        fps: Int = 24,
        overwrite: Bool = false
    ) {
        self.outputURL = outputURL
        self.format = format
        self.width = width
        self.height = height
        self.fps = fps
        self.overwrite = overwrite
    }

    /// Match a background plate first. Otherwise keep the exact clock used to
    /// evaluate this clip, including rates such as 24000/1001.
    public init(outputURL: URL, format: MovieOutputFormat, width: Int, height: Int,
                clip: AnimationClip?, matchingRate: RationalRate? = nil,
                fallbackFPS: Int = 24, overwrite: Bool = false) {
        self.init(outputURL: outputURL, format: format, width: width, height: height,
                  fps: clip?.fps ?? fallbackFPS, overwrite: overwrite)
        frameRate = matchingRate ?? clip?.action?.frameRate
    }
}

public struct MovieExportResult: Sendable, Equatable {
    public let outputURL: URL
    public let format: MovieOutputFormat
    public let frameCount: Int
    public let durationSeconds: Double
    public let bytes: Int64
    public let sha256: String

    public init(
        outputURL: URL,
        format: MovieOutputFormat,
        frameCount: Int,
        durationSeconds: Double,
        bytes: Int64,
        sha256: String
    ) {
        self.outputURL = outputURL
        self.format = format
        self.frameCount = frameCount
        self.durationSeconds = durationSeconds
        self.bytes = bytes
        self.sha256 = sha256
    }
}

// MARK: - Native AVAssetWriter Movie Encoder

public final class MovieEncoder: Sendable {
    private init() {}

    /// Encodes an ordered array of sRGB PNG frames into a native MP4 (H.264/HEVC) or QuickTime ProRes (.mov) file.
    /// Writes atomically to a hidden sibling temporary file, verifies completion, moves into place, and computes SHA-256.
    public static func encodeSequence(
        framePNGs: [Data],
        request: MovieExportRequest
    ) async throws -> MovieExportResult {
        try await encodeSequence(count: framePNGs.count, request: request) { framePNGs[$0] }
    }

    /// Encodes frames as `frame` produces them, in order, so that only one PNG is held at a time.
    public static func encodeSequence(
        count: Int,
        request: MovieExportRequest,
        frame: @escaping @Sendable (Int) throws -> Data
    ) async throws -> MovieExportResult {
        try validateRequest(request, frameCount: count)

        let token = RenderCancellationToken()
        let frame = GraphicsResetReport.carried(frame)
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try encodeStream(count: count, request: request, cancellation: token, frame: frame)
            }.value
        } onCancel: { token.cancel() }
    }

    /// Reads verified frames declared in a `manifest.render.json` sequence directory and encodes them into a movie.
    public static func encodeFromDirectory(
        manifestURL: URL,
        request: MovieExportRequest
    ) async throws -> MovieExportResult {
        let manifestData: Data
        do {
            manifestData = try Data(contentsOf: manifestURL)
        } catch {
            throw RenderJobError.ioError("Failed to read render manifest '\(manifestURL.path)': \(error.localizedDescription)")
        }

        let manifest = try RenderSequenceManifest.parseCanonicalJSON(from: manifestData)
        let verifiedFrames = manifest.frames
            .filter { $0.status == "verified" }
            .sorted { $0.frame < $1.frame }

        guard !verifiedFrames.isEmpty else {
            throw RenderJobError.invalidFrameRange("No verified frames found in render manifest '\(manifestURL.lastPathComponent)'.")
        }

        let sourceDir = manifestURL.deletingLastPathComponent()
        guard Int128(manifest.endFrame) - Int128(manifest.startFrame) + 1 == Int128(verifiedFrames.count),
              verifiedFrames.enumerated().allSatisfy({ manifest.startFrame + $0.offset == $0.element.frame }) else {
            throw RenderJobError.invalidFrameRange("Repair missing or failed sequence frames before movie encoding.")
        }
        var frames = [URL]()

        for entry in verifiedFrames {
            try Task.checkCancellation()
            guard RenderSequenceManifest.isValidSingleSegmentPNGFilename(entry.filename) else {
                throw RenderJobError.ioError("Unsafe frame filename '\(entry.filename)' in render manifest.")
            }
            let frameURL = sourceDir.appendingPathComponent(entry.filename, isDirectory: false)
            let file = try computeFileSizeAndSHA256(at: frameURL)
            guard file.bytes == entry.bytes, file.sha256 == entry.sha256 else {
                throw RenderJobError.ioError("Frame '\(entry.filename)' changed after verification.")
            }
            frames.append(frameURL)
        }
        let urls = frames
        let token = RenderCancellationToken()
        return try await withTaskCancellationHandler {
            try await Task.detached {
                try encodeFrames(urls, request: request, cancellation: token)
            }.value
        } onCancel: { token.cancel() }
    }

    /// The worker reads a single frame at a time and polls cancellation while
    /// waiting for AVFoundation, including during writer finalization.
    public static func encodeFrames(_ frames: [URL], request: MovieExportRequest,
                                    cancellation: RenderCancellationToken = .init()) throws -> MovieExportResult {
        try validateRequest(request, frameCount: frames.count)
        return try encodeStream(count: frames.count, request: request, cancellation: cancellation) { i in
            try Data(contentsOf: frames[i], options: .mappedIfSafe)
        }
    }

    // MARK: - Validation

    /// Run before rendering a sequence and again when the encoder starts.
    public static func validateRequest(_ request: MovieExportRequest, frameCount: Int) throws {
        if let rate = request.frameRate, !(1...120).contains(rate.value) {
            throw RenderJobError.invalidFrameRange("Unsupported rational movie rate.")
        }
        if let first = request.timecodeStart {
            guard request.format == .proRes422 || request.format == .proRes4444,
                  first >= 0, first <= Int(Int32.max) - frameCount else {
                throw RenderJobError.invalidFrameRange("A non-negative embedded timecode requires QuickTime ProRes.")
            }
        }
        guard frameCount > 0 else {
            throw RenderJobError.invalidFrameRange("Cannot encode movie from zero frames.")
        }
        guard (TimeClock.minFPS...TimeClock.maxFPS).contains(request.fps) else {
            throw RenderJobError.invalidFrameRange("Invalid frame rate \(request.fps) fps (must be \(TimeClock.minFPS)...\(TimeClock.maxFPS)).")
        }
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(request.width) else {
            throw RenderJobError.invalidDimensions(
                "Movie width \(request.width) must be between \(RenderSettings.minDimension) and \(RenderSettings.maxDimension)."
            )
        }
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(request.height) else {
            throw RenderJobError.invalidDimensions(
                "Movie height \(request.height) must be between \(RenderSettings.minDimension) and \(RenderSettings.maxDimension)."
            )
        }

        switch request.format {
        case .pngSequence:
            throw RenderJobError.ioError("MovieEncoder requires a movie format (mp4H264, mp4HEVC, proRes422, or proRes4444), not pngSequence.")
        case .mp4H264, .mp4HEVC:
            guard request.width % 2 == 0 && request.height % 2 == 0 else {
                throw RenderJobError.invalidDimensions(
                    "\(request.format.displayName) requires even dimensions (got \(request.width)x\(request.height))."
                )
            }
        case .proRes422:
            guard request.width % 2 == 0 else {
                throw RenderJobError.invalidDimensions(
                    "\(request.format.displayName) requires even width (got \(request.width)x\(request.height))."
                )
            }
        case .proRes4444:
            break
        }

        let filename = request.outputURL.lastPathComponent
        guard !filename.isEmpty && filename != "." && filename != ".." && !request.outputURL.hasDirectoryPath else {
            throw RenderJobError.ioError("Invalid movie output filename '\(filename)'.")
        }

        var info = stat()
        if lstat(request.outputURL.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG else {
                throw RenderJobError.ioError("Choose a regular movie file. Folders and symbolic links cannot be replaced.")
            }
            if !request.overwrite { throw RenderJobError.targetCollision(request.outputURL) }
        } else if errno != ENOENT {
            throw RenderJobError.ioError("Cannot inspect movie destination: \(String(cString: strerror(errno)))")
        }
    }

    // An existence check followed by a regular rename can clobber a movie
    // created by another job between those two operations.
    static func publish(_ staged: URL, request: MovieExportRequest) throws {
        let flags = request.overwrite ? 0 : UInt32(RENAME_EXCL)
        guard renamex_np(staged.path, request.outputURL.path, flags) == 0 else {
            let code = errno
            if code == EEXIST { throw RenderJobError.targetCollision(request.outputURL) }
            throw RenderJobError.ioError("Cannot publish \(request.outputURL.lastPathComponent): \(String(cString: strerror(code)))")
        }
    }

    private static func encodeStream(
        count: Int, request: MovieExportRequest, cancellation: RenderCancellationToken,
        frame: (Int) throws -> Data
    ) throws -> MovieExportResult {
        guard !cancellation.isCancelled else { throw RenderJobError.cancelled }
        let rate = try request.frameRate ?? RationalRate(request.fps)
        let fm = FileManager.default
        let fileSystem = LocalFileSystem()
        let parentDir = request.outputURL.deletingLastPathComponent()

        if !fm.fileExists(atPath: parentDir.path) {
            do {
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            } catch {
                throw RenderJobError.ioError("Failed to create output directory '\(parentDir.path)': \(error.localizedDescription)")
            }
        }

        let (fileType, codecType, preservesAlpha) = try formatSpec(for: request.format)
        let rawStem = request.outputURL.deletingPathExtension().lastPathComponent
        let safeStem = rawStem.isEmpty ? "movie" : rawStem
        let tempName = ".\(safeStem).tmp.\(UUID().uuidString.lowercased()).\(request.format.fileExtension)"
        let tempURL = parentDir.appendingPathComponent(tempName, isDirectory: false)
        let avTempDir = fm.temporaryDirectory.appendingPathComponent(
            "macpoly-avwriter-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        try? fm.createDirectory(at: avTempDir, withIntermediateDirectories: true)

        var published = false
        defer {
            try? fm.removeItem(at: avTempDir)
            if !published {
                try? fm.removeItem(at: tempURL)
            }
            // Remove any AVFoundation safe-backup sibling (e.g. .<tempName>.sb-*) if created next to tempURL
            if let siblings = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: nil) {
                let sbPrefix = tempName + ".sb-"
                for sibling in siblings where sibling.lastPathComponent.hasPrefix(sbPrefix) {
                    try? fm.removeItem(at: sibling)
                }
            }
        }

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: tempURL, fileType: fileType)
        } catch {
            throw RenderJobError.ioError("Failed to initialize AVAssetWriter: \(error.localizedDescription)")
        }
        writer.directoryForTemporaryFiles = avTempDir
        writer.shouldOptimizeForNetworkUse = (request.format == .mp4H264 || request.format == .mp4HEVC)

        let videoSettings = buildVideoSettings(
            format: request.format,
            codec: codecType,
            width: request.width,
            height: request.height,
            fps: Int(rate.value.rounded()), transfer: request.transfer
        )
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: request.width,
            kCVPixelBufferHeightKey as String: request.height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        guard writer.canAdd(writerInput) else {
            throw RenderJobError.ioError("AVAssetWriter cannot add video input for \(request.format.displayName).")
        }
        writerInput.mediaTimeScale = CMTimeScale(rate.numerator)
        writer.movieTimeScale = CMTimeScale(rate.numerator)
        writer.add(writerInput)
        let tracks = try DeliveryTracks(request: request, rate: rate, count: count, writer: writer, video: writerInput)

        guard writer.startWriting() else {
            let reason = writer.error?.localizedDescription ?? "Unknown writer startup error"
            throw RenderJobError.ioError("AVAssetWriter failed to start writing: \(reason)")
        }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        try tracks.begin()

        let colorSpace = CGColorSpace(name: request.transfer == .rec709 ? CGColorSpace.itur_709 : CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        func time(_ index: Int) -> CMTime {
            CMTime(value: Int64(index) * Int64(rate.denominator), timescale: CMTimeScale(rate.numerator))
        }
        // AVAssetWriter interleaves asynchronously. Waiting on one input can
        // deadlock a second input needed by the muxer. Drain whichever is ready.
        var index = 0
        var soundIndex = tracks.audio == nil ? count : 0
        var deadline = ProcessInfo.processInfo.systemUptime + 30
        while index < count || soundIndex < count {
            guard !cancellation.isCancelled else { throw RenderJobError.cancelled }
            guard writer.status == .writing else {
                throw RenderJobError.ioError(writer.error?.localizedDescription ?? "Movie writer stopped.")
            }
            var advanced = false
            if index < count && writerInput.isReadyForMoreMediaData {
                try autoreleasepool {
                    let pngData = try frame(index)
                    let pixelBuffer = try decodePNGToPixelBuffer(
                        pngData: pngData,
                        width: request.width,
                        height: request.height,
                        preservesAlpha: preservesAlpha,
                        colorSpace: colorSpace,
                        pool: adaptor.pixelBufferPool,
                        frameIndex: index
                    )

                    let pts = time(index)
                    guard adaptor.append(pixelBuffer, withPresentationTime: pts) else {
                        let reason = writer.error?.localizedDescription ?? "Failed to append pixel buffer"
                        writer.cancelWriting()
                        throw RenderJobError.ioError("Video encoding failed appending frame \(index): \(reason)")
                    }
                }
                index += 1
                if index == count { writerInput.markAsFinished() }
                advanced = true
            }
            if soundIndex < count && tracks.audio?.isReadyForMoreMediaData == true {
                soundIndex += 1
                try tracks.addAudio(through: soundIndex)
                if soundIndex == count { tracks.finish() }
                advanced = true
            }
            if advanced { deadline = ProcessInfo.processInfo.systemUptime + 30 }
            else if ProcessInfo.processInfo.systemUptime > deadline {
                throw RenderJobError.ioError("Movie writer stalled at video frame \(index) and audio frame \(soundIndex).")
            } else { Thread.sleep(forTimeInterval: 0.002) }
        }
        let endTime = time(count)
        writer.endSession(atSourceTime: endTime)

        let finishSemaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            finishSemaphore.signal()
        }
        deadline = ProcessInfo.processInfo.systemUptime + 120
        while finishSemaphore.wait(timeout: .now() + .milliseconds(20)) == .timedOut {
            if cancellation.isCancelled { throw RenderJobError.cancelled }
            if ProcessInfo.processInfo.systemUptime > deadline { throw RenderJobError.ioError("Movie finalization timed out.") }
        }
        guard !cancellation.isCancelled else { throw RenderJobError.cancelled }

        guard writer.status == .completed else {
            let reason = writer.error?.localizedDescription ?? "AVAssetWriter finished with status \(writer.status.rawValue)"
            throw RenderJobError.ioError("Failed to finalize movie '\(request.outputURL.lastPathComponent)': \(reason)")
        }

        // Flush temp movie file before atomic replacement
        try fileSystem.fsync(at: tempURL)

        let (byteCount, sha256) = try computeFileSizeAndSHA256(at: tempURL)
        guard !cancellation.isCancelled else { throw RenderJobError.cancelled }
        try publish(tempURL, request: request)
        published = true
        let durationSeconds = Double(count) / rate.value

        return MovieExportResult(
            outputURL: request.outputURL,
            format: request.format,
            frameCount: count,
            durationSeconds: durationSeconds,
            bytes: byteCount,
            sha256: sha256
        )
    }

    // MARK: - Codec Configuration & Pixel Conversion

    private static func formatSpec(
        for format: MovieOutputFormat
    ) throws -> (fileType: AVFileType, codec: AVVideoCodecType, preservesAlpha: Bool) {
        switch format {
        case .mp4H264:
            return (.mp4, .h264, false)
        case .mp4HEVC:
            return (.mp4, .hevc, false)
        case .proRes422:
            return (.mov, .proRes422, false)
        case .proRes4444:
            return (.mov, .proRes4444, true)
        case .pngSequence:
            throw RenderJobError.ioError("MovieEncoder does not support pngSequence.")
        }
    }

    private static func buildVideoSettings(
        format: MovieOutputFormat,
        codec: AVVideoCodecType,
        width: Int,
        height: Int,
        fps: Int, transfer: MovieTransfer
    ) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: transfer == .rec709 ? AVVideoTransferFunction_ITU_R_709_2 : kCVImageBufferTransferFunction_sRGB as String,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]

        let pixelsPerSecond = Double(width) * Double(height) * Double(fps)
        switch format {
        case .mp4H264:
            let bitrate = max(1_000_000, min(80_000_000, Int((pixelsPerSecond * 0.35).rounded())))
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: max(1, fps)
            ] as [String: Any]

        case .mp4HEVC:
            let bitrate = max(800_000, min(60_000_000, Int((pixelsPerSecond * 0.22).rounded())))
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: max(1, fps)
            ] as [String: Any]

        case .proRes422, .proRes4444, .pngSequence:
            break
        }

        return settings
    }

    private static func decodePNGToPixelBuffer(
        pngData: Data,
        width: Int,
        height: Int,
        preservesAlpha: Bool,
        colorSpace: CGColorSpace,
        pool: CVPixelBufferPool?,
        frameIndex: Int
    ) throws -> CVPixelBuffer {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw RenderJobError.ioError("Failed to decode PNG frame \(frameIndex) for movie encoding.")
        }

        var bufferOut: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &bufferOut)
        } else {
            let attrs: [CFString: Any] = [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ]
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &bufferOut
            )
        }

        guard status == kCVReturnSuccess, let pixelBuffer = bufferOut else {
            throw RenderJobError.ioError("Failed to allocate CVPixelBuffer for frame \(frameIndex) (status \(status)).")
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw RenderJobError.ioError("Failed to map CVPixelBuffer memory for frame \(frameIndex).")
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let alphaInfo: CGImageAlphaInfo = preservesAlpha ? .premultipliedFirst : .noneSkipFirst
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | alphaInfo.rawValue

        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw RenderJobError.ioError("Failed to create CGContext for movie frame \(frameIndex).")
        }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if preservesAlpha {
            context.clear(rect)
        } else {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(rect)
        }
        context.interpolationQuality = .high
        context.draw(cgImage, in: rect)

        return pixelBuffer
    }

    private static func computeFileSizeAndSHA256(at url: URL) throws -> (bytes: Int64, sha256: String) {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw RenderJobError.ioError("Failed to open encoded movie '\(url.lastPathComponent)' for hashing: \(error.localizedDescription)")
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        var totalBytes: Int64 = 0
        let chunkSize = 1_048_576 // 1 MiB

        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: chunkSize)
            } catch {
                throw RenderJobError.ioError("Failed reading encoded movie '\(url.lastPathComponent)': \(error.localizedDescription)")
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            totalBytes += Int64(chunk.count)
        }

        let digest = hasher.finalize()
        let hex = digest.hexText
        return (totalBytes, hex)
    }
}
