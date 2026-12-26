import Foundation
import os
import PolyCore
import PolyEvaluation

/// How smooth the smoothest parts of a roughness picture are, so that a floor with puddles counts as shiny and plain wood does not.
/// Pictures are read once, away from the frame that asks.
final class ShineMap: Sendable {
    private let image: ImageResource
    private let state = OSAllocatedUnfairLock<(started: Bool, smoothest: Float?)>(initialState: (false, nil))
    private static let queue = DispatchQueue(label: "com.macpoly.shine", qos: .utility)
    private static let known = OSAllocatedUnfairLock<[String: Float]>(initialState: [:])

    init(_ image: ImageResource) { self.image = image }

    /// Nil until the picture was read.
    var smoothest: Float? {
        if let value = state.withLock({ $0.smoothest }) { return value }
        if let value = Self.known.withLock({ $0[image.sha256] }) {
            state.withLock { $0.smoothest = value }
            return value
        }
        guard state.withLock({ let first = !$0.started; $0.started = true; return first }) else { return nil }
        Self.queue.async { [self] in
            let value = Self.read(image)
            Self.known.withLock { $0[image.sha256] = value }
            state.withLock { $0.smoothest = value }
        }
        return nil
    }

    /// For finished pictures, which cannot wait for a next frame.
    static func finishReading() { queue.sync {} }
    /// Runs once everything asked for so far was read.
    static func whenRead(_ body: @escaping @Sendable @MainActor () -> Void) { queue.async { Task { @MainActor in body() } } }

    /// A few stray pixels do not make a surface shiny, so one part in a hundred has to be this smooth.
    static func read(_ image: ImageResource) -> Float {
        guard let map = try? SurfaceDataMap(image) else { return 1 }
        let columns = min(map.width, 96), rows = min(map.height, 96)
        guard columns > 0, rows > 0 else { return 1 }
        var values: [Float] = []
        for y in 0..<rows {
            for x in 0..<columns { values.append(map.value(at: SIMD2((Float(x) + 0.5) / Float(columns), (Float(y) + 0.5) / Float(rows))).y) }
        }
        values.sort()
        return values[values.count / 100]
    }
}
