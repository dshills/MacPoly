import Foundation
import PolyCore
import PolyEvaluation
import os
import simd

/// Finds the order in which glass, water and honey are drawn, so that near things show the ones behind and inside them.
///
/// Final pictures work it out exactly. The live view never waits for it: a picture uses what is known, or a guess from the boxes,
/// while a background task looks again whenever the camera or a clear object has moved.
final class ClearOrder: @unchecked Sendable {
    /// Objects are drawn from the back in at most this many rounds, each with a new copy, so that near glass shows the glass behind it.
    static let steps = 3
    /// The most rounds when clear objects stand inside each other, like a tube in the perfume of a bottle.
    static let nestedSteps = 6
    /// Finding out which of two objects lies behind the other takes a search index for each mesh. Above this it goes by their centers.
    private static let mostTriangles = 400_000

    /// Objects that are drawn at once, and the part of the picture they cover, from -1 to 1.
    struct Round {
        var instances: [RenderInstance] = []
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
    }

    /// One object of the scene. Objects from geometry nodes can share an ID, so they are counted.
    private struct Name: Hashable { let object: ObjectID, count: Int }
    private struct Pair: Hashable { let far, near: Name }
    /// Whether the one with the farther center is drawn first, and whether one of the two is seen through the other at all.
    private struct Verdict: Equatable { let isBehind, nested: Bool }

    private struct Seen {
        let instance: RenderInstance, name: Name
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        /// Where it starts and ends along the view.
        var near = Double.infinity, far = -Double.infinity
        let center: Double

        init(_ instance: RenderInstance, name: Name, packet: RenderPacket) {
            self.instance = instance
            self.name = name
            let bounds = instance.worldBounds, camera = packet.activeCamera.cameraRelativeViewProjMatrix, forward = packet.activeCamera.forward
            center = simd_dot(bounds.center - packet.cameraPositionWorld, forward)
            var around = false
            for corner in 0..<8 {
                let place = SIMD3(corner & 1 == 0 ? bounds.min.x : bounds.max.x, corner & 2 == 0 ? bounds.min.y : bounds.max.y,
                                  corner & 4 == 0 ? bounds.min.z : bounds.max.z) - packet.cameraPositionWorld
                near = min(near, simd_dot(place, forward))
                far = max(far, simd_dot(place, forward))
                let clip = camera * SIMD4(SIMD3<Float>(place), 1)
                guard clip.w > 1e-4 else { around = true; continue }
                low = simd_min(low, SIMD2(clip.x, clip.y) / clip.w)
                high = simd_max(high, SIMD2(clip.x, clip.y) / clip.w)
            }
            if around { (low, high) = (.init(repeating: -.infinity), .init(repeating: .infinity)) }
        }

        func covers(_ other: Seen) -> Bool { all(low .< other.high) && all(other.low .< high) }

        /// Its box lies completely inside the other's.
        func isInside(_ other: Seen) -> Bool {
            let a = instance.worldBounds, b = other.instance.worldBounds
            return all(a.min .>= b.min) && all(a.max .<= b.max)
        }
    }

    /// What the answers depend on.
    private struct View: Equatable {
        struct Item: Equatable { let name: Name, content: String, place: simd_double4x4 }
        let eye: SIMD3<Double>, camera: simd_float4x4, items: [Item]
    }

    private struct State {
        var known: [Pair: Verdict] = [:]
        var settled: View?, latest: View?
        var working = false
        var indexes: [String: MeshSurfaceIndex] = [:]
        /// For tests and measurements.
        var built = 0
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// Called on a background thread when the live view should be drawn again with a better order.
    private let changed = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(uncheckedState: nil)

    func whenChanged(_ act: (@Sendable () -> Void)?) { changed.withLock { $0 = act } }

    /// How many search indexes were made so far.
    var indexesBuilt: Int { state.withLock { $0.built } }
    var isWorking: Bool { state.withLock { $0.working } }

    /// Puts clear objects into rounds from the back to the front. Objects side by side in the picture share one.
    /// Where two overlap in the picture and in depth, a few lines from the camera tell which one is seen through the other:
    /// the honey through its jar, but a drop on the outside of the jar not. With `later` that happens in the background.
    func rounds(_ instances: [RenderInstance], packet: RenderPacket, later: Bool = false) -> [Round] {
        var counts: [ObjectID: Int] = [:]
        let items = instances.map { instance -> Seen in
            let count = counts[instance.objectID, default: 0]
            counts[instance.objectID] = count + 1
            return Seen(instance, name: Name(object: instance.objectID, count: count), packet: packet)
        }.sorted { $0.center > $1.center }
        guard items.count > 1 else { return items.map { Round(instances: [$0.instance], low: $0.low, high: $0.high) } }
        // Pairs that overlap in the picture, and those of them that boxes alone cannot order. `a` has the farther center.
        var overlaps: [(a: Int, b: Int, open: Bool)] = []
        for b in items.indices {
            for a in 0..<b where items[a].covers(items[b]) { overlaps.append((a, b, items[a].near < items[b].far)) }
        }
        let open = overlaps.filter(\.open).map { ($0.a, $0.b) }
        let answers = open.isEmpty ? [:] : later ? soon(open, items, packet) : settle(open, items, packet)

        // The objects that must be drawn before each one.
        var before = [[Int]](repeating: [], count: items.count), nested = false
        for (a, b, isOpen) in overlaps {
            var isBehind = true
            if isOpen {
                let answer = answers[Pair(far: items[a].name, near: items[b].name)] ?? Self.guess(items[a], items[b])
                isBehind = answer.isBehind
                nested = nested || answer.nested
            }
            if isBehind { before[b].append(a) } else { before[a].append(b) }
        }
        var step = [Int?](repeating: nil, count: items.count), order: [Int] = [], reached = Set<Int>()
        func place(_ i: Int) {
            guard step[i] == nil, reached.insert(i).inserted else { return }
            for other in before[i] { place(other) }
            // Three objects can each lie behind the next in a circle. The one that was reached first then comes last.
            step[i] = (before[i].compactMap { step[$0] }.max() ?? -1) + 1
            order.append(i)
        }
        for i in items.indices { place(i) }
        let count = (step.compactMap { $0 }.max() ?? 0) + 1, most = nested ? Self.nestedSteps : Self.steps
        var rounds = [Round](repeating: Round(), count: min(count, most))
        for i in order {
            // Too many: what stands inside something keeps its own round, and the things farthest away share one.
            let n = nested ? max(0, step[i]! - max(0, count - most)) : min(step[i]!, most - 1)
            rounds[n].instances.append(items[i].instance)
            rounds[n].low = simd_min(rounds[n].low, items[i].low)
            rounds[n].high = simd_max(rounds[n].high, items[i].high)
        }
        return rounds
    }

    /// Until the first real answer: what fits into the other's box stands inside it.
    private static func guess(_ a: Seen, _ b: Seen) -> Verdict {
        if b.isInside(a) { return Verdict(isBehind: false, nested: true) }
        return Verdict(isBehind: true, nested: a.isInside(b))
    }

    // MARK: - Answers

    private static func view(_ items: [Seen], _ packet: RenderPacket) -> View {
        View(eye: packet.cameraPositionWorld, camera: packet.activeCamera.cameraRelativeViewProjMatrix,
             items: items.map { .init(name: $0.name, content: $0.instance.contentKey, place: $0.instance.worldMatrix) })
    }

    /// The last answers, right away. Starts a new search when something has moved and none is running.
    private func soon(_ pairs: [(Int, Int)], _ items: [Seen], _ packet: RenderPacket) -> [Pair: Verdict] {
        let view = Self.view(items, packet)
        let (known, starts) = state.withLockUnchecked { state -> ([Pair: Verdict], Bool) in
            state.latest = view
            // A place that is not a number never equals itself and would be searched for ever.
            let starts = state.settled != view && !state.working && view == view
            if starts { state.working = true }
            return (state.known, starts)
        }
        guard starts else { return known }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let found = self.ask(pairs, items, packet)
            let redraws = self.state.withLockUnchecked { state -> Bool in
                state.working = false
                state.settled = view
                // Another picture was drawn meanwhile. It asks again when it is drawn once more.
                let differs = found.contains { state.known[$0.key] != $0.value } || state.latest != view
                Self.keep(found, items, &state)
                return differs
            }
            if redraws { self.changed.withLock { $0 }?() }
        }
        return known
    }

    /// The exact answers for this view, kept until something moves.
    private func settle(_ pairs: [(Int, Int)], _ items: [Seen], _ packet: RenderPacket) -> [Pair: Verdict] {
        let view = Self.view(items, packet)
        if let known = state.withLockUnchecked({ $0.settled == view ? $0.known : nil }) { return known }
        let found = ask(pairs, items, packet)
        state.withLockUnchecked { state in
            state.settled = view
            Self.keep(found, items, &state)
        }
        return found
    }

    /// Both directions are kept, because the farther one of two changes as the camera goes around them.
    private static func keep(_ found: [Pair: Verdict], _ items: [Seen], _ state: inout State) {
        let names = Set(items.map(\.name))
        state.known = state.known.filter { names.contains($0.key.far) && names.contains($0.key.near) }
        for (pair, verdict) in found {
            state.known[pair] = verdict
            state.known[Pair(far: pair.near, near: pair.far)] = Verdict(isBehind: !verdict.isBehind, nested: verdict.nested)
        }
    }

    private func ask(_ pairs: [(Int, Int)], _ items: [Seen], _ packet: RenderPacket) -> [Pair: Verdict] {
        var found: [Pair: Verdict] = [:]
        func hidden(_ i: Int, by j: Int) -> Double {
            guard let front = packet.meshes[items[j].instance.contentKey], front.triangleCount <= Self.mostTriangles, let index = self.index(of: front) else { return 0 }
            return Self.hidden(items[i].instance, by: items[j].instance, index, packet: packet)
        }
        for (a, b) in pairs {
            // One direction is enough for a thing that clearly stands inside another.
            let verdict: Verdict
            if items[a].isInside(items[b]), hidden(a, by: b) > 0.2 {
                verdict = Verdict(isBehind: true, nested: true)
            } else if items[b].isInside(items[a]), hidden(b, by: a) > 0.2 {
                verdict = Verdict(isBehind: false, nested: true)
            } else {
                let through = hidden(a, by: b), back = hidden(b, by: a)
                verdict = Verdict(isBehind: through >= back, nested: through > 0 || back > 0)
            }
            found[Pair(far: items[a].name, near: items[b].name)] = verdict
        }
        // Indexes of things that are gone or have changed their shape are let go.
        let meshes = Set(items.compactMap { packet.meshes[$0.instance.contentKey]?.renderCacheKey })
        state.withLockUnchecked { state in state.indexes = state.indexes.filter { meshes.contains($0.key) } }
        return found
    }

    /// One index for each shape, kept for the next views.
    private func index(of mesh: EvaluatedRenderMesh) -> MeshSurfaceIndex? {
        let key = mesh.renderCacheKey
        if let ready = state.withLockUnchecked({ $0.indexes[key] }) { return ready }
        guard let made = try? mesh.meshHandle.makeSurfaceIndex().get() else { return nil }
        state.withLockUnchecked { state in
            state.indexes[key] = made
            state.built += 1
        }
        return made
    }

    /// The part of an object that the camera sees through another one, from 0 to 1.
    private static func hidden(_ instance: RenderInstance, by cover: RenderInstance, _ index: MeshSurfaceIndex, packet: RenderPacket) -> Double {
        guard let mesh = packet.meshes[instance.contentKey], mesh.displayMesh.vertexCount > 0 else { return 0 }
        let inverse = cover.worldMatrix.inverse
        guard inverse.isFinite else { return 0 }
        let eye = packet.cameraPositionWorld, forward = packet.activeCamera.forward, flat = packet.activeCamera.orthoWidth != nil
        let count = mesh.displayMesh.vertexCount, lines = min(count, 24)
        var behind = 0
        for i in 0..<lines {
            let point = mesh.displayMesh.vertices[(2 * i + 1) * count / (2 * lines)].position
            let place = instance.worldMatrix.transformPoint(SIMD3(Double(point.x), Double(point.y), Double(point.z)))
            let from = flat ? place - forward * (simd_dot(place - eye, forward)) : eye
            // Distances stay comparable in the space of the cover when the line is measured there.
            let start = inverse.transformPoint(from), end = inverse.transformPoint(place), way = simd_length(end - start)
            guard way > 1e-9, let hit = index.raycast(origin: start, direction: (end - start) / way) else { continue }
            if hit.distance < way * (1 - 1e-4) { behind += 1 }
        }
        return Double(behind) / Double(lines)
    }
}
