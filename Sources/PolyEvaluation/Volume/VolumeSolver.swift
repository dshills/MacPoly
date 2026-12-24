import Foundation
import os
import PolyCore
import PolyGeometry
import simd

/// Runs the gas solver over the frames of one bake.
struct VolumeSolver {
    private let setup: VolumeSetup
    private let threads: Int
    private let placesAlways: Bool

    /// The result is the same for every number of threads, and with `placesAlways`, which also places what stands still again.
    init(_ setup: VolumeSetup, threads: Int = ProcessInfo.processInfo.activeProcessorCount, placesAlways: Bool = false) {
        self.placesAlways = placesAlways
        self.setup = setup
        self.threads = max(1, threads)
    }

    /// Each frame shows the gas as it stands then, so the first one is empty. `inputs` goes into the bake.
    func bake(inputs: String, limit: Int, progress: (Double) -> Void) throws -> VolumeBake {
        let settings = setup.settings, d = setup.dimensions, frames = settings.frameCount
        var writer = try VolumeBake.Writer(dimensions: d, fps: setup.fps, startFrame: settings.startFrame, frameCount: frames, inputs: inputs, limit: limit)
        var shapes = try VolumeShapes(setup)
        var now = try shapes.frame(settings.startFrame)
        let cell = now.cell, grid = try Grid(setup, cell: cell, threads: threads)
        var cells = [UInt32](repeating: 0, count: Int(d.x) * Int(d.y) * Int(d.z))
        try cells.withUnsafeBytes { try writer.append($0) }
        progress(1 / Double(frames))

        // The most cells that the gas crosses per second, which decides how finely the next frame is cut up.
        var rate = 0.0, standing: [Bool]?
        // What stops has to be placed once more, or it would keep the speed it had.
        var hasSpeed = false
        let seconds = 1 / setup.fps, smallest = simd_reduce_min(cell)
        for index in 1..<max(1, frames) {
            let frame = settings.startFrame + index
            let next = try shapes.frame(frame)
            let moving = zip(now.shapes, next.shapes).map { $0.topology != $1.topology || $0.points != $1.points }
            let moves = moving.contains(true)
            let active = setup.emitters.map { ($0.startFrame ?? .min) <= frame - 1 && frame - 1 <= ($0.endFrame ?? .max) }
            var farthest = 0.0
            for (a, b) in zip(now.shapes, next.shapes) where a.topology == b.topology && a.points != b.points {
                for (p, q) in zip(a.points, b.points) { farthest = max(farthest, simd_reduce_max(simd_abs(q - p))) }
            }
            let blown = setup.emitters.map { abs($0.speed) }.max()! * seconds / smallest
            let pushed = (abs(settings.buoyancy) + abs(settings.turbulence)) * seconds * seconds / smallest
            // Gas may cross two cells per step. Something that moves may cross one, or it would jump over the gas.
            let steps = max(1, min(16, Int((max(rate * seconds, blown) + pushed) / 2) + 1), min(32, Int(min(farthest, 32).rounded(.up))))
            for step in 0..<steps {
                if standing != active || moves || hasSpeed || placesAlways {
                    try grid.place(now, next, topologies: shapes.topologies, share: Double(step + 1) / Double(steps), seconds: seconds, active: active)
                    (standing, hasSpeed) = (active, moves)
                }
                rate = try grid.step(seconds: seconds / Double(steps), time: (Double(index - 1) + Double(step) / Double(steps)) * seconds, up: next.up)
            }
            try grid.write(&cells)
            try cells.withUnsafeBytes { try writer.append($0) }
            now = next
            progress(Double(index + 1) / Double(frames))
        }
        try Task.checkCancellation()
        return try writer.finish()
    }

    /// Owns the kernel's memory. One thread drives it, and the passes spread over all of them.
    private final class Grid {
        private let gas: OpaquePointer
        private let setup: VolumeSetup
        private let cell: SIMD3<Double>
        private let slices: Int, threads: Int

        init(_ setup: VolumeSetup, cell: SIMD3<Double>, threads: Int) throws {
            let s = setup.settings, d = setup.dimensions
            var settings = PGGasSettings()
            (settings.nx, settings.ny, settings.nz) = (d.x, d.y, d.z)
            settings.cell = (Float(cell.x), Float(cell.y), Float(cell.z))
            let sides: [GasSettings.Side] = [.left, .right, .bottom, .top, .back, .front]
            settings.openSides = sides.enumerated().reduce(0) { $0 | (s.openSides.contains($1.element) ? 1 << UInt32($1.offset) : 0) }
            (settings.buoyancy, settings.weight, settings.swirl) = (Float(s.buoyancy), Float(s.weight), Float(s.swirl))
            (settings.turbulence, settings.fade, settings.cooling, settings.burn) = (Float(s.turbulence), Float(s.fade), Float(s.cooling), Float(s.burn))
            settings.seed = s.seed
            var pointer: OpaquePointer?
            let status = pg_gas_create(&settings, &pointer)
            guard status == PG_OK, let pointer else {
                throw SimulationCacheError(status == PG_ERR_OUT_OF_MEMORY ? "There is not enough memory for this many cells. Use a lower detail."
                    : "The box is too small or too large in the scene to hold smoke. Check the scale of the object.")
            }
            gas = pointer
            self.setup = setup
            self.cell = cell
            self.threads = threads
            // More slices than threads, because the cells with smoke are never spread evenly. Cancel waits for one slice, so
            // none may be large, also on one thread.
            slices = min(Int(d.z), max(64, threads * 2))
        }

        deinit { pg_gas_destroy(gas) }

        private func check(_ status: PGStatus) throws {
            guard status == PG_OK else {
                throw SimulationCacheError(status == PG_ERR_OUT_OF_MEMORY ? "There is not enough memory for this many cells. Use a lower detail."
                    : "The smoke became unstable. Lower the rise, swirl and turbulence, or the speed of what moves through it.")
            }
        }

        @discardableResult
        private func pass(_ pass: PGGasPass, into cells: UnsafeMutableRawPointer? = nil) throws -> Double {
            try Task.checkCancellation()
            let depth = Int(setup.dimensions.z), slices = slices
            if threads == 1 {
                var most = 0.0
                for slice in 0..<slices {
                    var value = 0.0
                    try Task.checkCancellation()
                    try check(pg_gas_pass(gas, pass, Int32(slice * depth / slices), Int32((slice + 1) * depth / slices), cells, &value))
                    most = max(most, value)
                }
                return most
            }
            nonisolated(unsafe) let gas = gas, cells = cells
            let state = OSAllocatedUnfairLock(initialState: (most: 0.0, status: PG_OK, stops: false))
            DispatchQueue.concurrentPerform(iterations: slices) { slice in
                // Only the calling thread belongs to the task, and it always takes part.
                if Task.isCancelled { state.withLock { $0.stops = true } }
                guard !state.withLock({ $0.stops }) else { return }
                var value = 0.0
                let status = pg_gas_pass(gas, pass, Int32(slice * depth / slices), Int32((slice + 1) * depth / slices), cells, &value), found = value
                state.withLock {
                    $0.most = max($0.most, found)
                    if status != PG_OK { $0.status = status }
                }
            }
            let result = state.withLock { $0 }
            if result.stops { throw CancellationError() }
            try check(result.status)
            return result.most
        }

        /// Puts everything where it stands part of the way from one frame to the next.
        func place(_ from: VolumeShapes.Frame, _ to: VolumeShapes.Frame, topologies: [Int: VolumeShapes.Triangles], share: Double, seconds: Double, active: [Bool]) throws {
            try check(pg_gas_clear_sources(gas))
            for (index, end) in to.shapes.enumerated() {
                try Task.checkCancellation()
                let emitter = index < setup.emitters.count ? setup.emitters[index] : nil
                if emitter != nil, !active[index] { continue }
                let start = from.shapes[index], mesh = topologies[end.topology]!
                // A mesh that was rebuilt in between has no motion to follow, so it stands where it ends up.
                let moves = start.topology == end.topology && start.points != end.points
                var points = [Double](), speeds = [Float]()
                points.reserveCapacity(end.points.count * 3)
                for (i, last) in end.points.enumerated() {
                    let point = moves ? start.points[i] + (last - start.points[i]) * share : last
                    points += [point.x, point.y, point.z]
                    if moves {
                        let speed = (last - start.points[i]) * cell / seconds
                        speeds += [Float(speed.x), Float(speed.y), Float(speed.z)]
                    }
                }
                var source = PGGasSource()
                source.pointCount = end.points.count
                source.triangleCount = mesh.indices.count / 3
                source.closed = mesh.isClosed
                source.obstacle = emitter == nil
                if let emitter {
                    (source.smoke, source.heat, source.fuel) = (Float(emitter.smoke), Float(emitter.heat), Float(emitter.fuel))
                    (source.speed, source.inherit) = (Float(emitter.speed), Float(emitter.inheritsMotion))
                }
                let status = points.withUnsafeBufferPointer { points in
                    speeds.withUnsafeBufferPointer { speeds in
                        mesh.indices.withUnsafeBufferPointer { indices in
                            source.points = points.baseAddress
                            source.velocities = moves ? speeds.baseAddress : nil
                            source.triangles = indices.baseAddress
                            return pg_gas_add_source(gas, &source)
                        }
                    }
                }
                try check(status)
            }
            try check(pg_gas_finish_sources(gas))
        }

        /// Returns the most cells that any gas crosses per second.
        func step(seconds: Double, time: Double, up: SIMD3<Float>) throws -> Double {
            var up = (up.x, up.y, up.z)
            try check(withUnsafePointer(to: &up) { $0.withMemoryRebound(to: Float.self, capacity: 3) { pg_gas_begin_step(gas, Float(seconds), time, $0) } })
            for next in [PG_GAS_EMIT, PG_GAS_CURL, PG_GAS_FORCE, PG_GAS_ACCELERATE, PG_GAS_DIVERGENCE] { try pass(next) }
            try check(pg_gas_balance(gas))
            // Until no cell gains or loses more than a thousandth of its gas in this step.
            let first = try pass(PG_GAS_RESIDUAL)
            var left = first, rounds = 0
            while rounds < 160, left * seconds > 1e-3, left > first * 1e-4 {
                for _ in 0..<8 {
                    try pass(PG_GAS_RED)
                    try pass(PG_GAS_BLACK)
                }
                rounds += 8
                left = try pass(PG_GAS_RESIDUAL)
            }
            let rate = try pass(PG_GAS_PROJECT)
            for next in [PG_GAS_TRACE_X, PG_GAS_ADVECT_X, PG_GAS_TRACE_Y, PG_GAS_ADVECT_Y, PG_GAS_TRACE_Z, PG_GAS_ADVECT_Z,
                         PG_GAS_TRACE_SMOKE, PG_GAS_ADVECT_SMOKE] { try pass(next) }
            try check(pg_gas_end_step(gas))
            return rate
        }

        func write(_ cells: inout [UInt32]) throws { _ = try cells.withUnsafeMutableBytes { try pass(PG_GAS_WRITE, into: $0.baseAddress) } }
    }
}
