import Foundation
import os
import simd
import PolyCore

// MARK: - HDRI Loader Errors & Decoded Buffer

public enum HDRILoaderError: Error, Sendable, Equatable, LocalizedError {
    case invalidHeader(String)
    case unsupportedFormat(String)
    case invalidDimensions(width: Int, height: Int)
    case truncatedData(String)
    case malformedRLE(String)

    public var errorDescription: String? {
        switch self {
        case .invalidHeader(let detail):
            return "Invalid Radiance HDR header: \(detail)"
        case .unsupportedFormat(let fmt):
            return "Unsupported Radiance HDR format: \(fmt)"
        case .invalidDimensions(let w, let h):
            return "Invalid HDRI dimensions \(w)x\(h) (must be within 1...\(HDRILoader.maxDimension))."
        case .truncatedData(let detail):
            return "Truncated Radiance HDR data: \(detail)"
        case .malformedRLE(let detail):
            return "Malformed Radiance HDR RLE stream: \(detail)"
        }
    }
}

/// Linear HDR equirectangular image buffer in both Float32 and GPU-ready Float16 RGBA.
public struct HDRIImageBuffer: Sendable {
    public let width: Int
    public let height: Int
    /// Linear RGBA Float32 pixels (top-left origin, row-major, count = `width * height * 4`).
    public let float32RGBA: [Float]
    /// Linear RGBA Float16 pixels (top-left origin, row-major, count = `width * height * 4`), clamped to finite half-float range.
    public let float16RGBA: [Float16]

    public init(width: Int, height: Int, float32RGBA: [Float], float16RGBA: [Float16]) {
        self.width = width
        self.height = height
        self.float32RGBA = float32RGBA
        self.float16RGBA = float16RGBA
    }

    public init(width: Int, height: Int, float32RGBA: [Float]) {
        self.width = width
        self.height = height
        self.float32RGBA = float32RGBA
        var half = [Float16](repeating: 0, count: float32RGBA.count)
        let maxHalf: Float = 65504.0
        for i in 0..<float32RGBA.count {
            let v = float32RGBA[i]
            let clamped = v.isFinite ? min(max(v, 0.0), maxHalf) : 0.0
            half[i] = Float16(clamped)
        }
        self.float16RGBA = half
    }

    public init(width: Int, height: Int, float16RGBA: [Float16]) {
        self.width = width
        self.height = height
        self.float16RGBA = float16RGBA
        var f32 = [Float](repeating: 0, count: float16RGBA.count)
        for i in 0..<float16RGBA.count {
            f32[i] = Float(float16RGBA[i])
        }
        self.float32RGBA = f32
    }
}

// MARK: - Pure Swift Radiance .hdr Decoder & Procedural HDRI Generator

public enum HDRILoader {
    public static let maxDimension: Int = 8192
    private static let maxHeaderBytes: Int = 65536
    private static let maxHeaderLines: Int = 256
    private static let maxHalfFloat: Float = 65504.0

    // MARK: - Radiance RGBE (.hdr) Decoder

    /// Pure Swift Radiance RGBE (`.hdr`) parser supporting standard adaptive RLE, old-style RLE,
    /// and uncompressed RGBE scanlines. Enforces `width <= 8192`, `height <= 8192`, and rejects
    /// malformed or overflowing headers cleanly.
    public static func decodeRadianceHDR(data: Data) throws -> HDRIImageBuffer {
        guard !data.isEmpty else {
            throw HDRILoaderError.invalidHeader("Empty input data.")
        }

        let bytes = [UInt8](data)
        var cursor = 0

        func readLine() throws -> String {
            let lineStart = cursor
            while cursor < bytes.count {
                if cursor - lineStart > 4096 || cursor > maxHeaderBytes {
                    throw HDRILoaderError.invalidHeader("Header exceeds maximum allowed size.")
                }
                let b = bytes[cursor]
                cursor += 1
                if b == 0x0A { // '\n'
                    var end = cursor - 1
                    if end > lineStart && bytes[end - 1] == 0x0D { // '\r'
                        end -= 1
                    }
                    guard let s = String(bytes: bytes[lineStart..<end], encoding: .ascii) else {
                        throw HDRILoaderError.invalidHeader("Non-ASCII bytes in header.")
                    }
                    return s
                }
            }
            throw HDRILoaderError.truncatedData("Unexpected EOF while reading header.")
        }

        // 1. Magic line: `#?RADIANCE` or `#?RGBE`
        let magic = try readLine()
        guard magic.hasPrefix("#?RADIANCE") || magic.hasPrefix("#?RGBE") else {
            throw HDRILoaderError.invalidHeader("Missing #?RADIANCE or #?RGBE signature.")
        }

        // 2. Key-value header lines until blank line
        var formatFound: String? = nil
        var lineCount = 0
        while true {
            lineCount += 1
            if lineCount > maxHeaderLines {
                throw HDRILoaderError.invalidHeader("Too many header lines.")
            }
            let line = try readLine()
            if line.isEmpty {
                break
            }
            if line.hasPrefix("#") {
                continue
            }
            if let eq = line.firstIndex(of: "=") {
                let key = line[..<eq].trimmingCharacters(in: .whitespaces).uppercased()
                let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if key == "FORMAT" {
                    formatFound = value
                }
            }
        }

        if let fmt = formatFound {
            guard fmt == "32-bit_rle_rgbe" else {
                throw HDRILoaderError.unsupportedFormat(fmt)
            }
        }

        // 3. Resolution string (standard `-Y <H> +X <W>`, also handles `+Y` and `-X` orientations)
        let resLine = try readLine()
        let tokens = resLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard tokens.count == 4 else {
            throw HDRILoaderError.invalidHeader("Malformed resolution line '\(resLine)'.")
        }

        let yAxis = String(tokens[0])
        let xAxis = String(tokens[2])
        guard (yAxis == "-Y" || yAxis == "+Y"), (xAxis == "+X" || xAxis == "-X") else {
            throw HDRILoaderError.unsupportedFormat("Unsupported axis orientation '\(yAxis) \(xAxis)'.")
        }
        guard let height = Int(tokens[1]), let width = Int(tokens[3]),
              height > 0, width > 0,
              height <= maxDimension, width <= maxDimension else {
            let parsedW = Int(tokens[3]) ?? -1
            let parsedH = Int(tokens[1]) ?? -1
            throw HDRILoaderError.invalidDimensions(width: parsedW, height: parsedH)
        }

        let (pixelCount, overflowPixels) = width.multipliedReportingOverflow(by: height)
        let (channelCount, overflowChannels) = pixelCount.multipliedReportingOverflow(by: 4)
        guard !overflowPixels, !overflowChannels else {
            throw HDRILoaderError.invalidDimensions(width: width, height: height)
        }

        let flipY = (yAxis == "+Y")
        let flipX = (xAxis == "-X")

        var float32RGBA = [Float](repeating: 0.0, count: channelCount)
        var float16RGBA = [Float16](repeating: 0, count: channelCount)
        var scanlineRGBE = [UInt8](repeating: 0, count: width * 4)

        // 4. Decode scanlines
        for y in 0..<height {
            try decodeScanline(bytes: bytes, cursor: &cursor, width: width, into: &scanlineRGBE)

            let dstY = flipY ? (height - 1 - y) : y
            let rowBase = dstY * width * 4

            for x in 0..<width {
                let src = x * 4
                let rByte = scanlineRGBE[src]
                let gByte = scanlineRGBE[src + 1]
                let bByte = scanlineRGBE[src + 2]
                let eByte = scanlineRGBE[src + 3]

                let r: Float
                let g: Float
                let b: Float
                if eByte == 0 {
                    r = 0.0
                    g = 0.0
                    b = 0.0
                } else {
                    let scale = scalbn(Float(1.0), Int(eByte) - 136)
                    r = Float(rByte) * scale
                    g = Float(gByte) * scale
                    b = Float(bByte) * scale
                }

                let dstX = flipX ? (width - 1 - x) : x
                let dst = rowBase + dstX * 4
                float32RGBA[dst] = r
                float32RGBA[dst + 1] = g
                float32RGBA[dst + 2] = b
                float32RGBA[dst + 3] = 1.0

                float16RGBA[dst] = Float16(min(max(r, 0.0), maxHalfFloat))
                float16RGBA[dst + 1] = Float16(min(max(g, 0.0), maxHalfFloat))
                float16RGBA[dst + 2] = Float16(min(max(b, 0.0), maxHalfFloat))
                float16RGBA[dst + 3] = Float16(1.0)
            }
        }

        return HDRIImageBuffer(width: width, height: height, float32RGBA: float32RGBA, float16RGBA: float16RGBA)
    }

    private static func decodeScanline(
        bytes: [UInt8],
        cursor: inout Int,
        width: Int,
        into scanline: inout [UInt8]
    ) throws {
        guard cursor + 4 <= bytes.count else {
            throw HDRILoaderError.truncatedData("Not enough bytes for scanline header.")
        }

        let b0 = bytes[cursor]
        let b1 = bytes[cursor + 1]
        let b2 = bytes[cursor + 2]
        let b3 = bytes[cursor + 3]

        // New-style adaptive RLE scanline (valid for 8 <= width <= 32767)
        if width >= 8 && width <= 0x7FFF && b0 == 2 && b1 == 2 && (b2 & 0x80) == 0 {
            let encodedWidth = (Int(b2) << 8) | Int(b3)
            guard encodedWidth == width else {
                throw HDRILoaderError.malformedRLE("Scanline RLE width \(encodedWidth) does not match image width \(width).")
            }
            cursor += 4

            // Four separate planar channel runs: R (0), G (1), B (2), E (3)
            for channel in 0..<4 {
                var x = 0
                while x < width {
                    guard cursor < bytes.count else {
                        throw HDRILoaderError.truncatedData("Unexpected EOF inside RLE channel \(channel).")
                    }
                    let code = bytes[cursor]
                    cursor += 1
                    if code == 0 {
                        throw HDRILoaderError.malformedRLE("Zero RLE control byte in channel \(channel).")
                    }
                    if code > 128 {
                        let runLen = Int(code) - 128
                        guard x + runLen <= width else {
                            throw HDRILoaderError.malformedRLE("RLE run overflows scanline width (\(x + runLen) > \(width)).")
                        }
                        guard cursor < bytes.count else {
                            throw HDRILoaderError.truncatedData("Missing RLE run value byte.")
                        }
                        let val = bytes[cursor]
                        cursor += 1
                        for k in 0..<runLen {
                            scanline[(x + k) * 4 + channel] = val
                        }
                        x += runLen
                    } else {
                        let litLen = Int(code)
                        guard x + litLen <= width else {
                            throw HDRILoaderError.malformedRLE("RLE literal run overflows scanline width (\(x + litLen) > \(width)).")
                        }
                        guard cursor + litLen <= bytes.count else {
                            throw HDRILoaderError.truncatedData("Truncated RLE literal run.")
                        }
                        for k in 0..<litLen {
                            scanline[(x + k) * 4 + channel] = bytes[cursor + k]
                        }
                        cursor += litLen
                        x += litLen
                    }
                }
            }
            return
        }

        // Uncompressed or old-style RLE scanline
        var x = 0
        var rshift = 0
        while x < width {
            guard cursor + 4 <= bytes.count else {
                throw HDRILoaderError.truncatedData("Truncated uncompressed RGBE scanline at pixel \(x).")
            }
            let r = bytes[cursor]
            let g = bytes[cursor + 1]
            let b = bytes[cursor + 2]
            let e = bytes[cursor + 3]
            cursor += 4

            if r == 1 && g == 1 && b == 1 {
                guard x > 0, rshift < 24 else {
                    throw HDRILoaderError.malformedRLE("Invalid old-style RLE marker at pixel \(x).")
                }
                let runLen = Int(e) << rshift
                guard runLen > 0, x + runLen <= width else {
                    throw HDRILoaderError.malformedRLE("Old-style RLE run overflows scanline width.")
                }
                let prevBase = (x - 1) * 4
                let pr = scanline[prevBase]
                let pg = scanline[prevBase + 1]
                let pb = scanline[prevBase + 2]
                let pe = scanline[prevBase + 3]
                for k in 0..<runLen {
                    let dst = (x + k) * 4
                    scanline[dst] = pr
                    scanline[dst + 1] = pg
                    scanline[dst + 2] = pb
                    scanline[dst + 3] = pe
                }
                x += runLen
                rshift += 8
            } else {
                let dst = x * 4
                scanline[dst] = r
                scanline[dst + 1] = g
                scanline[dst + 2] = b
                scanline[dst + 3] = e
                x += 1
                rshift = 0
            }
        }
    }

    // MARK: - Radiance RGBE (.hdr) Encoder (for Testing & Authoring)

    /// Encodes a linear Float32 RGBA image into valid Radiance RGBE `.hdr` bytes (adaptive RLE or uncompressed).
    public static func encodeRadianceHDR(
        width: Int,
        height: Int,
        float32RGBA: [Float],
        useRLE: Bool = true
    ) throws -> Data {
        guard width > 0, height > 0, width <= maxDimension, height <= maxDimension else {
            throw HDRILoaderError.invalidDimensions(width: width, height: height)
        }
        guard float32RGBA.count == width * height * 4 else {
            throw HDRILoaderError.truncatedData("Float32 RGBA buffer size does not match \(width)x\(height).")
        }

        var out = Data()
        let header = "#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(height) +X \(width)\n"
        out.append(contentsOf: header.utf8)

        let canUseAdaptiveRLE = useRLE && width >= 8 && width <= 0x7FFF
        var rowR = [UInt8](repeating: 0, count: width)
        var rowG = [UInt8](repeating: 0, count: width)
        var rowB = [UInt8](repeating: 0, count: width)
        var rowE = [UInt8](repeating: 0, count: width)

        for y in 0..<height {
            let rowBase = y * width * 4
            for x in 0..<width {
                let idx = rowBase + x * 4
                let (r, g, b, e) = floatToRGBE(
                    r: max(0.0, float32RGBA[idx]),
                    g: max(0.0, float32RGBA[idx + 1]),
                    b: max(0.0, float32RGBA[idx + 2])
                )
                rowR[x] = r
                rowG[x] = g
                rowB[x] = b
                rowE[x] = e
            }

            if canUseAdaptiveRLE {
                out.append(2)
                out.append(2)
                out.append(UInt8((width >> 8) & 0xFF))
                out.append(UInt8(width & 0xFF))
                encodeRLEChannel(rowR, into: &out)
                encodeRLEChannel(rowG, into: &out)
                encodeRLEChannel(rowB, into: &out)
                encodeRLEChannel(rowE, into: &out)
            } else {
                for x in 0..<width {
                    out.append(rowR[x])
                    out.append(rowG[x])
                    out.append(rowB[x])
                    out.append(rowE[x])
                }
            }
        }

        return out
    }

    private static func floatToRGBE(r: Float, g: Float, b: Float) -> (UInt8, UInt8, UInt8, UInt8) {
        let v = max(r, max(g, b))
        if !v.isFinite || v < 1e-32 {
            return (0, 0, 0, 0)
        }
        var exp: Int32 = 0
        let mantissa = frexpf(v, &exp)
        let scale = mantissa * 256.0 / v
        let rb = UInt8(min(255, max(0, Int((r * scale).rounded(.down)))))
        let gb = UInt8(min(255, max(0, Int((g * scale).rounded(.down)))))
        let bb = UInt8(min(255, max(0, Int((b * scale).rounded(.down)))))
        let eb = UInt8(min(255, max(0, Int(exp) + 128)))
        return (rb, gb, bb, eb)
    }

    private static func encodeRLEChannel(_ channel: [UInt8], into out: inout Data) {
        let n = channel.count
        var i = 0
        while i < n {
            // Count identical run starting at i
            var runLen = 1
            while i + runLen < n && runLen < 127 && channel[i + runLen] == channel[i] {
                runLen += 1
            }
            if runLen >= 4 {
                out.append(UInt8(128 + runLen))
                out.append(channel[i])
                i += runLen
            } else {
                // Collect literal run up to 128 bytes until a run of >= 4 identical bytes begins
                let litStart = i
                var litLen = 0
                while i < n && litLen < 128 {
                    var aheadRun = 1
                    while i + aheadRun < n && aheadRun < 4 && channel[i + aheadRun] == channel[i] {
                        aheadRun += 1
                    }
                    if aheadRun >= 4 && litLen > 0 {
                        break
                    }
                    i += 1
                    litLen += 1
                }
                out.append(UInt8(litLen))
                out.append(contentsOf: channel[litStart..<(litStart + litLen)])
            }
        }
    }

    // MARK: - Procedural Equirectangular HDRI Domes

    private struct RowWriteHandles: @unchecked Sendable {
        let f32: UnsafeMutablePointer<Float>
        let f16: UnsafeMutablePointer<Float16>
    }

    private struct HDRICacheKey: Hashable, Sendable {
        let preset: EnvironmentPreset
        let width: Int
        let height: Int
    }

    private struct HDRICacheState: Sendable {
        var entries: [HDRICacheKey: HDRIImageBuffer] = [:]
        var order: [HDRICacheKey] = []
    }

    /// Process-wide 8-entry LRU cache for procedural equirectangular HDRI domes.
    /// Avoids regenerating identical 1024×512 float16/float32 domes across frames, AOV passes, and renders.
    private static let proceduralHDRICache = OSAllocatedUnfairLock(initialState: HDRICacheState())

    /// Generates a rich procedural linear HDR equirectangular dome (`256×128` or `1024×512` FP16 + FP32 RGBA).
    /// V9.6 Apple Silicon Optimization: process-wide 8-entry LRU cache + precomputed azimuthal trig LUTs
    /// and multi-core scanline generation via `DispatchQueue.concurrentPerform`.
    public static func generateProceduralHDRI(
        preset: EnvironmentPreset,
        width: Int = 256,
        height: Int = 128
    ) -> HDRIImageBuffer {
        let w = max(16, min(width, maxDimension))
        let h = max(8, min(height, maxDimension))
        let effectivePreset: EnvironmentPreset = (preset == .transparent) ? .studio : preset
        let cacheKey = HDRICacheKey(preset: effectivePreset, width: w, height: h)
        if let cached = proceduralHDRICache.withLock({ state -> HDRIImageBuffer? in
            guard let hit = state.entries[cacheKey] else { return nil }
            if let idx = state.order.firstIndex(of: cacheKey), idx != state.order.count - 1 {
                state.order.remove(at: idx)
                state.order.append(cacheKey)
            }
            return hit
        }) {
            return cached
        }

        let total = w * h * 4
        var float32 = [Float](repeating: 0.0, count: total)
        var float16 = [Float16](repeating: 0, count: total)

        var cosPhi = [Float](repeating: 0, count: w)
        var sinPhi = [Float](repeating: 0, count: w)
        let invW = 1.0 / Float(w)
        let invH = 1.0 / Float(h)
        let twoPi: Float = 2.0 * Float.pi
        for px in 0..<w {
            let u = (Float(px) + 0.5) * invW
            let phi = (u - 0.5) * twoPi
            cosPhi[px] = cos(phi)
            sinPhi[px] = sin(phi)
        }

        let cosPhiRO = cosPhi
        let sinPhiRO = sinPhi
        let halfMax = maxHalfFloat
        float32.withUnsafeMutableBufferPointer { f32Buf in
            float16.withUnsafeMutableBufferPointer { f16Buf in
                guard let p32 = f32Buf.baseAddress, let p16 = f16Buf.baseAddress else { return }
                let handles = RowWriteHandles(f32: p32, f16: p16)
                DispatchQueue.concurrentPerform(iterations: h) { py in
                    let v = (Float(py) + 0.5) * invH
                    let theta = v * Float.pi
                    let sinT = sin(theta)
                    let cosT = cos(theta)
                    let rowBase = py * w * 4
                    for px in 0..<w {
                        let dir = SIMD3<Float>(sinT * cosPhiRO[px], cosT, sinT * sinPhiRO[px])
                        let rgb = evaluateProceduralDome(preset: effectivePreset, dir: dir)
                        let idx = rowBase + px * 4
                        let r = max(0.0, rgb.x)
                        let g = max(0.0, rgb.y)
                        let b = max(0.0, rgb.z)

                        handles.f32[idx] = r
                        handles.f32[idx + 1] = g
                        handles.f32[idx + 2] = b
                        handles.f32[idx + 3] = 1.0

                        handles.f16[idx] = Float16(min(r, halfMax))
                        handles.f16[idx + 1] = Float16(min(g, halfMax))
                        handles.f16[idx + 2] = Float16(min(b, halfMax))
                        handles.f16[idx + 3] = Float16(1.0)
                    }
                }
            }
        }

        let result = HDRIImageBuffer(width: w, height: h, float32RGBA: float32, float16RGBA: float16)
        proceduralHDRICache.withLock { state in
            if state.entries[cacheKey] == nil {
                state.order.append(cacheKey)
                while state.order.count > 8 {
                    let evicted = state.order.removeFirst()
                    state.entries.removeValue(forKey: evicted)
                }
            }
            state.entries[cacheKey] = result
        }
        return result
    }

    /// A calculated clear sky as an equirectangular picture, with the disc of the sun in it.
    public static func sky(_ sky: SunSky, width w: Int = 1024, height h: Int = 512, showsSun: Bool = true) -> HDRIImageBuffer {
        let light = ScatteredSky(sky)
        var float32 = [Float](repeating: 1, count: w * h * 4)
        var float16 = [Float16](repeating: 1, count: w * h * 4)
        let turns = (0..<w).map { px -> SIMD2<Double> in
            let phi = ((Double(px) + 0.5) / Double(w) - 0.5) * 2 * .pi
            return SIMD2(cos(phi), sin(phi))
        }
        float32.withUnsafeMutableBufferPointer { f32 in
            float16.withUnsafeMutableBufferPointer { f16 in
                guard let p32 = f32.baseAddress, let p16 = f16.baseAddress else { return }
                let handles = RowWriteHandles(f32: p32, f16: p16)
                DispatchQueue.concurrentPerform(iterations: h) { py in
                    let theta = (Double(py) + 0.5) / Double(h) * .pi, flat = sin(theta), up = cos(theta)
                    for px in 0..<w {
                        let way = SIMD3(flat * turns[px].x, up, flat * turns[px].y), color = showsSun ? light.colorWithSun(way) : light.color(way)
                        for channel in 0..<3 {
                            let value = Float(max(0, color[channel]))
                            handles.f32[(py * w + px) * 4 + channel] = value
                            handles.f16[(py * w + px) * 4 + channel] = Float16(min(value, maxHalfFloat))
                        }
                    }
                }
            }
        }
        return HDRIImageBuffer(width: w, height: h, float32RGBA: float32, float16RGBA: float16)
    }

    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / max(edge1 - edge0, 1e-6), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    private static func softboxPanel(
        dir: SIMD3<Float>,
        centerDir: SIMD3<Float>,
        upHint: SIMD3<Float>,
        halfWidth: Float,
        halfHeight: Float,
        edgeSoftness: Float
    ) -> Float {
        let c = simd_normalize(centerDir)
        let d = simd_dot(dir, c)
        guard d > 0.05 else { return 0.0 }
        let right = simd_normalize(simd_cross(upHint, c))
        let up = simd_cross(c, right)
        // Project ray onto tangent plane at centerDir
        let u = simd_dot(dir, right) / d
        let v = simd_dot(dir, up) / d
        let sx = 1.0 - smoothstep(halfWidth - edgeSoftness, halfWidth + edgeSoftness, abs(u))
        let sy = 1.0 - smoothstep(halfHeight - edgeSoftness, halfHeight + edgeSoftness, abs(v))
        return sx * sy
    }

    /// One direction of a built-in sky, without rotation.
    static func dome(_ preset: EnvironmentPreset, _ direction: SIMD3<Float>) -> SIMD3<Float> {
        simd_max(evaluateProceduralDome(preset: preset, dir: simd_normalize(direction)), .zero)
    }

    private static func evaluateProceduralDome(preset: EnvironmentPreset, dir: SIMD3<Float>) -> SIMD3<Float> {
        let y = dir.y

        switch preset {
        case .studio, .transparent:
            // Neutral cyclorama backdrop with floor bounce + overhead softbox + warm fill + cool rim
            let floorCol = SIMD3<Float>(0.18, 0.185, 0.195)
            let horizonCol = SIMD3<Float>(0.38, 0.40, 0.43)
            let ceilCol = SIMD3<Float>(0.24, 0.26, 0.30)

            var col: SIMD3<Float>
            if y >= 0.0 {
                col = simd_mix(horizonCol, ceilCol, SIMD3<Float>(repeating: smoothstep(0.0, 0.75, y)))
            } else {
                col = simd_mix(horizonCol, floorCol, SIMD3<Float>(repeating: smoothstep(0.0, 0.45, -y)))
            }

            // Overhead rectangular softbox
            let overhead = softboxPanel(
                dir: dir,
                centerDir: SIMD3<Float>(0.12, 0.94, 0.32),
                upHint: SIMD3<Float>(0.0, 0.0, 1.0),
                halfWidth: 0.45,
                halfHeight: 0.32,
                edgeSoftness: 0.08
            )
            col += SIMD3<Float>(5.8, 5.7, 5.5) * overhead

            // Warm key/fill softbox (front-right)
            let warmFill = softboxPanel(
                dir: dir,
                centerDir: SIMD3<Float>(0.76, 0.36, 0.54),
                upHint: SIMD3<Float>(0.0, 1.0, 0.0),
                halfWidth: 0.38,
                halfHeight: 0.48,
                edgeSoftness: 0.10
            )
            col += SIMD3<Float>(4.0, 3.55, 2.95) * warmFill

            // Cool rim strip (back-left)
            let coolRim = softboxPanel(
                dir: dir,
                centerDir: SIMD3<Float>(-0.78, 0.40, -0.48),
                upHint: SIMD3<Float>(0.0, 1.0, 0.0),
                halfWidth: 0.22,
                halfHeight: 0.58,
                edgeSoftness: 0.07
            )
            col += SIMD3<Float>(3.2, 3.9, 4.8) * coolRim

            // Subtle neutral floor bounce reflection band
            let bounce = smoothstep(-0.55, -0.05, y) * (1.0 - smoothstep(-0.05, 0.08, y))
            col += SIMD3<Float>(0.16, 0.16, 0.17) * bounce
            return col

        case .daylight:
            // Preetham/Rayleigh physical blue sky + bright sun disc + Mie aura + warm ground bounce
            let sunDir = simd_normalize(SIMD3<Float>(0.44, 0.62, 0.65))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)

            let zenith = SIMD3<Float>(0.16, 0.42, 0.96)
            let horizon = SIMD3<Float>(0.76, 0.88, 1.04)
            let groundNear = SIMD3<Float>(0.36, 0.30, 0.22)
            let groundNadir = SIMD3<Float>(0.18, 0.15, 0.11)

            var col: SIMD3<Float>
            if y >= 0.0 {
                let rayleighT = pow(1.0 - min(y, 1.0), 2.2)
                col = simd_mix(zenith, horizon, SIMD3<Float>(repeating: rayleighT))
                // Mie forward-scattering solar glow
                let mieWide = pow(cosSun, 6.0) * 0.45
                let mieTight = pow(cosSun, 64.0) * 2.4
                col += SIMD3<Float>(1.0, 0.93, 0.80) * (mieWide + mieTight)
                // Crisp solar disc
                let sunDisc = smoothstep(0.9965, 0.9992, cosSun)
                col += SIMD3<Float>(24.0, 21.5, 17.5) * sunDisc
            } else {
                let gT = smoothstep(0.0, 0.65, -y)
                col = simd_mix(groundNear, groundNadir, SIMD3<Float>(repeating: gT))
                // Subtle sunlit ground bounce toward sun azimuth
                let sunAz = simd_normalize(SIMD3<Float>(sunDir.x, 0.0, sunDir.z))
                let dirAz = simd_normalize(SIMD3<Float>(dir.x, 0.0, dir.z) + SIMD3<Float>(1e-5, 0, 0))
                let bounce = max(simd_dot(dirAz, sunAz), 0.0) * (1.0 - gT)
                col += SIMD3<Float>(0.18, 0.14, 0.09) * bounce
            }
            return col

        case .sunset:
            // Golden-hour horizon gradient + low warm sun + deep indigo zenith
            let sunDir = simd_normalize(SIMD3<Float>(0.72, 0.14, 0.68))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)

            let indigoZenith = SIMD3<Float>(0.05, 0.07, 0.24)
            let duskViolet = SIMD3<Float>(0.42, 0.19, 0.34)
            let goldenHorizon = SIMD3<Float>(1.42, 0.56, 0.18)
            let warmEarth = SIMD3<Float>(0.20, 0.11, 0.08)
            let darkNadir = SIMD3<Float>(0.07, 0.05, 0.06)

            var col: SIMD3<Float>
            if y >= 0.0 {
                let tLow = smoothstep(0.0, 0.28, y)
                let tHigh = smoothstep(0.22, 0.85, y)
                let lower = simd_mix(goldenHorizon, duskViolet, SIMD3<Float>(repeating: tLow))
                col = simd_mix(lower, indigoZenith, SIMD3<Float>(repeating: tHigh))

                // Warm golden sun aura + low sun disc
                let glow = pow(cosSun, 5.0) * 0.95 + pow(cosSun, 42.0) * 3.2
                col += SIMD3<Float>(1.4, 0.68, 0.22) * glow
                let sunDisc = smoothstep(0.9945, 0.9988, cosSun)
                col += SIMD3<Float>(20.0, 10.5, 3.2) * sunDisc
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                col = simd_mix(warmEarth, darkNadir, SIMD3<Float>(repeating: gT))
                let horizonGlow = pow(cosSun, 4.0) * (1.0 - gT) * 0.45
                col += SIMD3<Float>(0.9, 0.38, 0.12) * horizonGlow
            }
            return col

        case .courtyard:
            // Architectural daylight sky opening overhead + warm sunlit travertine stone walls + cool shaded alcove + sky archways
            let sunDir = simd_normalize(SIMD3<Float>(0.52, 0.72, 0.46))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)

            let openSky = simd_mix(
                SIMD3<Float>(0.58, 0.78, 1.08),
                SIMD3<Float>(0.24, 0.50, 0.94),
                SIMD3<Float>(repeating: smoothstep(0.32, 0.95, max(y, 0.0)))
            ) + SIMD3<Float>(12.0, 11.0, 9.2) * smoothstep(0.994, 0.999, cosSun) + SIMD3<Float>(0.9, 0.85, 0.75) * pow(cosSun, 12.0) * 0.65

            // Courtyard wall height profile with architectural sky openings (archways/windows)
            let az = atan2(dir.z, dir.x)
            let openingWave = cos(az * 2.0 + 0.5)
            let wallTopY: Float = (openingWave > 0.55) ? 0.18 : 0.42
            let skyBlend = smoothstep(wallTopY - 0.04, wallTopY + 0.04, y)

            // Warm sunlit stone on one side, cool shaded stone on opposite side
            let wallLit = 0.5 + 0.5 * simd_dot(simd_normalize(SIMD3<Float>(dir.x, 0.0, dir.z) + SIMD3<Float>(1e-5, 0, 0)), simd_normalize(SIMD3<Float>(-sunDir.x, 0.0, -sunDir.z)))
            let shadedStone = SIMD3<Float>(0.26, 0.25, 0.26)
            let sunlitStone = SIMD3<Float>(1.15, 0.90, 0.62)
            let stoneWall = simd_mix(shadedStone, sunlitStone, SIMD3<Float>(repeating: smoothstep(0.15, 0.85, wallLit)))

            // Architectural window sky cutouts in mid-wall
            let windowMask = smoothstep(0.65, 0.82, cos(az * 4.0)) * smoothstep(0.05, 0.10, y) * (1.0 - smoothstep(0.28, 0.33, y))
            let wallOrWindow = simd_mix(stoneWall, openSky * 1.1, SIMD3<Float>(repeating: windowMask))

            if y >= 0.0 {
                return simd_mix(wallOrWindow, openSky, SIMD3<Float>(repeating: skyBlend))
            } else {
                let floorNear = SIMD3<Float>(0.38, 0.31, 0.23)
                let floorFar = SIMD3<Float>(0.22, 0.18, 0.14)
                return simd_mix(floorNear, floorFar, SIMD3<Float>(repeating: smoothstep(0.0, 0.65, -y)))
            }

        case .keyFillRim:
            // Dramatic high-contrast 3-point studio cyclorama
            var col = SIMD3<Float>(0.045, 0.048, 0.058)
            if y < 0.0 {
                col = simd_mix(SIMD3<Float>(0.09, 0.09, 0.10), SIMD3<Float>(0.03, 0.03, 0.035), SIMD3<Float>(repeating: smoothstep(0.0, 0.6, -y)))
            }

            // High-intensity warm key softbox
            let key = softboxPanel(
                dir: dir,
                centerDir: SIMD3<Float>(-0.52, 0.66, 0.54),
                upHint: SIMD3<Float>(0.0, 1.0, 0.0),
                halfWidth: 0.30,
                halfHeight: 0.36,
                edgeSoftness: 0.06
            )
            col += SIMD3<Float>(9.5, 8.9, 8.1) * key

            // Subtle cool-blue fill panel
            let fill = softboxPanel(
                dir: dir,
                centerDir: SIMD3<Float>(0.78, 0.26, 0.56),
                upHint: SIMD3<Float>(0.0, 1.0, 0.0),
                halfWidth: 0.42,
                halfHeight: 0.45,
                edgeSoftness: 0.12
            )
            col += SIMD3<Float>(1.45, 1.95, 2.85) * fill

            // Sharp crisp back rim strip
            let rim = softboxPanel(
                dir: dir,
                centerDir: SIMD3<Float>(0.14, 0.44, -0.88),
                upHint: SIMD3<Float>(0.0, 1.0, 0.0),
                halfWidth: 0.55,
                halfHeight: 0.14,
                edgeSoftness: 0.04
            )
            col += SIMD3<Float>(8.0, 8.4, 9.2) * rim
            return col

        case .auroraNight:
            // V4.5 Arctic Aurora Borealis & Crisp Pinpoint Starfield Night Sky HDRI Dome
            let az = atan2(dir.z, dir.x)
            let moonDir = simd_normalize(SIMD3<Float>(-0.52, 0.48, -0.70))
            let cosMoon = max(simd_dot(dir, moonDir), 0.0)

            if y >= 0.0 {
                // Deep Arctic midnight zenith -> dark indigo horizon gradient
                let zenith = SIMD3<Float>(0.003, 0.007, 0.022)
                let horizon = SIMD3<Float>(0.012, 0.028, 0.058)
                var col = simd_mix(horizon, zenith, SIMD3<Float>(repeating: smoothstep(0.0, 0.55, y)))

                // Primary Luminous Emerald-to-Violet Aurora Borealis Curtain Ribbon sweeping across northern horizon
                let el1 = 0.095 + 0.055 * sin(az * 2.0 + 0.55) + 0.032 * cos(az * 5.0 - 0.75)
                let dy1 = y - el1
                let env1 = smoothstep(-0.028, 0.012, dy1) * exp(-max(dy1, 0.0) * 6.5)
                // Sharp vertical magnetic-field curtain rays
                let rays1: Float = 0.35 + 0.65 * pow(max(0.0, 0.5 + 0.5 * sin(az * 26.0 + sin(az * 7.0) * 2.4)), 1.6)
                let altColor1 = simd_mix(
                    SIMD3<Float>(0.04, 1.55, 0.62),
                    SIMD3<Float>(0.68, 0.14, 1.35),
                    SIMD3<Float>(repeating: smoothstep(0.04, 0.22, dy1))
                )
                col += altColor1 * (env1 * rays1 * 2.8)

                // Secondary High-Altitude Electric Cyan-to-Magenta Aurora Ribbon
                let el2 = 0.23 + 0.065 * cos(az * 3.0 - 1.15) + 0.035 * sin(az * 6.0 + 0.4)
                let dy2 = y - el2
                let env2 = smoothstep(-0.025, 0.014, dy2) * exp(-max(dy2, 0.0) * 5.5)
                let rays2: Float = 0.30 + 0.70 * pow(max(0.0, 0.5 + 0.5 * cos(az * 31.0 + sin(az * 9.0) * 2.0)), 1.8)
                let altColor2 = simd_mix(
                    SIMD3<Float>(0.04, 1.10, 0.96),
                    SIMD3<Float>(0.92, 0.15, 0.78),
                    SIMD3<Float>(repeating: smoothstep(0.03, 0.20, dy2))
                )
                col += altColor2 * (env2 * rays2 * 2.1)

                // Soft Arctic Moonlight Aura + Crisp Lunar Disc
                col += SIMD3<Float>(0.16, 0.24, 0.40) * pow(cosMoon, 10.0) * 0.45
                col += SIMD3<Float>(4.5, 5.0, 6.0) * smoothstep(0.9965, 0.9992, cosMoon)

                // V5.8 Crisp Multi-Layer Gaussian Pinpoint Starfield (1024x512 anti-aliased stars, no square texels!)
                let elev = asin(min(max(y, 0.0), 1.0))
                let gridAz1 = floor((az + Float.pi) * 140.0)
                let gridEl1 = floor(elev * 140.0)
                let cellHash1 = sin(gridAz1 * 127.1 + gridEl1 * 311.7) * 43758.5453
                let starSeed1 = cellHash1 - floor(cellHash1)
                if starSeed1 > 0.968 && y > 0.020 {
                    let fAz = ((az + Float.pi) * 140.0) - gridAz1 - 0.5
                    let fEl = (elev * 140.0) - gridEl1 - 0.5
                    let dist2 = fAz * fAz + fEl * fEl
                    let pinpoint = exp(-dist2 * 56.0)
                    let mag = pow((starSeed1 - 0.968) / 0.032, 1.8)
                    let tintHash = sin(gridAz1 * 269.5 + gridEl1 * 183.3) * 19531.17
                    let tint = tintHash - floor(tintHash)
                    let starColor = simd_mix(
                        SIMD3<Float>(0.72, 0.86, 1.0),
                        SIMD3<Float>(1.0, 0.92, 0.74),
                        SIMD3<Float>(repeating: tint)
                    )
                    col += starColor * (pinpoint * (0.95 + mag * 4.8))
                }
                let gridAz2 = floor((az + Float.pi) * 235.0)
                let gridEl2 = floor(elev * 235.0)
                let cellHash2 = sin(gridAz2 * 211.3 + gridEl2 * 419.9) * 31947.271
                let starSeed2 = cellHash2 - floor(cellHash2)
                if starSeed2 > 0.980 && y > 0.030 {
                    let fAz2 = ((az + Float.pi) * 235.0) - gridAz2 - 0.5
                    let fEl2 = (elev * 235.0) - gridEl2 - 0.5
                    let pinpoint2 = exp(-(fAz2 * fAz2 + fEl2 * fEl2) * 64.0)
                    col += SIMD3<Float>(0.80, 0.88, 1.0) * (pinpoint2 * 0.75)
                }
                return col
            } else {
                // Deep dark nocturnal arctic fjord below horizon
                let gT = smoothstep(0.0, 0.55, -y)
                let snowHorizon = SIMD3<Float>(0.010, 0.026, 0.042)
                let abyssNadir = SIMD3<Float>(0.003, 0.008, 0.016)
                return simd_mix(snowHorizon, abyssNadir, SIMD3<Float>(repeating: gT))
            }

        case .cosmicNebula:
            // V5.8 Ultra-Crisp Deep-Space Hubble Cosmic Nebula & Milky Way Starfield HDRI Dome (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let galDist = abs(dir.y * 0.82 - dir.x * 0.42 + dir.z * 0.38)
            let galBand = exp(-galDist * galDist * 7.5)
            let n1 = 0.5 + 0.5 * sin(dir.x * 5.2 + dir.y * 4.1 - dir.z * 3.7 + sin(dir.z * 8.3 + dir.y * 6.1) * 1.4)
            let n2 = 0.5 + 0.5 * cos(dir.x * 9.4 - dir.y * 7.6 + dir.z * 6.8 + cos(dir.x * 11.2 - dir.z * 9.5) * 1.1)
            let n3 = 0.5 + 0.5 * sin((dir.x + dir.z) * 14.5 - dir.y * 12.0)
            let cloud = pow(max(0.0, n1 * 0.55 + n2 * 0.30 + n3 * 0.15), 1.65)
            let dustLane = 1.0 - 0.58 * exp(-galDist * galDist * 42.0) * smoothstep(0.35, 0.75, n3)
            var col = SIMD3<Float>(0.003, 0.004, 0.012)
            let magentaCloud = SIMD3<Float>(1.45, 0.16, 0.62) * (galBand * cloud * 1.75 * dustLane)
            let amberCore    = SIMD3<Float>(1.85, 0.92, 0.24) * (exp(-galDist * galDist * 22.0) * pow(n2, 2.0) * 1.55 * dustLane)
            let sapphireHalo = SIMD3<Float>(0.12, 0.52, 1.65) * (exp(-galDist * galDist * 3.8) * (1.0 - n1 * 0.45) * 0.90)
            col += magentaCloud + amberCore + sapphireHalo
            let elev = asin(min(max(dir.y, -1.0), 1.0))
            let gridAz = floor((az + Float.pi) * 150.0)
            let gridEl = floor((elev + Float.pi * 0.5) * 150.0)
            let cellHash = sin(gridAz * 127.1 + gridEl * 311.7) * 43758.5453
            let starSeed = cellHash - floor(cellHash)
            if starSeed > 0.966 {
                let fAz = ((az + Float.pi) * 150.0) - gridAz - 0.5
                let fEl = ((elev + Float.pi * 0.5) * 150.0) - gridEl - 0.5
                let pinpoint = exp(-(fAz * fAz + fEl * fEl) * 58.0)
                let mag = pow((starSeed - 0.966) / 0.034, 1.7)
                let tintHash = sin(gridAz * 269.5 + gridEl * 183.3) * 19531.17
                let tint = tintHash - floor(tintHash)
                let starCol = simd_mix(
                    SIMD3<Float>(0.68, 0.84, 1.0),
                    SIMD3<Float>(1.0, 0.88, 0.65),
                    SIMD3<Float>(repeating: tint)
                )
                col += starCol * (pinpoint * (0.95 + mag * 5.2))
            }
            let gridAz2 = floor((az + Float.pi) * 255.0)
            let gridEl2 = floor((elev + Float.pi * 0.5) * 255.0)
            let cellHash2 = sin(gridAz2 * 193.7 + gridEl2 * 389.1) * 29413.81
            let starSeed2 = cellHash2 - floor(cellHash2)
            if starSeed2 > 0.978 {
                let fAz2 = ((az + Float.pi) * 255.0) - gridAz2 - 0.5
                let fEl2 = ((elev + Float.pi * 0.5) * 255.0) - gridEl2 - 0.5
                let pinpoint2 = exp(-(fAz2 * fAz2 + fEl2 * fEl2) * 66.0)
                col += SIMD3<Float>(0.78, 0.86, 1.0) * (pinpoint2 * (0.55 + galBand * 0.85))
            }
            return col

        case .marsDustSky:
            // V6.4 Authentic Martian Butterscotch-Ochre Dust Sky & Pale Sapphire Solar Halo HDRI Dome (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.58, 0.21, -0.78))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                // Butterscotch-ochre dusty horizon -> burnt sienna mid-sky -> thin-atmosphere violet-indigo zenith
                let horizon = SIMD3<Float>(1.42, 0.56, 0.23)
                let midSky  = SIMD3<Float>(0.68, 0.26, 0.13)
                let zenith  = SIMD3<Float>(0.08, 0.06, 0.13)
                var col = simd_mix(horizon, midSky, SIMD3<Float>(repeating: smoothstep(0.0, 0.28, y)))
                col = simd_mix(col, zenith, SIMD3<Float>(repeating: smoothstep(0.24, 0.85, y)))

                // Wispy Martian high-altitude dust cirrus streaks
                let dustWave = 0.5 + 0.5 * sin(az * 4.5 + y * 16.0 + sin(az * 9.0) * 0.9)
                let dustBand = smoothstep(0.02, 0.18, y) * (1.0 - smoothstep(0.22, 0.52, y))
                col += SIMD3<Float>(0.42, 0.18, 0.08) * (dustWave * dustBand * 0.45)

                // Authentic NASA Perseverance blue-scattering Martian solar halo + crisp sun disc
                let broadWarmHalo = pow(cosSun, 5.0)
                let blueMieHalo   = pow(cosSun, 26.0)
                let sunDisc       = smoothstep(0.9980, 0.9994, cosSun)
                col += SIMD3<Float>(0.85, 0.36, 0.16) * (broadWarmHalo * 0.65)
                col += SIMD3<Float>(0.78, 1.38, 2.25) * (blueMieHalo * 1.85)
                col += SIMD3<Float>(16.0, 18.5, 22.0) * sunDisc

                // Faint upper-zenith stars visible through thin Martian CO2 atmosphere
                if y > 0.42 {
                    let elev = asin(min(max(y, 0.0), 1.0))
                    let gAz = floor((az + Float.pi) * 145.0)
                    let gEl = floor(elev * 145.0)
                    let h = sin(gAz * 127.1 + gEl * 311.7) * 43758.5453
                    let seed = h - floor(h)
                    if seed > 0.978 {
                        let fA = ((az + Float.pi) * 145.0) - gAz - 0.5
                        let fE = (elev * 145.0) - gEl - 0.5
                        let pt = exp(-(fA * fA + fE * fE) * 60.0)
                        col += SIMD3<Float>(0.92, 0.94, 1.0) * (pt * smoothstep(0.42, 0.72, y) * 1.4)
                    }
                }
                return col
            } else {
                let gT = smoothstep(0.0, 0.65, -y)
                let rustHorizon = SIMD3<Float>(0.44, 0.16, 0.07)
                let craterNadir = SIMD3<Float>(0.14, 0.05, 0.025)
                return simd_mix(rustHorizon, craterNadir, SIMD3<Float>(repeating: gT))
            }

        case .emeraldForest:
            // V6.4/V6.5 Sunlit Pacific Northwest / Studio Ghibli Emerald Forest Sky & Golden Clearing HDRI Dome (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.54, 0.42, -0.73))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                // Crisp sunlit azure-gold Nordic sky glimpsed through dappled upper-canopy boughs
                let skyZenith  = SIMD3<Float>(0.16, 0.54, 1.32)
                let skyHorizon = SIMD3<Float>(0.86, 0.94, 0.80)
                var skyCol = simd_mix(skyHorizon, skyZenith, SIMD3<Float>(repeating: smoothstep(0.0, 0.58, y)))
                skyCol += SIMD3<Float>(1.65, 1.25, 0.58) * (pow(cosSun, 8.0) * 1.45)
                skyCol += SIMD3<Float>(18.0, 14.5, 8.2) * smoothstep(0.9968, 0.9993, cosSun)

                // High-canopy dappled emerald foliage archways (leaving horizon sky clear for scenic landscapes!)
                let f1 = 0.5 + 0.5 * sin(dir.x * 13.0 + dir.z * 11.5 + sin(dir.y * 16.0 + az * 7.0) * 1.2)
                let f2 = 0.5 + 0.5 * cos(dir.x * 27.0 - dir.z * 23.0 + dir.y * 19.0)
                let leafNoise = f1 * 0.58 + f2 * 0.42
                let highCanopy = smoothstep(0.32, 0.72, y)
                let canopyMask = smoothstep(0.46, 0.74, leafNoise) * highCanopy
                let deepLeaf = SIMD3<Float>(0.03, 0.14, 0.05)
                let litLeaf  = SIMD3<Float>(0.24, 0.56, 0.12)
                let leafCol  = simd_mix(deepLeaf, litLeaf, SIMD3<Float>(repeating: pow(cosSun, 1.5) * 0.85 + f2 * 0.25))
                return simd_mix(skyCol, leafCol, SIMD3<Float>(repeating: canopyMask * 0.82))
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                let fernMist  = SIMD3<Float>(0.09, 0.20, 0.12)
                let humusDeep = SIMD3<Float>(0.03, 0.06, 0.03)
                return simd_mix(fernMist, humusDeep, SIMD3<Float>(repeating: gT))
            }

        case .alpineDawn:
            // V7.0 Rose-Gold Himalayan Alpenglow Mountain Sunrise HDRI Dome (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.44, 0.16, -0.88))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                let horizon = SIMD3<Float>(1.65, 0.72, 0.44)
                let roseMid = SIMD3<Float>(0.92, 0.42, 0.62)
                let zenith  = SIMD3<Float>(0.12, 0.24, 0.56)
                var col = simd_mix(horizon, roseMid, SIMD3<Float>(repeating: smoothstep(0.0, 0.24, y)))
                col = simd_mix(col, zenith, SIMD3<Float>(repeating: smoothstep(0.20, 0.78, y)))
                // High wispy sunlit alpenglow cirrus clouds
                let cloud = 0.5 + 0.5 * sin(az * 5.0 + y * 14.0 + sin(az * 11.0 - y * 8.0) * 1.1)
                let cloudBand = smoothstep(0.05, 0.20, y) * (1.0 - smoothstep(0.26, 0.54, y))
                col += SIMD3<Float>(1.15, 0.52, 0.42) * (pow(cloud, 2.2) * cloudBand * 0.65)
                // Warm golden-rose solar aureole & crisp dawn sun disc
                col += SIMD3<Float>(1.9, 1.05, 0.48) * (pow(cosSun, 10.0) * 1.35)
                col += SIMD3<Float>(22.0, 16.5, 9.8) * smoothstep(0.9978, 0.9994, cosSun)
                return col
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                let mistGlow = SIMD3<Float>(0.42, 0.28, 0.34)
                let snowShadow = SIMD3<Float>(0.12, 0.14, 0.22)
                return simd_mix(mistGlow, snowShadow, SIMD3<Float>(repeating: gT))
            }

        case .imperialTwilight:
            // V7.0 Royal Indigo & Burnished Copper Imperial Dusk HDRI Dome with Early Evening Stars (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let moonDir = simd_normalize(SIMD3<Float>(-0.46, 0.38, -0.80))
            let cosMoon = max(simd_dot(dir, moonDir), 0.0)
            if y >= 0.0 {
                let copperHorizon = SIMD3<Float>(1.15, 0.34, 0.16)
                let royalViolet   = SIMD3<Float>(0.24, 0.12, 0.42)
                let deepIndigo    = SIMD3<Float>(0.02, 0.04, 0.16)
                var col = simd_mix(copperHorizon, royalViolet, SIMD3<Float>(repeating: smoothstep(0.0, 0.20, y)))
                col = simd_mix(col, deepIndigo, SIMD3<Float>(repeating: smoothstep(0.18, 0.72, y)))
                // Silver crescent moon halo
                col += SIMD3<Float>(0.36, 0.48, 0.78) * (pow(cosMoon, 14.0) * 0.75)
                col += SIMD3<Float>(7.5, 8.2, 9.6) * smoothstep(0.9972, 0.9993, cosMoon)
                // Crisp pinpoint evening stars above dusk band
                if y > 0.22 {
                    let elev = asin(min(max(y, 0.0), 1.0))
                    let gAz = floor((az + Float.pi) * 150.0)
                    let gEl = floor(elev * 150.0)
                    let h = sin(gAz * 127.1 + gEl * 311.7) * 43758.5453
                    let seed = h - floor(h)
                    if seed > 0.974 {
                        let fA = ((az + Float.pi) * 150.0) - gAz - 0.5
                        let fE = (elev * 150.0) - gEl - 0.5
                        let pt = exp(-(fA * fA + fE * fE) * 62.0)
                        col += SIMD3<Float>(0.96, 0.92, 0.84) * (pt * smoothstep(0.22, 0.52, y) * 2.8)
                    }
                }
                return col
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                let duskWater = SIMD3<Float>(0.22, 0.09, 0.12)
                let deepNadir = SIMD3<Float>(0.02, 0.02, 0.06)
                return simd_mix(duskWater, deepNadir, SIMD3<Float>(repeating: gT))
            }

        case .tropicalLagoon:
            // V7.2 Sunlit Caribbean Azure & Turquoise Lagoon Sky with Luminous Cumulus Cloud Bands (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.36, 0.48, -0.80))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                let horizon = SIMD3<Float>(0.86, 1.06, 1.16)
                let midSky  = SIMD3<Float>(0.28, 0.68, 1.08)
                let zenith  = SIMD3<Float>(0.08, 0.34, 0.86)
                var col = simd_mix(horizon, midSky, SIMD3<Float>(repeating: smoothstep(0.0, 0.28, y)))
                col = simd_mix(col, zenith, SIMD3<Float>(repeating: smoothstep(0.24, 0.82, y)))
                // Puffy sunlit trade-wind cumulus bands floating above horizon
                let w1 = 0.5 + 0.5 * sin(az * 4.0 + y * 9.0 + sin(az * 9.0 - y * 6.0) * 1.2)
                let w2 = 0.5 + 0.5 * sin(az * 11.0 - y * 15.0 + 1.4)
                let puff = smoothstep(0.50, 0.88, w1 * 0.65 + w2 * 0.35)
                let band = smoothstep(0.05, 0.16, y) * (1.0 - smoothstep(0.32, 0.58, y))
                let cloudColor = simd_mix(SIMD3<Float>(1.15, 1.18, 1.22), SIMD3<Float>(1.45, 1.38, 1.22), SIMD3<Float>(repeating: pow(cosSun, 2.0)))
                col = simd_mix(col, cloudColor, SIMD3<Float>(repeating: puff * band * 0.82))
                // Crisp warm tropical sun & aureole
                col += SIMD3<Float>(1.6, 1.35, 0.95) * (pow(cosSun, 12.0) * 0.95)
                col += SIMD3<Float>(24.0, 22.0, 17.5) * smoothstep(0.9975, 0.9993, cosSun)
                return col
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                let shallowTurq = SIMD3<Float>(0.18, 0.62, 0.68)
                let deepOcean   = SIMD3<Float>(0.03, 0.16, 0.28)
                return simd_mix(shallowTurq, deepOcean, SIMD3<Float>(repeating: gT))
            }

        case .cyberRainStorm:
            // V7.2 Electric Blade-Runner Violet-Indigo Storm Clouds with Neon Cyan/Magenta Horizon Lightning (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            if y >= 0.0 {
                let neonHorizon = SIMD3<Float>(0.42, 0.12, 0.54)
                let stormMid    = SIMD3<Float>(0.06, 0.08, 0.22)
                let stormZenith = SIMD3<Float>(0.01, 0.02, 0.07)
                var col = simd_mix(neonHorizon, stormMid, SIMD3<Float>(repeating: smoothstep(0.0, 0.26, y)))
                col = simd_mix(col, stormZenith, SIMD3<Float>(repeating: smoothstep(0.22, 0.78, y)))
                // Turbulent storm underbelly catching city cyan & magenta light pollution
                let billow = 0.5 + 0.5 * sin(az * 7.0 + y * 16.0 + sin(az * 13.0 + y * 11.0) * 1.4)
                let cloudDeck = smoothstep(0.06, 0.24, y) * (1.0 - smoothstep(0.35, 0.72, y))
                let cyanGlow = SIMD3<Float>(0.06, 0.72, 0.95) * (pow(max(0.0, sin(az * 2.0 + 0.8)), 3.0) * billow * cloudDeck * 0.85)
                let magGlow  = SIMD3<Float>(0.92, 0.12, 0.68) * (pow(max(0.0, cos(az * 2.0 - 0.5)), 3.0) * (1.0 - billow) * cloudDeck * 0.75)
                col += cyanGlow + magGlow
                // Sharp distant electric lightning flash fork
                let boltAz = abs(az + 0.45 + 0.04 * sin(y * 38.0))
                let bolt = exp(-boltAz * boltAz * 1800.0) * smoothstep(0.04, 0.14, y) * (1.0 - smoothstep(0.32, 0.48, y))
                col += SIMD3<Float>(2.4, 4.8, 7.5) * bolt
                return col
            } else {
                let gT = smoothstep(0.0, 0.50, -y)
                let wetStreet = SIMD3<Float>(0.10, 0.12, 0.24)
                let abyss     = SIMD3<Float>(0.01, 0.01, 0.03)
                return simd_mix(wetStreet, abyss, SIMD3<Float>(repeating: gT))
            }

        case .andeanCloudSea:
            // V7.6 Machu Picchu / Andean Summit Sunrise above a Luminous Sea of Pearl-Gold Clouds (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.54, 0.22, -0.81))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                let cloudDeck = SIMD3<Float>(1.38, 1.04, 0.78)
                let midAzure  = SIMD3<Float>(0.24, 0.54, 0.94)
                let highZen   = SIMD3<Float>(0.06, 0.20, 0.56)
                var col = simd_mix(cloudDeck, midAzure, SIMD3<Float>(repeating: smoothstep(0.0, 0.22, y)))
                col = simd_mix(col, highZen, SIMD3<Float>(repeating: smoothstep(0.20, 0.80, y)))
                // Billowing sunlit mountain cloud sea hugging the lower horizon + distant Andean peaks
                let ridge = 0.045 + 0.032 * sin(az * 3.0 + 0.6) + 0.018 * sin(az * 7.0 - 1.1) + 0.010 * cos(az * 13.0)
                if y < ridge {
                    let peakCol = simd_mix(SIMD3<Float>(0.18, 0.26, 0.34), SIMD3<Float>(0.42, 0.46, 0.52), SIMD3<Float>(repeating: smoothstep(0.0, ridge, y)))
                    col = simd_mix(peakCol, cloudDeck, SIMD3<Float>(repeating: smoothstep(0.0, 0.035, y) * 0.45))
                }
                let mistWave = 0.5 + 0.5 * sin(az * 6.0 + y * 18.0 + sin(az * 11.0) * 0.9)
                let seaBand = (1.0 - smoothstep(0.02, 0.16, y))
                col = simd_mix(col, SIMD3<Float>(1.45, 1.24, 1.02), SIMD3<Float>(repeating: mistWave * seaBand * 0.65))
                col += SIMD3<Float>(1.85, 1.22, 0.62) * (pow(cosSun, 10.0) * 1.15)
                col += SIMD3<Float>(24.0, 20.0, 13.5) * smoothstep(0.9978, 0.9994, cosSun)
                return col
            } else {
                let gT = smoothstep(0.0, 0.50, -y)
                let pearlSea = SIMD3<Float>(0.92, 0.80, 0.72)
                let valleyMist = SIMD3<Float>(0.18, 0.24, 0.30)
                return simd_mix(pearlSea, valleyMist, SIMD3<Float>(repeating: gT))
            }

        case .goldenSaharaDunes:
            // V7.6 Radiant Sahara Golden-Hour Amber-Copper Desert Sky & Sun Disc (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(-0.38, 0.14, -0.91))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                let sandHaze = SIMD3<Float>(1.72, 0.88, 0.36)
                let amberMid = SIMD3<Float>(0.98, 0.46, 0.22)
                let desertZen = SIMD3<Float>(0.14, 0.26, 0.54)
                var col = simd_mix(sandHaze, amberMid, SIMD3<Float>(repeating: smoothstep(0.0, 0.24, y)))
                col = simd_mix(col, desertZen, SIMD3<Float>(repeating: smoothstep(0.22, 0.84, y)))
                let streak = 0.5 + 0.5 * sin(az * 8.0 + y * 22.0)
                let band = smoothstep(0.04, 0.18, y) * (1.0 - smoothstep(0.24, 0.48, y))
                col += SIMD3<Float>(1.1, 0.54, 0.22) * (pow(streak, 3.0) * band * 0.42)
                col += SIMD3<Float>(2.1, 1.15, 0.38) * (pow(cosSun, 8.0) * 1.45)
                col += SIMD3<Float>(26.0, 17.5, 8.2) * smoothstep(0.9975, 0.9993, cosSun)
                return col
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                let hotSand = SIMD3<Float>(0.88, 0.48, 0.22)
                let duneShadow = SIMD3<Float>(0.24, 0.11, 0.06)
                return simd_mix(hotSand, duneShadow, SIMD3<Float>(repeating: gT))
            }

        case .bioluminescentTwilight:
            // V8.0 Pandora Bioluminescent Rainforest Twilight Sky with Huge Ringed Gas-Giant Moon & Floating Spores (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let planetDir = simd_normalize(SIMD3<Float>(-0.24, 0.34, -0.91))
            let cosP = simd_dot(dir, planetDir)
            if y >= 0.0 {
                let horizonTeal = SIMD3<Float>(0.10, 0.48, 0.62)
                let midViolet   = SIMD3<Float>(0.14, 0.09, 0.38)
                let zenithNight = SIMD3<Float>(0.02, 0.03, 0.12)
                var col = simd_mix(horizonTeal, midViolet, SIMD3<Float>(repeating: smoothstep(0.0, 0.26, y)))
                col = simd_mix(col, zenithNight, SIMD3<Float>(repeating: smoothstep(0.24, 0.85, y)))
                // Swirling bioluminescent teal & magenta sky veil ribbons
                let veilWave = 0.5 + 0.5 * sin(az * 4.5 + y * 14.0 + sin(az * 9.0) * 1.2)
                let veilBand = smoothstep(0.03, 0.18, y) * (1.0 - smoothstep(0.32, 0.68, y))
                col += SIMD3<Float>(0.06, 0.78, 0.72) * (pow(veilWave, 3.0) * veilBand * 0.62)
                col += SIMD3<Float>(0.76, 0.18, 0.88) * (pow(1.0 - veilWave, 3.0) * veilBand * 0.48)
                // Giant luminous sapphire-pearl gas-giant moon disc + crescent shading
                if cosP > 0.986 {
                    let rim = smoothstep(0.986, 0.990, cosP)
                    let bands = 0.78 + 0.22 * sin(dir.y * 85.0 + dir.x * 24.0)
                    let litSide = smoothstep(-0.08, 0.16, dir.x + 0.26)
                    let gasCol = SIMD3<Float>(0.42, 0.68, 1.05) * bands * (0.28 + 1.15 * litSide)
                    col = simd_mix(col, gasCol, SIMD3<Float>(repeating: rim))
                } else {
                    // Atmospheric cyan halo around the giant moon
                    col += SIMD3<Float>(0.18, 0.48, 0.85) * pow(max(0.0, cosP), 42.0) * 1.15
                }
                // Crisp high-sky starfield + floating cyan bioluminescent spores near horizon
                let sGrid = floor(dir * 165.0)
                let rawH: Float = sin(simd_dot(sGrid, SIMD3<Float>(12.9898, 78.233, 37.719))) * Float(43758.5453)
                let h: Float = rawH - floor(rawH)
                if h > 0.992 {
                    let starBright = (h - 0.992) / 0.008
                    col += SIMD3<Float>(0.80, 0.95, 1.0) * (starBright * 5.5)
                }
                return col
            } else {
                let gT = smoothstep(0.0, 0.50, -y)
                let mistFloor = SIMD3<Float>(0.06, 0.28, 0.36)
                let deepJungle = SIMD3<Float>(0.015, 0.04, 0.09)
                return simd_mix(mistFloor, deepJungle, SIMD3<Float>(repeating: gT))
            }

        case .sunlitCoralAtoll:
            // V8.0 Crystal-Clear Polynesian Sunlit Coral Atoll Zenith Sky & Shimmering Turquoise Horizon (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.42, 0.48, -0.77))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            if y >= 0.0 {
                let aquaHorizon = SIMD3<Float>(0.72, 1.18, 1.24)
                let brightCerulean = SIMD3<Float>(0.22, 0.68, 1.16)
                let deepZenith = SIMD3<Float>(0.04, 0.24, 0.72)
                var col = simd_mix(aquaHorizon, brightCerulean, SIMD3<Float>(repeating: smoothstep(0.0, 0.26, y)))
                col = simd_mix(col, deepZenith, SIMD3<Float>(repeating: smoothstep(0.24, 0.84, y)))
                // High-altitude sunlit tropical cirrus ribbons
                let cirrus = 0.5 + 0.5 * sin(az * 6.0 + y * 24.0 + sin(az * 13.0) * 0.8)
                let cirrusBand = smoothstep(0.08, 0.24, y) * (1.0 - smoothstep(0.45, 0.78, y))
                col = simd_mix(col, SIMD3<Float>(1.35, 1.38, 1.42), SIMD3<Float>(repeating: pow(cirrus, 4.0) * cirrusBand * 0.45))
                col += SIMD3<Float>(1.6, 1.35, 0.95) * (pow(cosSun, 14.0) * 1.10)
                col += SIMD3<Float>(28.0, 25.0, 19.5) * smoothstep(0.9978, 0.9994, cosSun)
                return col
            } else {
                let gT = smoothstep(0.0, 0.55, -y)
                let coralShallows = SIMD3<Float>(0.18, 0.78, 0.82)
                let deepPacific = SIMD3<Float>(0.03, 0.16, 0.34)
                return simd_mix(coralShallows, deepPacific, SIMD3<Float>(repeating: gT))
            }

        case .snowyMountainPeak:
            // V8.3 Crisp Himalayan / Swiss Bluebird Snowy Mountain Peak Zenith & Ice-Crystal Sun Halo (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let sunDir = simd_normalize(SIMD3<Float>(0.55, 0.52, -0.65))
            let cosSun = max(simd_dot(dir, sunDir), 0.0)
            let ridgeH = 0.04 + 0.065 * abs(sin(az * 3.0 + 0.4)) + 0.035 * sin(az * 7.0 + 1.2) + 0.018 * cos(az * 15.0)
            if y >= ridgeH {
                let skyT = smoothstep(ridgeH, 0.78, y)
                let iceHorizon = SIMD3<Float>(0.92, 1.04, 1.22)
                let alpineBlue = SIMD3<Float>(0.16, 0.46, 0.96)
                let cobaltZenith = SIMD3<Float>(0.025, 0.11, 0.42)
                var col = simd_mix(iceHorizon, alpineBlue, SIMD3<Float>(repeating: smoothstep(0.0, 0.30, skyT)))
                col = simd_mix(col, cobaltZenith, SIMD3<Float>(repeating: smoothstep(0.28, 0.92, skyT)))
                // 22-degree ice-crystal sun dog halo ring (cos(22 deg) ~ 0.927)
                let haloRing = exp(-pow((cosSun - 0.927) * 32.0, 2.0))
                col += SIMD3<Float>(0.85, 0.92, 1.15) * (haloRing * 0.42)
                col += SIMD3<Float>(1.55, 1.48, 1.32) * (pow(cosSun, 18.0) * 1.15)
                col += SIMD3<Float>(30.0, 28.5, 25.0) * smoothstep(0.9978, 0.9994, cosSun)
                return col
            } else if y >= 0.0 {
                // Sunlit snow-capped distant alpine range
                let ridgeShade = 0.65 + 0.35 * max(0.0, sin(az * 5.0 + 0.8))
                let sunlitSnow = SIMD3<Float>(1.18, 1.24, 1.38) * ridgeShade
                let shadowBlue = SIMD3<Float>(0.42, 0.56, 0.84)
                return simd_mix(shadowBlue, sunlitSnow, SIMD3<Float>(repeating: smoothstep(0.0, max(0.02, ridgeH), y)))
            } else {
                let gT = smoothstep(0.0, 0.60, -y)
                let snowGlare = SIMD3<Float>(0.82, 0.88, 0.98)
                let glacierShadow = SIMD3<Float>(0.28, 0.38, 0.56)
                return simd_mix(snowGlare, glacierShadow, SIMD3<Float>(repeating: gT))
            }

        case .enchantedBiolumForest:
            // V8.3 20TH PROCEDURAL HDRI DOME MILESTONE: Enchanted Twilight Bioluminescent Forest Canopy & Smooth Firefly Bokeh Orbs (1024x512 FP16)
            let az = atan2(dir.z, dir.x)
            let moonDir = simd_normalize(SIMD3<Float>(-0.32, 0.56, -0.76))
            let cosMoon = max(simd_dot(dir, moonDir), 0.0)
            if y >= 0.0 {
                let mistTeal = SIMD3<Float>(0.025, 0.16, 0.21)
                let canopyIndigo = SIMD3<Float>(0.012, 0.045, 0.13)
                let zenithNight = SIMD3<Float>(0.005, 0.014, 0.052)
                var col = simd_mix(mistTeal, canopyIndigo, SIMD3<Float>(repeating: smoothstep(0.0, 0.34, y)))
                col = simd_mix(col, zenithNight, SIMD3<Float>(repeating: smoothstep(0.28, 0.85, y)))
                // Ethereal emerald-cyan aurora-like forest mist shafts rising from the horizon
                let shaft = pow(0.5 + 0.5 * sin(az * 6.0 + sin(az * 11.0) * 0.45), 4.0)
                let shaftMask = smoothstep(0.0, 0.12, y) * (1.0 - smoothstep(0.24, 0.65, y))
                col += SIMD3<Float>(0.04, 0.42, 0.44) * (shaft * shaftMask * 0.68)
                // Soft silver-cyan moon glow & crisp crescent disc
                col += SIMD3<Float>(0.24, 0.58, 0.78) * (pow(cosMoon, 12.0) * 0.85)
                col += SIMD3<Float>(5.5, 6.8, 7.6) * smoothstep(0.9972, 0.9992, cosMoon)
                // Smooth circular Gaussian bokeh firefly orbs in spherical (az, elev) space (zero blocky squares!)
                let uCell = (az + Float.pi) * (24.0 / (2.0 * Float.pi))
                let vCell = y * 16.0
                let ci = floor(uCell)
                let cj = floor(vCell)
                let fu = uCell - ci
                let fv = vCell - cj
                let rawH1: Float = sin(ci * 127.1 + cj * 311.7) * Float(43758.5453)
                let h1: Float = rawH1 - floor(rawH1)
                let rawH2: Float = sin(ci * 269.5 + cj * 183.3) * Float(43758.5453)
                let h2: Float = rawH2 - floor(rawH2)
                let rawH3: Float = sin(ci * 419.2 + cj * 371.9) * Float(43758.5453)
                let h3: Float = rawH3 - floor(rawH3)
                if y < 0.55 && h1 > 0.62 {
                    let ox = 0.25 + 0.50 * h2
                    let oy = 0.25 + 0.50 * h3
                    let du = fu - ox
                    let dv = fv - oy
                    let d2 = du * du + dv * dv
                    let bokeh = exp(-d2 * 140.0)
                    let isGold = h1 > 0.80
                    let orbColor = isGold ? SIMD3<Float>(1.65, 1.05, 0.26) : SIMD3<Float>(0.14, 1.38, 1.24)
                    col += orbColor * (bokeh * 2.2)
                }
                // Pinpoint upper twilight stars (smooth circular falloff)
                let su = (az + Float.pi) * (120.0 / (2.0 * Float.pi))
                let sv = y * 80.0
                let sci = floor(su), scj = floor(sv)
                let rawSH: Float = sin(sci * 12.9898 + scj * 78.233) * Float(43758.5453)
                let sh: Float = rawSH - floor(rawSH)
                if y > 0.16 && sh > 0.94 {
                    let dsu = (su - sci) - 0.5
                    let dsv = (sv - scj) - 0.5
                    let star = exp(-(dsu * dsu + dsv * dsv) * 90.0)
                    col += SIMD3<Float>(0.82, 0.94, 1.0) * (star * 2.8)
                }
                return col
            } else {
                let gT = smoothstep(0.0, 0.50, -y)
                let mossFloor = SIMD3<Float>(0.02, 0.14, 0.14)
                let deepRoot = SIMD3<Float>(0.006, 0.022, 0.032)
                return simd_mix(mossFloor, deepRoot, SIMD3<Float>(repeating: gT))
            }
        }
    }
}
