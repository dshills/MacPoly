import Accelerate
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import os

/// The buffers of one count. The kernel adds up on the graphics chip how many samples of each pixel see something chosen first.
struct FirstHitCounts {
    /// Words before the counts. The first one counts the dispatches that ran.
    static let header = 64
    /// How many objects and materials are listed, then one bit for each mask, by their numbers in the scene.
    let chosen: any MTLBuffer
    let counts: any MTLBuffer
    let samples: Int
}

/// How many rays one command traces. Long commands can make macOS reset the graphics chip, so the work grows only while commands stay short.
struct MaskPace {
    /// Far below the 100 ms that one command may take, because the next rows can be much harder.
    static let short = 0.012, long = 0.035
    let most: Int
    private(set) var rays: Int
    private(set) var longest = 0.0

    init(most: Int) {
        self.most = max(1, most)
        rays = min(self.most, 64 * 1024)
    }

    mutating func took(_ seconds: Double) {
        longest = max(longest, seconds)
        if seconds > Self.long { rays = max(1, Int(Double(rays) * max(0.1, Self.short / seconds))) } else if seconds < Self.short { rays = min(most, rays * 2) }
    }
}

/// What tests look at and disturb.
struct MaskHooks {
    /// Seconds that each command took on the graphics chip.
    var took: ((Double) -> Void)?
    /// Changes a finished count before it is held against the second one. Receives the try, from 0, and the counts of the first mask.
    var disturb: ((Int, UnsafeMutablePointer<UInt32>) -> Void)?
}

extension MetalPathTracer {
    static let coverageSamples = 16
    /// How often rows are counted when the two counts differ.
    static let maskTries = 4
    /// Masks counted together. Each has a bit in the kernel, and more would only take memory.
    private static let masksAtOnce = 8

    /// How much of each pixel the chosen objects or materials cover, from 0 to 1, for each mask.
    /// Traces only what the camera sees first, with the lens of the picture. `scene` receives the moment of the shutter from 0 to 1.
    /// - Parameter isStill: The scene is the same at every moment, so it is asked for once.
    func coverage(_ masks: Set<CompositeMaskRequest>, width: Int, height: Int, region: FilmRegion?, lens: PathTracerSettings, isStill: Bool, hooks: MaskHooks = .init(),
                  cancelled: @Sendable () -> Bool, scene: (Double) throws -> RenderPacket) throws -> [String: [Float]] {
        // Names are hashes, so chosen identities could make two of them equal.
        guard Set(masks.map(\.pass)).count == masks.count else { throw CompositeError("Two masks cannot be told apart. Choose their objects or materials again.") }
        let area = region ?? FilmRegion(x: 0, y: 0, width: width, height: height), all = Array(masks), samples = Self.coverageSamples
        let lens = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, apertureFStop: lens.apertureFStop, focusDistance: lens.focusDistance)
        var result: [String: [Float]] = [:]
        for first in stride(from: 0, to: all.count, by: Self.masksAtOnce) {
            let some = Array(all[first..<min(all.count, first + Self.masksAtOnce)])
            var planes = some.map { _ in [Float](repeating: 0, count: width * height) }
            for start in stride(from: 0, to: samples, by: isStill ? samples : 1) {
                guard !cancelled() else { throw CancellationError() }
                let packet = try scene((Double(start) + 0.5) / Double(samples))
                guard !packet.hasBlockingErrors else { throw PolyMetalError.commandExecutionFailed("The evaluated frame has blocking diagnostics.") }
                try count(some, in: packet, width: width, height: height, area: area, lens: lens, samples: start..<(isStill ? samples : start + 1), into: &planes, hooks: hooks, cancelled: cancelled)
            }
            for (mask, plane) in zip(some, planes) { result[mask.pass] = plane }
        }
        return result
    }

    private func count(_ masks: [CompositeMaskRequest], in packet: RenderPacket, width: Int, height: Int, area: FilmRegion, lens: PathTracerSettings, samples: Range<Int>,
                       into planes: inout [[Float]], hooks: MaskHooks, cancelled: @Sendable () -> Bool) throws {
        let pixels = area.width * area.height, size = (FirstHitCounts.header + pixels * masks.count) * 4, table = Self.chosen(masks, in: packet)
        let lease = try resourceCache.resourceBroker.acquire(.init(cpuScratchBytes: table.count * 8, gpuResidencyBytes: size * 2 + table.count * 8), priority: .background,
                                                             documentID: packet.documentID)
        defer { lease.release() }
        func buffer(_ bytes: Int) throws -> any MTLBuffer {
            guard bytes <= device.maxBufferLength, let made = device.makeBuffer(length: bytes, options: .storageModeShared) else {
                throw PolyMetalError.commandExecutionFailed("There is not enough memory for the mask. Choose a smaller picture.")
            }
            made.label = "MacPoly.PT.Mask"
            return made
        }
        let chosen = try buffer(table.count * 8)
        table.withUnsafeBytes { chosen.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let recovery = TraceRecovery(wait: recoveryWait)
        let encode = try firstHits(packet: packet, width: width, height: height, area: area, lens: lens, recovery: recovery, isCancelled: cancelled)
        let dense = packet.instanceBatches.contains { (packet.meshes[$0.prototype.contentKey]?.triangleCount ?? 0) >= 100_000 }
        // Only first hits, as in the check of the tracer, so at most the same work goes into one command buffer.
        let most = dense ? 64 * 64 : (packet.calibratedLighting ? 192 * 192 : 384 * 384) * 8
        let log = Logger(subsystem: "com.macpoly", category: "Render")
        // A command buffer can succeed and still have lost hits. So everything is counted twice, and both counts must agree.
        let counted: any MTLBuffer = try recovery.run(cancelled: cancelled) {
            try autoreleasepool {
                let twice = try [buffer(size), buffer(size)], words = twice.map { $0.contents().assumingMemoryBound(to: UInt32.self) }
                // Also after a reset everything starts from zero.
                for word in words { memset(word, 0, size) }
                var open = [0..<area.height]
                for attempt in 0..<Self.maskTries {
                    if attempt > 0 {
                        log.warning("Counting \(open.reduce(0) { $0 + $1.count }) rows of a mask again, because two counts differed")
                        for word in words {
                            word.pointee = 0
                            for m in masks.indices { for rows in open { memset(word + FirstHitCounts.header + m * pixels + rows.lowerBound * area.width, 0, rows.count * area.width * 4) } }
                        }
                    }
                    let dispatches = try trace(open, pace: MaskPace(most: attempt == 0 ? most : 64 * 64), area: area, samples: samples, chosen: chosen, twice: twice, encode: encode, hooks: hooks, cancelled: cancelled)
                    hooks.disturb?(attempt, words[0] + FirstHitCounts.header)
                    guard words.allSatisfy({ $0.pointee == dispatches }) else { continue }
                    open = open.flatMap { rows in
                        rows.filter { y in
                            masks.indices.contains { m in
                                let at = FirstHitCounts.header + m * pixels + y * area.width
                                return memcmp(words[0] + at, words[1] + at, area.width * 4) != 0
                            }
                        }
                    }.reduce(into: [Range<Int>]()) { runs, y in
                        if let last = runs.last, last.upperBound == y { runs[runs.count - 1] = last.lowerBound..<y + 1 } else { runs.append(y..<y + 1) }
                    }
                    if open.isEmpty { return twice[0] }
                }
                throw CompositeError("The graphics chip gave a different mask each time, so none is shown. Try again. If it keeps happening, restart the Mac.")
            }
        }
        recovery.progress()
        let counts = counted.contents().assumingMemoryBound(to: UInt32.self) + FirstHitCounts.header
        var share = 1 / Float(Self.coverageSamples), line = [Float](repeating: 0, count: area.width)
        for m in masks.indices {
            planes[m].withUnsafeMutableBufferPointer { plane in
                for y in 0..<area.height {
                    let to = plane.baseAddress! + (area.y + y) * width + area.x
                    vDSP_vfltu32(counts + m * pixels + y * area.width, 1, &line, 1, vDSP_Length(area.width))
                    vDSP_vsma(line, 1, &share, to, 1, to, 1, vDSP_Length(area.width))
                }
            }
        }
    }

    /// Counts some rows into both buffers. Returns how many dispatches each buffer must have seen.
    private func trace(_ bands: [Range<Int>], pace: MaskPace, area: FilmRegion, samples: Range<Int>, chosen: any MTLBuffer, twice: [any MTLBuffer],
                       encode: (any MTLCommandBuffer, Range<Int>, Int, FirstHitCounts) throws -> Void, hooks: MaskHooks, cancelled: @Sendable () -> Bool) throws -> UInt32 {
        var dispatches: UInt32 = 0
        let paced = OSAllocatedUnfairLock(initialState: pace)
        var flight = TraceFlight<any MTLCommandBuffer>(serial: pace.most <= 64 * 64, commit: { $0.commit() }) { [self] commands in
            try finish(commands) { "Mask at \(area.width)×\(area.height): \($0)" }
            let seconds = max(0, commands.gpuEndTime - commands.gpuStartTime)
            paced.withLock { $0.took(seconds) }
            hooks.took?(seconds)
        }
        defer { withExtendedLifetime((chosen, twice)) { flight.close() } }
        for band in bands {
            var row = band.lowerBound
            while row < band.upperBound {
                let end = min(band.upperBound, row + max(1, paced.withLock { $0.rays } / (samples.count * area.width)))
                var start = samples.lowerBound
                while start < samples.upperBound {
                    // A row that is too much for one command takes its samples in turns.
                    let step = min(samples.upperBound - start, max(1, paced.withLock { $0.rays } / ((end - row) * area.width)))
                    dispatches += 1
                    for counts in twice {
                        guard let commands = commandQueue.makeCommandBuffer() else { throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for a mask.") }
                        commands.label = "MacPoly.PT.Mask"
                        try encode(commands, row..<end, start, FirstHitCounts(chosen: chosen, counts: counts, samples: step))
                        try flight.submit(commands, cancelled: cancelled)
                    }
                    start += step
                }
                row = end
            }
        }
        try flight.drain()
        let longest = paced.withLock { $0.longest }
        Logger(subsystem: "com.macpoly", category: "Render").info("Mask \(area.width)x\(area.height): \(dispatches * 2) commands, longest \(longest * 1000) ms")
        return dispatches
    }

    /// The list that the kernel reads. Number 0 stands for no object or material.
    private static func chosen(_ masks: [CompositeMaskRequest], in packet: RenderPacket) -> [SIMD2<UInt32>] {
        let objects = masks.reduce(into: Set<ObjectID>()) { $0.formUnion($1.objects) }
        var numbers: [(ObjectID, Range<UInt32>)] = packet.pickIDToObjectID.filter { objects.contains($0.value) }.map { ($0.value, $0.key..<$0.key + 1) }
        for batch in packet.instanceBatches where objects.contains(batch.prototype.objectID) {
            guard let first = batch.placements.first?.pickID else { continue }
            numbers.append((batch.prototype.objectID, first..<first + UInt32(batch.placements.count)))
        }
        // Slots of the tracer are the sorted materials, counted from 1.
        let slots = packet.materials.keys.sorted(), shown = masks.map { $0.objects.isEmpty ? packet.materials(showing: $0.materials) : [] }
        let objectCount = Int(numbers.map(\.1.upperBound).max() ?? 0), materialCount = slots.count + 1
        var table = [SIMD2<UInt32>](repeating: .zero, count: 1 + max(objectCount, materialCount))
        table[0] = [UInt32(objectCount), UInt32(materialCount)]
        for (m, mask) in masks.enumerated() {
            let bit: UInt32 = 1 << UInt32(m)
            for (id, range) in numbers where mask.objects.contains(id) { for number in range where number != 0 { table[1 + Int(number)].x |= bit } }
            for (i, slot) in slots.enumerated() where shown[m].contains(slot) { table[2 + i].y |= bit }
        }
        return table
    }
}
