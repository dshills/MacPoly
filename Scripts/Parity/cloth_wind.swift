import Foundation
import PolyCore
@testable import PolyEvaluation

/// Simulate a one-metre sheet at 24 fps. Save the actual final positions in
/// row-major order, first free and then pinned across the first row.
let n = 12
var points = [SIMD3<Double>](), faces = [[Int]]()
for j in 0...n {
    for i in 0...n { points.append([Double(i) / Double(n) - 0.5, 0, Double(j) / Double(n) - 0.5]) }
}
for j in 0..<n {
    for i in 0..<n {
        let a = j * (n + 1) + i
        faces.append([a, a + n + 1, a + n + 2, a + 1])
    }
}
var physics = ObjectPhysics(kind: .cloth, mass: 0.1)
physics.fabric.airDrag = 0.8
physics.fabric.selfCollision = false
physics.linearDamping = 0
var output = [[SIMD3<Double>]]()
for pins in [[], Array(0...n)] {
    var times = [Double]()
    for _ in 0..<3 {
        var body = try ClothBody(name: "Silk", positions: points, faces: faces, isSoft: false, settings: physics,
                                 pinned: pins, iterations: 4)
        let targets = pins.map { points[$0] }
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<12 {
            try body.step(1 / 24.0, obstacles: [], pinTargets: targets, gravity: [0, -9.81, 0], wind: [0, 6, 0])
        }
        times.append(ProcessInfo.processInfo.systemUptime - start)
        if times.count == 1 { output.append(body.positions) }
    }
    let heights = output.last!.map(\.y)
    print("WIND pinned", pins.count, "median", times.sorted()[1], "spread", heights.max()! - heights.min()!,
          "mean", heights.reduce(0, +) / Double(heights.count))
}
try JSONEncoder().encode(output).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
