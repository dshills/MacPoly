import Foundation

@main enum PressureChecks {
    static func main() throws {
        typealias P = LayerPressure
        let shirt = P.Layer(kind: .shirt, height: 0.004, clearance: 0.005, coverage: 1)
        let lining = P.Layer(kind: .lining, height: 0.005, clearance: 0.0014, coverage: 1)
        let loose = P.Layer(kind: .loose, height: 0.007, clearance: 0.004, coverage: 1)
        let overlap = P.Layer(kind: .overlap, height: 0.009, clearance: 0.0028, coverage: 1)
        let stack = [shirt,lining,loose,overlap]
        let solo = try P.solve([shirt], mobility: 0.4)
        let analytic = 0.001 / (1 + 0.4 + P.Kind.shirt.mobility)
        precondition(abs(solo.body + analytic * 0.4) < 1e-7)
        precondition(abs(solo.moves[0] - analytic * P.Kind.shirt.mobility) < 1e-7)
        let off = try P.solve(stack, mobility: 0.4, strength: 0)
        let empty = try P.solve([], mobility: 0.4)
        let clear = try P.solve([.init(kind: .shirt,height: 0.008,clearance: 0.005,coverage: 1)],mobility: 0.4)
        precondition(empty.body == 0 && off.body == 0 && off.moves == [0,0,0,0] && clear.body == 0)
        let pinned = try P.solve(stack, mobility: 0)
        precondition(pinned.body == 0 && !pinned.fallback)
        let stopped = try P.solve(stack, mobility: 0.4, limit: 1)
        precondition(stopped.fallback && stopped.body == 0 && stopped.moves == off.moves)
        var calls = 0
        do {
            _ = try P.solve(stack, mobility: 0.4) {
                calls += 1
                if calls == 4 { throw CancellationError() }
            }
            preconditionFailure("Partial answer on cancellation")
        } catch is CancellationError {}
        for invalid in [[shirt,shirt], [shirt,.init(kind: .loose,height: .nan,clearance: 0,coverage: 1)]] {
            do {
                _ = try P.solve(invalid, mobility: 0.4)
                preconditionFailure("Invalid layer accepted")
            } catch P.Failure.invalidStack {}
        }
        let full = try P.solve(stack, mobility: 0.4)
        let swapped = try P.solve([shirt,lining,
            .init(kind: .overlap,height: 0.007,clearance: 0.0028,coverage: 1),
            .init(kind: .loose,height: 0.009,clearance: 0.004,coverage: 1)], mobility: 0.4)
        precondition(full.moves != swapped.moves && !full.fallback && !swapped.fallback)
        let replay = try P.solve(stack, mobility: 0.4)
        precondition(replay.body == full.body && replay.moves == full.moves)
        print("Release, support, no pressure, invalid input, cancellation, iteration limit, ordering and replay passed.")
        print("Body shift (mm)",full.body * 1000,"layers",full.moves.map { $0 * 1000 },"passes",full.passes)
        for step in 0...20 {
            let r = try P.solve(stack,mobility: 0.4,strength: Double(step)/20)
            precondition(!r.fallback)
            print(step,r.body*1000,r.moves.map {String($0*1000)}.joined(separator:" "))
        }
    }
}
