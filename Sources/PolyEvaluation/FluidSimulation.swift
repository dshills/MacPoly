import Foundation
import PolyCore
import PolyGeometry
import simd

public struct FluidSettings: Codable, Sendable, Equatable {
    public enum Medium: String, Codable, Sendable { case liquid, gas }
    /// Center and radius in normalized domain coordinates. Rates are per second.
    public struct Port: Codable, Sendable, Equatable {
        public var center: SIMD3<Double>
        public var radius, rate: Double
        public init(center: SIMD3<Double>, radius: Double, rate: Double) {
            self.center = center
            self.radius = radius
            self.rate = rate
        }
    }
    public struct ColliderKey: Codable, Sendable, Equatable {
        public var frame: Int
        public var center: SIMD3<Double>
        public init(frame: Int, center: SIMD3<Double>) {
            self.frame = frame
            self.center = center
        }
    }

    public var medium: Medium
    public var resolution: Int
    public var origin = SIMD3<Double>(-1, 0, -1)
    public var sideMeters: Double = 2
    public var fill: Double = 0.41
    public var pressureIterations = 40
    public var gravity = 9.81
    public var viscosity = 0.001
    public var turbulence = 0.0
    public var buoyancy = 1.5
    public var burnRate = 0.5
    public var source: Port?
    public var outflow: Port?
    public var colliderRadius = 0.0
    public var collider: [ColliderKey] = []
    public var seed: UInt64 = 42

    public var cellSize: Double { sideMeters / Double(resolution) }
    public var upperBound: SIMD3<Double> { origin + sideMeters }

    public static func tank(resolution: Int = 16) -> Self {
        var s = Self(medium: .liquid, resolution: resolution)
        s.colliderRadius = 0.115
        s.collider = (0...8).map { i in
            .init(frame: i * 30, center: SIMD3(i % 2 == 0 ? 0.25 : 0.75, 0.41, 0.5))
        }
        return s
    }

    public static func plume(resolution: Int = 16) -> Self {
        var s = Self(medium: .gas, resolution: resolution)
        s.source = Port(center: SIMD3(0.5,0.15,0.5), radius: 0.13, rate: 0)
        s.turbulence = 0.42
        return s
    }

    func validate() throws {
        func normalized(_ p: SIMD3<Double>) -> Bool { (0..<3).allSatisfy { (0...1).contains(p[$0]) } }
        guard (8...64).contains(resolution), (0.1...100).contains(sideMeters),
              simd_length_squared(origin) <= 1e12, (0...1).contains(fill),
              (1...128).contains(pressureIterations), (0...100).contains(gravity),
              (0...0.2).contains(viscosity), (0...100).contains(turbulence),
              (0...100).contains(buoyancy), (0...100).contains(burnRate),
              (0...0.45).contains(colliderRadius), collider.count <= 4096 else {
            throw SimulationCacheError("Invalid fluid domain, coefficient or solver limit.")
        }
        for port in [source,outflow].compactMap({ $0 }) {
            guard normalized(port.center), (0...1).contains(port.radius), (0...100).contains(port.rate) else {
                throw SimulationCacheError("Invalid source or drain position, radius or rate.")
            }
        }
        var last = -1
        for key in collider {
            guard key.frame > last, key.frame <= 10_000_000, normalized(key.center) else {
                throw SimulationCacheError("Collider keys need increasing frames and normalized coordinates.")
            }
            last = key.frame
        }
    }

    public func colliderCenter(at frame: Double) -> SIMD3<Double> {
        guard var left = collider.first else { return .zero }
        if frame <= Double(left.frame) { return left.center }
        for right in collider.dropFirst() {
            if frame < Double(right.frame) {
                let t = (frame - Double(left.frame)) / Double(right.frame - left.frame)
                return left.center + (right.center - left.center) * t
            }
            left = right
        }
        return left.center
    }
}

public struct FluidMetrics: Codable, Equatable, Sendable {
    public var liquidVolumeM3: Double = 0
    public var smokeCentroidY: Double = 0
    public var maxDivergence: Double = 0
    public var maxSpeed: Double = 0
    public var activeCells = 0
    public var steps = 0
}

public struct FluidDroplet: Codable, Equatable, Sendable {
    public var position, velocity: SIMD3<Double>
    public var life: Double
}

/// Version 1 stores seven contiguous little-endian floats per voxel, X fastest.
public struct FluidState: Codable, Sendable, Equatable {
    public internal(set) var settings: FluidSettings
    public internal(set) var frame = 0
    public internal(set) var metrics = FluidMetrics()
    public internal(set) var spray: [FluidDroplet] = []
    var packed: Data

    func validate() throws {
        try settings.validate()
        let n = settings.resolution
        guard MemoryLayout<PGFluidCell>.stride == 28, packed.count == n*n*n*28,
              (0...10_000_000).contains(frame), spray.count <= 2048,
              metrics.maxSpeed.isFinite, metrics.maxSpeed >= 0 else {
            throw SimulationCacheError("Inconsistent fluid state or unsupported voxel layout.")
        }
    }

    public func surfaceMesh() throws -> MeshHandle {
        try validate()
        let n = settings.resolution, scale = settings.cellSize
        let values = packed.withUnsafeBytes { raw in
            raw.bindMemory(to: PGFluidCell.self).map { $0.density }
        }
        let peak = values.max() ?? 0
        guard peak > 0, peak.isFinite else { throw SimulationCacheError("No fluid surface at this frame.") }
        let gain: Float = settings.medium == .gas ? 1 / peak : 1
        let density = Data(values.map { ColorService.linearToUInt8($0 * gain) })
        let field = VolumeSource(dimensions: .init(repeating: n), origin: settings.origin + scale * 0.5,
                                 spacing: .init(repeating: scale), density: density,
                                 threshold: settings.medium == .gas ? 0.16 : 0.5)
        return try field.generateMesh()
    }
}

public struct FluidSimulation: SimulationSolver {
    public let settings: FluidSettings
    public let estimatedWorkingBytes: Int
    public let estimatedCheckpointBytes: Int
    private let broker: ResourceBroker

    public init(settings: FluidSettings, resourceBroker: ResourceBroker = .shared) throws {
        try settings.validate()
        self.settings = settings
        broker = resourceBroker
        let n = settings.resolution
        estimatedWorkingBytes = n*n*n*96 + 256 * 1024
        estimatedCheckpointBytes = n*n*n*40 + 512 * 1024
    }

    public var identity: SimulationIdentity {
        get throws {
            var fixed = settings
            fixed.collider = []
            return try SimulationIdentity(solver: "fluid-" + settings.medium.rawValue,
                version: settings.medium == .liquid ? 2 : 1, seed: settings.seed,
                topology: "mac-grid-\(settings.resolution)", settings: SimulationIdentity.digest(fixed))
        }
    }

    public func dependencies(at frame: Int) throws -> [SimulationDependency] {
        let pair = [settings.colliderCenter(at: Double(frame)-1), settings.colliderCenter(at: Double(frame))]
        return [try .init(id: "obstacle", digest: SimulationIdentity.digest(pair))]
    }

    public func restore(_ payload: Data) throws -> FluidState {
        var state = try JSONDecoder().decode(FluidState.self, from: payload)
        try state.validate()
        // The cache has already validated the collider samples through the
        // restored frame. Rebind future keys for preview and subsequent steps.
        state.settings.collider = settings.collider
        guard state.settings == settings else { throw SimulationCacheError("Incompatible fluid checkpoint.") }
        return state
    }

    public func initialState() throws -> FluidState {
        let lease = try broker.acquire(.init(cpuScratchBytes: estimatedWorkingBytes))
        defer { lease.release() }
        let n = settings.resolution, gas = settings.medium == .gas
        var state = FluidState(settings: settings, packed: Data(count: n*n*n*28))
        let seed = settings.source
        let obstacle = settings.colliderCenter(at: 0)
        var sum = 0.0, weighted = 0.0, active = 0
        state.packed.withUnsafeMutableBytes { raw in
            let cells = raw.bindMemory(to: PGFluidCell.self)
            for i in cells.indices {
                let x = i%n, y = i/n%n, z = i/(n*n)
                let p = (SIMD3(Double(x),Double(y),Double(z)) + 0.5) / Double(n)
                if !settings.collider.isEmpty && simd_distance(p,obstacle) < settings.colliderRadius { continue }
                if gas {
                    guard let seed, simd_distance(p,seed.center) < seed.radius else { continue }
                    cells[i].density = 1
                    cells[i].heat = 2
                    cells[i].fuel = 0.5
                } else {
                    cells[i].density = Float(min(1, max(0, settings.fill * Double(n) - Double(y))))
                }
                sum += Double(cells[i].density)
                weighted += Double(cells[i].density) * p.y
                if cells[i].density > 0 { active += 1 }
            }
        }
        state.metrics.activeCells = active
        state.metrics.liquidVolumeM3 = gas ? 0 : sum * pow(settings.cellSize,3)
        state.metrics.smokeCentroidY = gas && sum > 0 ? settings.origin.y + settings.sideMeters * weighted/sum : 0
        return state
    }

    public func step(_ state: inout FluidState, clock: SimulationClock) throws {
        try state.validate()
        let n = settings.resolution
        let gas = settings.medium == .gas
        let dx = settings.cellSize
        var prior = state.settings
        prior.collider = settings.collider
        guard prior == settings, state.frame+1 == clock.frame, clock.delta <= 0.25, clock.substeps <= 128 else {
            throw SimulationCacheError("Incompatible fluid state, frame sequence or time step.")
        }
        let lease = try broker.acquire(.init(cpuScratchBytes: estimatedWorkingBytes))
        defer { lease.release() }
        let before = settings.colliderCenter(at: Double(clock.frame-1))
        let after = settings.colliderCenter(at: Double(clock.frame))
        let speed = (after-before) * (settings.sideMeters / clock.delta)
        let peak = max(state.metrics.maxSpeed, simd_length(speed))
        let courant = (peak + (gas ? settings.buoyancy : settings.gravity) * clock.delta) * clock.delta / dx
        guard courant <= 96 else { throw SimulationCacheError("Fluid CFL limit exceeded. Reduce time scale.") }
        let steps = max(clock.substeps, Int(ceil(courant / 0.75)))
        let dt = clock.delta / Double(steps)
        var s = PGFluidStep()
        s.resolution = Int32(n)
        s.iterations = Int32(settings.pressureIterations)
        s.gas = gas
        s.delta = Float(dt)
        s.cellSize = Float(dx)
        s.gravity = Float(settings.gravity)
        s.buoyancy = Float(settings.buoyancy)
        s.turbulence = Float(settings.turbulence)
        s.viscosity = Float(settings.viscosity)
        s.burnRate = Float(settings.burnRate)
        func sphere(_ center: SIMD3<Double>, _ radius: Double) -> (Float,Float,Float,Float) {
            let c = SIMD3<Float>(center * Double(n))
            return (c.x,c.y,c.z,Float(radius) * Float(n))
        }
        if let source = settings.source {
            s.source = sphere(source.center,source.radius)
            s.sourceRate = Float(source.rate)
        }
        if let drain = settings.outflow {
            s.drain = sphere(drain.center,drain.radius)
            s.drainRate = Float(drain.rate)
        }
        s.motion = (Float(speed.x),Float(speed.y),Float(speed.z))
        var stats = PGFluidStats()
        var next = state.packed
        try next.withUnsafeMutableBytes { raw in
            let cells = raw.bindMemory(to: PGFluidCell.self)
            for sub in 1...steps {
                try Task.checkCancellation()
                let t = Double(sub)/Double(steps)
                s.phase = Float((clock.seconds - clock.delta + dt * Double(sub)).truncatingRemainder(dividingBy: 360))
                    + Float(settings.seed % 65536) / 1000
                if !settings.collider.isEmpty {
                    s.obstacle = sphere(before + (after-before) * t,settings.colliderRadius)
                }
                let status = pg_fluid_step(cells.baseAddress, cells.count, &s, &stats)
                guard status == PG_OK else {
                    throw SimulationCacheError("Fluid step rejected (\(status.rawValue)). Check obstacle displacement and stability.")
                }
            }
        }
        state.packed = next
        state.frame = clock.frame
        state.settings = settings
        state.metrics = FluidMetrics(liquidVolumeM3: gas ? 0 : stats.densitySum * pow(dx,3),
            smokeCentroidY: gas && stats.densitySum > 0 ? settings.origin.y + dx*stats.weightedY/stats.densitySum : 0,
            maxDivergence: stats.maximumDivergence, maxSpeed: stats.maximumSpeed,
            activeCells: Int(stats.activeCells), steps: steps)
        if !gas { updateSpray(&state, dt: clock.delta) }
    }

    /// Secondary tracers carry no extra liquid mass. Advect existing spray,
    /// then seed near rapidly moving surface cells in stable index order.
    private func updateSpray(_ state: inout FluidState, dt: Double) {
        let n = settings.resolution, dx = settings.cellSize
        var result = state.spray.compactMap { p -> FluidDroplet? in
            var next = p
            next.life -= dt
            next.velocity.y -= settings.gravity * dt
            next.position += next.velocity * dt
            let local = next.position - settings.origin
            guard next.life > 0, local.min() >= 0, local.max() < settings.sideMeters else { return nil }
            return next
        }
        state.packed.withUnsafeBytes { raw in
            let cells = raw.bindMemory(to: PGFluidCell.self)
            for i in cells.indices {
                if result.count >= 2048 { break }
                let v = cells[i]
                if v.density > 0.15 && v.density < 0.85 && v.vy > 0.3 {
                    let p = SIMD3(Double(i%n), Double(i/n%n), Double(i/(n*n))) + 0.5
                    result.append(FluidDroplet(position: settings.origin + p*dx,
                        velocity: SIMD3(Double(v.vx),Double(v.vy),Double(v.vz)), life: 0.6))
                }
            }
        }
        state.spray = result
    }
}
