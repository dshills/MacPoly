// Standalone checks for the research cage.
import Foundation
import simd

@main enum VolumeChecks {
    static func main() throws {
        typealias P = VolumeCage.Point
        let faces: [VolumeCage.Face] = [[0,1,4],[1,2,4],[2,3,4],[3,0,4]]
        let weight = [0.0,0,0,0,1]
        let cage = try VolumeCage(influence: weight, triangles: faces)
        let flat: [P] = [[-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0],[0,0,0]]
        var bent = flat
        bent[4] = [0.003,0,0.002]
        let solved = try cage.solve(reference: flat, bones: bent)
        precondition(!solved.fallback && abs(solved.positions[4].z) < 0.000003)
        precondition(solved.positions[4].x == 0.003 && solved.positions.prefix(4) == flat.prefix(4))
        let stationary = try cage.solve(reference: flat, bones: flat)
        precondition(stationary.positions == flat)
        var deep = flat
        deep[4].z = -0.012
        let limited = try cage.solve(reference: flat, bones: deep)
        precondition(abs(limited.positions[4].z + 0.009) < 1e-10)
        let turn: (P) -> P = { P($0.x, $0.z, -$0.y) }
        let seated = try cage.solve(reference: flat.map(turn), bones: bent.map(turn), seat: 0.002)
        precondition(seated.positions == bent.map(turn))
        let pair = try VolumeCage(influence: weight + weight, triangles: faces + faces.map { $0 &+ 5 })
        let paired = try pair.solve(reference: flat + flat, bones: deep + bent)
        precondition(paired.positions == limited.positions + solved.positions)
        var inverted = bent
        inverted[4].x = 1.2
        let unsafe = try cage.solve(reference: flat, bones: inverted)
        precondition(unsafe.fallback && unsafe.positions == inverted)
        var wrong = flat
        wrong[0].z += 0.01
        let reverted = try cage.solve(reference: wrong, bones: bent)
        precondition(reverted.fallback && reverted.positions == bent)
        do {
            _ = try VolumeCage(influence: weight, triangles: Array(faces.dropLast()))
            preconditionFailure("Open patch accepted")
        } catch VolumeCage.Failure.invalidPatch {}
        var count = 0
        do {
            _ = try cage.solve(reference: flat, bones: bent) {
                count += 1
                if count == 4 { throw CancellationError() }
            }
            preconditionFailure("Ignored cancellation")
        } catch is CancellationError {}
        let replay = try cage.solve(reference: flat, bones: bent)
        precondition(replay.positions == solved.positions)
        print("Volume correction, tangential retention, fixed boundary, equilibrium, fallback, invalid topology, cancellation and replay passed.")
    }
}
