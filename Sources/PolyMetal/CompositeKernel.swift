import Foundation
import PolyCore

public struct CompositeInput: Hashable, Sendable {
    public let source: String
    public let frameOffset: Int

    public init(_ source: String, frameOffset: Int = 0) {
        self.source = source
        self.frameOffset = frameOffset
    }
}

/// Pixels are row-major, origin at the upper left. Color sockets carry
/// premultiplied Linear Rec.709 unless a conversion is explicit.
public struct CompositeTile: Sendable {
    public let region: FilmRegion
    public let pixels: [SIMD4<Float>]

    public init(region: FilmRegion, pixels: [SIMD4<Float>]) {
        self.region = region
        self.pixels = pixels
    }
}

public protocol CompositeKernel: Sendable {
    /// Inputs follow operation.ports order. Their regions can include a halo.
    /// Return nil to delegate an unsupported operation to the CPU.
    func process(operation: CompositeOperation, inputs: [CompositeTile], region: FilmRegion,
                 canvas: CompositeCanvas, frame: Int) throws -> [SIMD4<Float>]?
}
