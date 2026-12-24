import CryptoKit
import Foundation
import PolyGeometry
import simd

/// Baked smoke or fire over a range of frames.
///
/// `encoded` is exactly what a project file holds, so it may be memory mapped. `docs/VOLUMES.md` describes the bytes.
/// Every value of this type has been checked: each frame lies inside the data and each density is finite and not negative.
public struct VolumeBake: Hashable, Sendable {
    /// Cells along x, y and z.
    public let dimensions: SIMD3<Int32>
    public let fps: Double
    public let startFrame: Int
    public let frameCount: Int
    /// Digest of everything the bake read, as 64 hexadecimal digits.
    public let inputs: String
    /// Digest of `encoded`.
    public let digest: String
    public let encoded: Data

    /// All bakes of a project together.
    public static let maximumBytes = 1 << 30
    /// One bake, 480 MB. A larger one could not be stored, replaced or cleared as an undo step.
    public static let maximumBytesPerBake = maximumBytes(undoBudget: TransactionHistory.defaultBudgetBytes)
    /// Leaves a sixteenth of the budget for the rest of the undo step.
    static func maximumBytes(undoBudget: Int) -> Int { undoBudget - undoBudget / 16 }
    /// A decoded cell is a half-float density, then an 8-bit temperature and an 8-bit flame that stand for 0 to 1. Little-endian.
    public static let bytesPerCell = 4
    static let headerBytes = 80, frameEntryBytes = 16

    public var byteCount: Int { encoded.count }
    public var cellCount: Int { Int(dimensions.x) * Int(dimensions.y) * Int(dimensions.z) }
    /// Size of the buffer that `decode` fills. Cells run along x first, then y, then z.
    public var decodedFrameBytes: Int { cellCount * Self.bytesPerCell }

    public static func == (a: Self, b: Self) -> Bool { a.digest == b.digest }
    public func hash(into hasher: inout Hasher) { hasher.combine(digest) }

    private static func damage(_ detail: String) -> PolyCoreError { .invalidOperation("Damaged smoke data. \(detail) Bake it again.") }

    /// The largest size a frame can have, when no brick of 8 × 8 × 8 cells is empty.
    public static func maximumFrameBytes(_ dimensions: SIMD3<Int32>) -> Int {
        let bricks = (0..<3).reduce(1) { $0 * ((Int(dimensions[$1]) + 7) / 8) }
        return (bricks + 7) / 8 + bricks * 2048
    }

    static func isValid(_ d: SIMD3<Int32>) -> Bool {
        (0..<3).allSatisfy { d[$0] >= 1 && d[$0] <= SceneVolume.maximumSide } && Int(d.x) * Int(d.y) * Int(d.z) <= SceneVolume.maximumCells
    }

    /// Refuses anything malformed.
    public init(validating source: Data) throws {
        let data = source.startIndex == 0 ? source : Data(source)
        guard data.count >= Self.headerBytes else { throw Self.damage("The data is too short.") }
        guard data.count <= Self.maximumBytesPerBake else { throw Self.damage("It is larger than 480 MB.") }
        struct Header { var dimensions: SIMD3<Int32>, fps: Double, start: Int, frames: Int, inputs: String }
        let header = try data.withUnsafeBytes { raw -> Header in
            func get<T: FixedWidthInteger>(_ at: Int, _: T.Type) -> T { T(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: T.self)) }
            guard raw.prefix(4).elementsEqual(Array("MPVB".utf8)) else { throw Self.damage("This is not a volume.") }
            guard get(4, UInt16.self) == 1, get(6, UInt16.self) == 0 else {
                throw PolyCoreError.invalidOperation("This smoke was baked by a newer MacPoly. Update MacPoly, or bake it again.")
            }
            let sides = (0..<3).map { get(8 + $0 * 4, UInt32.self) }
            guard sides.allSatisfy({ $0 <= 256 }) else { throw Self.damage("It has too many cells.") }
            let d = SIMD3(Int32(sides[0]), Int32(sides[1]), Int32(sides[2])), frames = Int(get(20, UInt32.self))
            guard Self.isValid(d), (1...SceneVolume.maximumFrames).contains(frames) else { throw Self.damage("It has too many cells or frames.") }
            let start = get(24, Int64.self), fps = Double(bitPattern: get(32, UInt64.self)), table = Self.headerBytes + frames * Self.frameEntryBytes
            guard (-1_000_000...1_000_000).contains(start), (0.001...100_000).contains(fps), get(40, UInt64.self) == UInt64(raw.count),
                  table <= raw.count else { throw Self.damage("Its header is invalid.") }
            // Frames follow each other without gaps, so no byte of the file goes unread.
            var expected = table
            for frame in 0..<frames {
                let at = Self.headerBytes + frame * Self.frameEntryBytes, bytes = get(at + 8, UInt64.self)
                guard get(at, UInt64.self) == UInt64(expected), bytes <= UInt64(raw.count - expected) else { throw Self.damage("Frame \(frame + 1) is out of place.") }
                guard pg_volume_check(raw.baseAddress! + expected, Int(bytes), d.x, d.y, d.z) == PG_OK else {
                    throw Self.damage("Frame \(frame + 1) has invalid contents.")
                }
                expected += Int(bytes)
            }
            guard expected == raw.count else { throw Self.damage("It has extra data at the end.") }
            return Header(dimensions: d, fps: fps, start: Int(start), frames: frames, inputs: Data(raw[48..<80]).hexText)
        }
        dimensions = header.dimensions
        fps = header.fps
        startFrame = header.start
        frameCount = header.frames
        inputs = header.inputs
        encoded = data
        digest = Data(SHA256.hash(data: data)).hexText
    }

    /// Writes one frame, counted from 0, into a buffer of `decodedFrameBytes`. Empty bricks become zeros.
    public func decode(frame: Int, into target: UnsafeMutableRawBufferPointer) throws {
        guard (0..<frameCount).contains(frame) else { throw PolyCoreError.invalidOperation("This smoke has \(frameCount) frames.") }
        guard target.count >= decodedFrameBytes, let out = target.baseAddress else {
            throw PolyCoreError.invalidOperation("A smoke frame needs a buffer of \(decodedFrameBytes) bytes.")
        }
        let status = encoded.withUnsafeBytes { raw -> PGStatus in
            func get(_ at: Int) -> Int { Int(UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt64.self))) }
            let at = Self.headerBytes + frame * Self.frameEntryBytes
            return pg_volume_unpack(raw.baseAddress! + get(at), get(at + 8), dimensions.x, dimensions.y, dimensions.z, out)
        }
        guard status == PG_OK else { throw Self.damage("Frame \(frame + 1) has invalid contents.") }
    }

    /// The two stored frames around a scene frame, counted from 0, and how far to blend. The end frames hold.
    public func place(at sceneFrame: Double) -> (first: Int, second: Int, blend: Double) {
        let place = sceneFrame.isFinite ? max(0, min(Double(frameCount - 1), sceneFrame - Double(startFrame))) : 0
        let first = Int(place)
        return (first, min(first + 1, frameCount - 1), place - Double(first))
    }

    /// Packs one frame at a time, so that a long bake never holds every frame at full size.
    public struct Writer: Sendable {
        private let dimensions: SIMD3<Int32>, fps: Double, startFrame: Int, frameCount: Int, inputs: [UInt8], limit: Int
        private var sizes = [Int](), payload = Data(), scratch: Data

        public var byteCount: Int { headerBytes + frameCount * frameEntryBytes + payload.count }

        /// `limit` is what the project has left. Going over it stops the bake.
        public init(dimensions: SIMD3<Int32>, fps: Double, startFrame: Int, frameCount: Int, inputs: String, limit: Int = maximumBytesPerBake) throws {
            let digits = Array(inputs.utf8).map { (48...57).contains($0) ? $0 - 48 : (97...102).contains($0) ? $0 - 87 : 255 }
            guard isValid(dimensions), (1...SceneVolume.maximumFrames).contains(frameCount), (0.001...100_000).contains(fps),
                  (-1_000_000...1_000_000).contains(startFrame), digits.count == 64, !digits.contains(255) else {
                throw PolyCoreError.invalidOperation("Invalid size, frame range or digest for baked smoke.")
            }
            self.dimensions = dimensions
            self.fps = fps
            self.startFrame = startFrame
            self.frameCount = frameCount
            self.inputs = stride(from: 0, to: 64, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
            self.limit = min(limit, maximumBytesPerBake)
            scratch = Data(count: maximumFrameBytes(dimensions))
        }

        /// `cells` has the layout that `decode` writes.
        public mutating func append(_ cells: UnsafeRawBufferPointer) throws {
            let d = dimensions
            guard sizes.count < frameCount, cells.count == Int(d.x) * Int(d.y) * Int(d.z) * bytesPerCell else {
                throw PolyCoreError.invalidOperation("A smoke frame has the wrong size.")
            }
            var size = 0
            let status = scratch.withUnsafeMutableBytes { pg_volume_pack(cells.baseAddress!, d.x, d.y, d.z, $0.baseAddress!, $0.count, &size) }
            guard status == PG_OK else { throw PolyCoreError.invalidOperation("A smoke frame has invalid densities.") }
            guard byteCount + size <= limit else {
                guard limit < maximumBytesPerBake else {
                    throw PolyCoreError.invalidOperation("One bake may take up to 480 MB, and this one is larger. Use fewer cells or frames.")
                }
                throw PolyCoreError.invalidOperation("The baked smoke is larger than the project has room for. Clear another bake, or use fewer cells or frames.")
            }
            sizes.append(size)
            payload.append(scratch.prefix(size))
        }

        public consuming func finish() throws -> VolumeBake {
            guard sizes.count == frameCount else { throw PolyCoreError.invalidOperation("The baked smoke is missing frames.") }
            var data = Data(capacity: byteCount)
            func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
            data.append(contentsOf: Array("MPVB".utf8))
            put(UInt16(1))
            put(UInt16(0))
            for axis in 0..<3 { put(UInt32(dimensions[axis])) }
            put(UInt32(frameCount))
            put(Int64(startFrame))
            put(fps.bitPattern)
            put(UInt64(byteCount))
            data.append(contentsOf: inputs)
            var offset = headerBytes + frameCount * frameEntryBytes
            for size in sizes {
                put(UInt64(offset))
                put(UInt64(size))
                offset += size
            }
            data.append(payload)
            return try VolumeBake(validating: data)
        }
    }

    /// A made-up bake for tests and previews. `cell` gets the frame from 0 and the middle of the cell, from 0 to 1 along each
    /// side, and returns the density and the temperature and flame from 0 to 1.
    public static func synthetic(dimensions: SIMD3<Int32>, frameCount: Int = 1, startFrame: Int = 0, fps: Double = 24,
                                 inputs: String = String(repeating: "0", count: 64),
                                 cell: (_ frame: Int, _ place: SIMD3<Double>) -> (density: Double, temperature: Double, flame: Double)) throws -> VolumeBake {
        var writer = try Writer(dimensions: dimensions, fps: fps, startFrame: startFrame, frameCount: frameCount, inputs: inputs)
        let size = SIMD3<Double>(Double(dimensions.x), Double(dimensions.y), Double(dimensions.z))
        func byte(_ value: Double) -> UInt32 { UInt32(value > 0 ? min(1, value) * 255 + 0.5 : 0) }
        var cells = [UInt32](repeating: 0, count: Int(dimensions.x) * Int(dimensions.y) * Int(dimensions.z))
        for frame in 0..<frameCount {
            var index = 0
            for z in 0..<dimensions.z {
                for y in 0..<dimensions.y {
                    for x in 0..<dimensions.x {
                        let value = cell(frame, (SIMD3(Double(x), Double(y), Double(z)) + 0.5) / size)
                        let density = value.density > 0 ? min(value.density, 65_504) : 0
                        cells[index] = (UInt32(Float16(density).bitPattern) | byte(value.temperature) << 16 | byte(value.flame) << 24).littleEndian
                        index += 1
                    }
                }
            }
            try cells.withUnsafeBytes { try writer.append($0) }
        }
        return try writer.finish()
    }
}
