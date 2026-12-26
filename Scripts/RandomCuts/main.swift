import Foundation
import PolyGeometry

// random-cuts <first seed> <count> [smallest cases to write out]
// random-cuts show <seed> [smallest]: one case, and where its results are open
// random-cuts time: how long cuts of large meshes take
func show(_ c: RandomCuts.Case) {
    print("\(c.family.rawValue)  \(c)\n  \(RandomCuts.check(c).map(\.description).joined(separator: "\n  "))")
    guard let a = c.a.make(), let b = c.b.make() else { return }
    for (name, operation) in RandomCuts.operations {
        var made: PGMeshRef?
        let status = pg_mesh_boolean(a, b, c.placement, operation, &made, nil)
        guard let made else { print("  \(name): status \(status.rawValue)"); continue }
        let m = RandomCuts.measure(made)
        print("  \(name): \(m.faces) faces, volume \(m.volume)")
        for g in m.gaps { print("    open from \(g.0) to \(g.1)") }
        pg_mesh_release(made)
    }
}
switch CommandLine.arguments.dropFirst().first {
case "show":
    let seed = CommandLine.arguments.count > 2 ? UInt64(CommandLine.arguments[2]) ?? 1 : 1, c = RandomCuts.make(seed)
    show(c)
    if CommandLine.arguments.last == "smallest", let fault = RandomCuts.check(c).first { show(RandomCuts.reduce(c, keeping: fault)) }
    exit(0)
case "time":
    for around in [64, 256, 512] {
        let big = RandomCuts.Shape(kind: .sphere, size: SIMD3(1, 1, 1), around: around, rings: around / 2)
        let cutters: [(String, RandomCuts.Shape, SIMD3<Double>)] = [
            ("box", .init(kind: .box, size: SIMD3(1, 1, 1)), SIMD3(0.7, 0.1, 0.05)),
            ("same sphere, moved", big, SIMD3(0.4, 0.3, 0.2))]
        for (name, cutter, move) in cutters {
            guard let a = big.make(), let b = cutter.make() else { continue }
            defer { pg_mesh_release(a); pg_mesh_release(b) }
            let place = RandomCuts.Case(a: big, b: cutter, turn: SIMD3(10, 20, 30), move: move).placement
            var best = Double.infinity, faces = 0, status = PG_OK
            for _ in 0..<3 {
                var made: PGMeshRef?
                let start = DispatchTime.now().uptimeNanoseconds
                status = pg_mesh_boolean(a, b, place, PG_BOOL_DIFFERENCE, &made, nil)
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                if let made { faces = pg_mesh_face_count(made); pg_mesh_release(made) }
            }
            print("sphere with \(pg_mesh_face_count(a)) faces minus \(name): \(String(format: "%.1f", best)) ms, \(faces) faces, status \(status.rawValue)")
        }
    }
    exit(0)
case "plane":
    let numbers = CommandLine.arguments.compactMap { UInt64($0) }, first = numbers.first ?? 1, count = numbers.dropFirst().first ?? 1000
    guard count > 0, first <= UInt64.max - max(count, 4) else {
        print("Choose a positive count and a representable seed range.")
        exit(2)
    }
    let lock = NSLock(), began = Date()
    var broken: [(RandomPlaneCuts.Case, [RandomCuts.Fault])] = [], slowest = (time: 0.0, seed: first)
    DispatchQueue.concurrentPerform(iterations: 4) { t in
        for seed in stride(from: first + UInt64(t), to: first + count, by: 4) {
            let start = Date(), c = RandomPlaneCuts.make(seed), faults = RandomPlaneCuts.check(c), time = Date().timeIntervalSince(start)
            lock.withLock {
                if time > slowest.time { slowest = (time, seed) }
                if !faults.isEmpty { broken.append((c, faults)) }
            }
        }
    }
    broken.sort { $0.0.seed < $1.0.seed }
    let refused = broken.filter { $0.1.allSatisfy { $0.rule == .refused } }.count
    print("planes, seeds \(first) to \(first + count - 1), \(String(format: "%.1f", Date().timeIntervalSince(began))) s, slowest seed \(slowest.seed) \(String(format: "%.2f", slowest.time)) s")
    print("cases with a fault: \(broken.count)\n  a broken mesh handed out as a good one: \(broken.count - refused)\n  only refused: \(refused)")
    for f in RandomPlaneCuts.Family.allCases { print("  \(f.rawValue): " + RandomPlaneCuts.Body.allCases.map { b in "\(b.rawValue) \(broken.filter { $0.0.family == f && $0.0.body == b }.count)" }.joined(separator: ", ")) }
    for rule in RandomCuts.Rule.allCases { print("  \(rule.rawValue): " + RandomPlaneCuts.operations.map { op in "\(op) \(broken.filter { $0.1.contains(.init(operation: op, rule: rule)) }.count)" }.joined(separator: ", ")) }
    for (c, faults) in broken.prefix(40) { print("seed \(c.seed), \(c)\n  \(faults.map(\.description).joined(separator: "\n  "))") }
    exit(0)
default: break
}
let arguments = CommandLine.arguments.dropFirst().compactMap { UInt64($0) }
let first = arguments.first ?? 1, count = arguments.dropFirst().first ?? 1000, examples = Int(arguments.dropFirst(2).first ?? 12)
let threads = 4, lock = NSLock()
var broken: [(UInt64, RandomCuts.Case, [RandomCuts.Fault])] = [], tried: [String: Int] = [:]
var slowest = (time: 0.0, seed: first)
let began = Date()
DispatchQueue.concurrentPerform(iterations: threads) { t in
    var seed = first + UInt64(t)
    while seed < first + count {
        let start = Date(), c = RandomCuts.make(seed), faults = RandomCuts.check(c)
        lock.withLock {
            let time = Date().timeIntervalSince(start)
            if time > slowest.time { slowest = (time, seed) }
            tried[c.family.rawValue, default: 0] += 1
            if !faults.isEmpty { broken.append((seed, c, faults)) }
        }
        seed += UInt64(threads)
    }
}
broken.sort { $0.0 < $1.0 }
func percent(_ n: Int, _ of: Int) -> String { of == 0 ? "-" : String(format: "%d (%.2f%%)", n, 100 * Double(n) / Double(of)) }
print("seeds \(first) to \(first + count - 1), \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
print("slowest: seed \(slowest.seed), all operations \(String(format: "%.2f", slowest.time)) s")
let refusals: Set<RandomCuts.Rule> = [.refused, .pinched]
let pinchedOnly = broken.filter { $0.2.allSatisfy { $0.rule == .pinched } }
broken.removeAll { $0.2.allSatisfy { $0.rule == .pinched } }
print("cases with a fault: \(percent(broken.count, Int(count)))")
print("  a broken mesh handed out as a good one: \(percent(broken.filter { $0.2.contains { !refusals.contains($0.rule) } }.count, Int(count)))")
print("  only refused, without need: \(percent(broken.filter { $0.2.allSatisfy { refusals.contains($0.rule) } }.count, Int(count)))")
print("not counted, refused because the true result touches itself: \(percent(pinchedOnly.count, Int(count)))\n")
print("by situation")
for f in RandomCuts.Family.allCases { print("  \(f.rawValue): \(percent(broken.filter { $0.1.family == f }.count, tried[f.rawValue] ?? 0)) of \(tried[f.rawValue] ?? 0)") }
print("\nby shapes")
var pairs: [String: Int] = [:]
for b in broken { pairs["\(b.1.a.kind.rawValue) with \(b.1.b.kind.rawValue)", default: 0] += 1 }
for (k, n) in pairs.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) { print("  \(k): \(n)") }
print("\nby rule and operation, cases")
for rule in RandomCuts.Rule.allCases {
    let n = RandomCuts.operations.map { op in "\(op.0) \(broken.filter { $0.2.contains(.init(operation: op.0, rule: rule)) }.count)" }
    print("  \(rule.rawValue): \(n.joined(separator: ", "))")
}
let typed = broken.filter { b in (0..<3).allSatisfy { let v = b.1.a.size[$0] * 20; return abs(v - v.rounded()) < 1e-9 } }
print("\nwith sizes as a person types them: \(typed.count)")
print("\nfailing seeds: \(broken.map { String($0.0) }.joined(separator: " "))\n")
print("smallest cases")
var seen: [String: Int] = [:], left = examples
for (seed, c, faults) in broken where left > 0 {
    let key = "\(c.family.rawValue) \(faults[0].operation) \(faults[0].rule.rawValue)"
    if seen[key, default: 0] >= 1 { continue }
    seen[key, default: 0] += 1
    left -= 1
    let small = RandomCuts.reduce(c, keeping: faults[0])
    print("seed \(seed), \(c.family.rawValue)\n  \(c)\n  \(faults.map(\.description).joined(separator: "\n  "))\n  smallest: \(small)\n  \(RandomCuts.check(small).map(\.description).joined(separator: "\n  "))")
}
