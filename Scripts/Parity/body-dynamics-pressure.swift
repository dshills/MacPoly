// Disposable M10 pressure study. Positions and displacements along a posed normal, in metres.
import Foundation

struct LayerPressure {
    enum Failure: Error { case invalidStack }
    enum Kind: String, CaseIterable {
        case shirt, blouse, lining, loose, overlap

        // Numerical compliance for this experiment, not a material measurement.
        var mobility: Double {
            switch self {
            case .shirt: 0.56
            case .blouse: 0.74
            case .lining: 0.32
            case .loose: 0.85
            case .overlap: 0.45
            }
        }
        var spacing: Double {
            switch self {
            case .shirt, .blouse: 0
            case .lining: 0.0014
            case .loose: 0.004
            case .overlap: 0.0028
            }
        }
        var follow: Double {
            switch self {
            case .shirt, .blouse: 1
            case .lining: 0.86
            case .loose: 0.40
            case .overlap: 0.62
            }
        }
    }

    struct Layer {
        let kind: Kind
        let height: Double
        let clearance: Double
        let coverage: Double
    }

    struct Response {
        let body: Double
        let moves: [Double]
        let passes: Int
        let residual: Double
        let fallback: Bool
    }

    // Layers arrive inside first. Solve from the current pose every time. Each
    // adjacent pair applies equal and opposite loads. Per-layer mobility sets
    // how much of that load becomes travel. Read only the preceding iteration.
    static func solve(_ layers: [Layer], mobility: Double, strength: Double = 1,
                      limit: Int = 32, check: () throws -> Void = { try Task.checkCancellation() }) throws -> Response {
        try check()
        guard (0...1).contains(mobility), (0...1).contains(strength), (1...32).contains(limit),
              layers.count <= 4, Set(layers.map(\.kind)).count == layers.count,
              layers.allSatisfy({ $0.height.isFinite && abs($0.height) <= 1 &&
                  (0...0.03).contains($0.clearance) && (0...1).contains($0.coverage) }),
              layers.dropFirst().allSatisfy({ $0.kind != .shirt && $0.kind != .blouse }) else {
            throw Failure.invalidStack
        }
        let count = layers.count
        let zero = [Double](repeating: 0, count: count)
        guard count > 0 && strength > 0 else {
            return .init(body: 0, moves: zero, passes: 0, residual: 0, fallback: false)
        }
        let height = [0] + layers.map(\.height)
        let compliance = [mobility] + layers.map { $0.kind.mobility }
        var x = [Double](repeating: 0, count: count + 1)
        var residual = 0.0
        for pass in 1...limit {
            try check()
            var load = [Double](repeating: 0, count: count + 1)
            for i in layers.indices {
                let gap = height[i+1] + x[i+1] - height[i] - x[i]
                let force = max(0, layers[i].clearance - gap) * strength * layers[i].coverage
                load[i] -= force
                load[i+1] += force
            }
            residual = 0
            for i in x.indices {
                let cap = i == 0 ? 0.0015 : 0.0025
                let target = min(cap, max(-cap, compliance[i] * load[i]))
                let change = 0.34 * (target - x[i])
                x[i] += change
                residual = max(residual, abs(change))
            }
            if residual <= 1e-8 {
                try check()
                return .init(body: x[0], moves: Array(x.dropFirst()), passes: pass, residual: residual, fallback: false)
            }
        }
        return .init(body: 0, moves: zero, passes: limit, residual: residual, fallback: true)
    }
}
