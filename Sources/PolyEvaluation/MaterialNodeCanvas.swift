import Foundation
import PolyCore
import PolyGeometry
import simd

/// The points of an image that a program runs over: a flat UV square, or the real surface of an object.
struct NodeCanvas: Sendable {
    let width: Int
    let height: Int
    var shape: NodeShape?

    var space: NodeSpace { shape.map { NodeSpace(bounds: $0.bounds) } ?? .flat }

    /// Runs `program` and hands over runs of points with their pixel numbers. Runs arrive on several threads,
    /// and no pixel arrives twice at the same time.
    func run(_ program: MaterialNodeProgram, _ sink: @escaping @Sendable (UnsafePointer<Int>, NodeFrame) -> Void) throws {
        let chunk = 8, band = shape == nil ? 128 : 64
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: shape == nil ? 0 : width * band)
        defer { texels.deallocate() }
        for start in stride(from: 0, to: height, by: band) {
            try Task.checkCancellation()
            let rows = start..<min(height, start + band)
            for slot in shape?.slots.map(Optional.init) ?? [nil] {
                if let slot, let shape { _ = try shape.sampler.read(slot: slot, size: width, rows: rows, masks: false, into: texels) }
                nonisolated(unsafe) let texels = texels
                DispatchQueue.concurrentPerform(iterations: (rows.count + chunk - 1) / chunk) { part in
                    program.withFrame { frame in
                        withUnsafeTemporaryAllocation(of: Int.self, capacity: NodeFrame.width) { pixels in
                            guard let pixels = pixels.baseAddress else { return }
                            func flush() {
                                guard frame.count > 0 else { return }
                                program.run(frame)
                                sink(pixels, frame)
                                frame.count = 0
                            }
                            for y in (start + part * chunk)..<min(rows.upperBound, start + (part + 1) * chunk) {
                                for x in 0..<width {
                                    if let shape {
                                        let texel = texels[(y - start) * width + x]
                                        guard texel.corner.0 != .max else { continue }
                                        shape.fill(frame, frame.count, texel, step: 1 / Float(width))
                                    } else {
                                        fill(frame, x, y)
                                    }
                                    pixels[frame.count] = y * width + x
                                    frame.count += 1
                                    if frame.count == NodeFrame.width { flush() }
                                }
                                // A row is one run, so neighbors in a run are neighbors in the image.
                                flush()
                            }
                        }
                    }
                }
            }
        }
        try Task.checkCancellation()
    }

    @inline(__always)
    private func fill(_ frame: NodeFrame, _ x: Int, _ y: Int) {
        let across = 1 / Float(width), down = 1 / Float(height), i = frame.count
        let u = (Float(x) + 0.5) * across, v = (Float(y) + 0.5) * down
        frame[NodeInput.uv][i] = SIMD4(u, v, 0, 1)
        frame[NodeInput.uvAcross][i] = SIMD4(across, 0, 0, 0)
        frame[NodeInput.uvDown][i] = SIMD4(0, down, 0, 0)
        frame[NodeInput.position][i] = SIMD4(u * 2 - 1, v * 2 - 1, 0, 1)
        frame[NodeInput.positionAcross][i] = SIMD4(2 * across, 0, 0, 0)
        frame[NodeInput.positionDown][i] = SIMD4(0, 2 * down, 0, 0)
        frame[NodeInput.normal][i] = SIMD4(0, 0, 1, 1)
    }
}

/// The surface of one object where a material shows, laid out in a UV map that gives every face its own place.
final class NodeShape: Sendable {
    let sampler: SurfaceWearSampler
    let slots: [Int]
    let bounds: (min: SIMD3<Float>, max: SIMD3<Float>)
    /// The map the images use, and the map that renders, which the UV output reads.
    private let layout: [SIMD2<Float>]
    private let coordinates: [SIMD2<Float>]
    private let points: [SIMD3<Float>]

    init(mesh: MeshHandle, layer: UInt32, slots: [Int]) throws {
        guard let layout = mesh.uvCoordinates(layerID: layer) else { throw PolyCoreError.invalidOperation("The shape has no UV map.") }
        self.layout = layout
        coordinates = mesh.uvCoordinates() ?? layout
        self.slots = slots
        let places = Dictionary(mesh.vertices.map { ($0.id, SIMD3(Float($0.position.x), Float($0.position.y), Float($0.position.z))) }) { a, _ in a }
        points = mesh.corners.map { places[$0.vertexID] ?? .zero }
        let box = mesh.bounds
        bounds = (SIMD3(Float(box.min.x), Float(box.min.y), Float(box.min.z)), SIMD3(Float(box.max.x), Float(box.max.y), Float(box.max.z)))
        sampler = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer))
    }

    func fill(_ frame: NodeFrame, _ i: Int, _ texel: PGWearTexel, step: Float) {
        let a = Int(texel.corner.0), b = Int(texel.corner.1), c = Int(texel.corner.2)
        let e = layout[b] - layout[a], f = layout[c] - layout[a], area = e.x * f.y - f.x * e.y
        let scale = abs(area) > 1e-20 ? step / area : 0
        @inline(__always) func slopes(_ p: SIMD3<Float>, _ q: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
            ((p * f.y - q * e.y) * scale, (q * e.x - p * f.x) * scale)
        }
        let uv = coordinates[a] * texel.weight.0 + coordinates[b] * texel.weight.1 + coordinates[c] * texel.weight.2
        let (uvAcross, uvDown) = slopes(SIMD3(coordinates[b] - coordinates[a], 0), SIMD3(coordinates[c] - coordinates[a], 0))
        let (across, down) = slopes(points[b] - points[a], points[c] - points[a])
        let n = SIMD3(texel.normal.x, texel.normal.y, texel.normal.z), length = simd_length(n)
        frame[NodeInput.uv][i] = SIMD4(uv.x, uv.y, 0, 1)
        frame[NodeInput.uvAcross][i] = SIMD4(uvAcross, 0)
        frame[NodeInput.uvDown][i] = SIMD4(uvDown, 0)
        frame[NodeInput.position][i] = SIMD4(texel.position.x, texel.position.y, texel.position.z, 1)
        frame[NodeInput.positionAcross][i] = SIMD4(across, 0)
        frame[NodeInput.positionDown][i] = SIMD4(down, 0)
        frame[NodeInput.normal][i] = SIMD4(length > 1e-9 ? n / length : SIMD3(0, 0, 1), 1)
    }
}

/// Bytes that many threads write, each to its own pixels.
final class NodePixels: @unchecked Sendable {
    let bytes: UnsafeMutableBufferPointer<UInt8>

    init(count: Int, repeating value: UInt8 = 0) {
        bytes = .allocate(capacity: count)
        bytes.initialize(repeating: value)
    }

    deinit { bytes.deallocate() }

    @inline(__always) func set(_ pixel: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) {
        let p = bytes.baseAddress! + pixel * 4
        p[0] = r; p[1] = g; p[2] = b; p[3] = a
    }

    /// Small mip levels average the whole image, so the empty part takes the mean of the painted part.
    func complete(covered: NodePixels, size: Int) {
        var sum = SIMD4<Int>.zero, count = 0
        for i in covered.bytes.indices where covered.bytes[i] != 0 {
            sum &+= SIMD4(Int(bytes[i * 4]), Int(bytes[i * 4 + 1]), Int(bytes[i * 4 + 2]), Int(bytes[i * 4 + 3]))
            count += 1
        }
        guard count > 0 else { return }
        let mean = (0..<4).map { UInt8((sum[$0] + count / 2) / count) }
        for i in covered.bytes.indices where covered.bytes[i] == 0 { set(i, mean[0], mean[1], mean[2], mean[3]) }
        var pixels = Array(bytes)
        SurfaceWearSampler.dilate(&pixels, covered: Array(covered.bytes), size: size, steps: max(4, size / 64))
        _ = bytes.update(fromContentsOf: pixels)
    }

    func png(width: Int, height: Int, srgb: Bool, alpha: Bool) throws -> Data {
        try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(buffer: bytes), width: width, height: height, isSRGB: srgb, preserveAlpha: alpha).get()
    }
}
