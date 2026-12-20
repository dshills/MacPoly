import Foundation
import PolyCore
import PolyGeometry

public struct GasDetailSettings: Codable, Equatable, Sendable {
    public var factor: Int
    public var strength: Double
    /// Nominal wave period in coarse cells.
    public var wavelength: Double
    /// Exponential replenishment rate per second. Zero transports only.
    public var renewal: Double
    public var seed: UInt64

    public init(factor: Int = 2, strength: Double = 0.65, wavelength: Double = 2,
                renewal: Double = 1.5, seed: UInt64 = 1) {
        self.factor = factor
        self.strength = strength
        self.wavelength = wavelength
        self.renewal = renewal
        self.seed = seed
    }

    public func resolution(for settings: FluidSettings) throws -> Int {
        try settings.validate()
        guard settings.medium == .gas, (2...4).contains(factor), settings.resolution*factor <= 96 else {
            throw SimulationCacheError("Noise requires gas data, a 2–4× factor and a final grid up to 96³.")
        }
        guard (0...2).contains(strength), (1...8).contains(wavelength), (0...10).contains(renewal) else {
            throw SimulationCacheError("Use noise strength 0–2, size 1–8 base cells and renewal 0–10 per second.")
        }
        return settings.resolution*factor
    }
}

public struct GasDetailState: Sendable, Codable, Equatable {
    public let frame, resolution: Int
    public let origin: SIMD3<Double>
    public let spacing: Double
    let cells: Data
    let signal: Data

    public func volume() throws -> SparseVolume {
        try SparseVolume.fromCells(cells, frame: frame, resolution: resolution, origin: origin,
                                   spacing: spacing, gas: true)
    }

    public func surfaceMesh() throws -> MeshHandle {
        let field = try volume()
        let density = try field.scalar("density")
        guard let peak = density.max(), peak > 0 else { throw SimulationCacheError("No smoke at this frame.") }
        return try VolumeSource(dimensions: .init(repeating: resolution), origin: field.origin,
            spacing: .init(repeating: spacing), density: Data(density.map { ColorService.linearToUInt8($0/peak) }),
            threshold: 0.16).generateMesh()
    }
}

/// A derived timeline has its own cache, quota and solver version. The base
/// simulation is read-only throughout the operation, including cancellation.
public struct GasDetailBake: Sendable {
    public let base: SimulationCache
    public let cache: SimulationCache
    public let fluid: FluidSimulation
    public let settings: GasDetailSettings
    public let resolution: Int
    public var checkpointBytes: Int { resolution*resolution*resolution*32 + 8 }
    public var estimatedWorkingBytes: Int { 3*checkpointBytes + 2*fluid.estimatedCheckpointBytes }

    public init(base: SimulationCache, fluid: FluidSimulation, settings: GasDetailSettings = .init()) throws {
        self.resolution = try settings.resolution(for: fluid.settings)
        self.base = base
        self.fluid = fluid
        self.settings = settings
        self.cache = try base.gasNoiseCache()
    }

    private func run<T>(through frame: Int, options: SimulationBakeOptions, cancelled: () -> Bool,
                        _ action: (DetailSolver) throws -> T) throws -> T {
        try base.withFrames(fluid, through: frame, options: options, cancelled: cancelled) { chunks, read in
            try withoutActuallyEscaping(read) { source in
                try action(DetailSolver(bake: self, chunks: chunks, source: source))
            }
        }
    }

    public func bake(through frame: Int, options: SimulationBakeOptions = .init(),
                     cancelled: () -> Bool = { false }, progress: (SimulationProgress) -> Void = { _ in })
    throws -> SimulationBake<GasDetailState> {
        try run(through: frame, options: options, cancelled: cancelled) { solver in
            try cache.bake(solver, through: frame, options: options, cancelled: cancelled, progress: progress)
        }
    }

    public func read(frame: Int, options: SimulationBakeOptions = .init()) throws -> GasDetailState {
        try run(through: frame, options: options, cancelled: { false }) { solver in
            try cache.read(solver, frame: frame, options: options)
        }
    }
}

public extension SimulationCache {
    /// A small, canonical recipe doubles as the identity settings. It is
    /// published atomically with the noise index, including partial bakes.
    func cachedGasNoiseSettings() throws -> GasDetailSettings {
        guard let index = try gasNoiseCache().inspect(), index.identity.solver == "gas-detail",
              index.identity.version == 1, !index.chunks.isEmpty else {
            throw SimulationCacheError("No saved noise settings for this gas cache.")
        }
        let settings = try JSONDecoder().decode(GasDetailSettings.self, from: Data(index.identity.settings.utf8))
        _ = try settings.resolution(for: .plume(resolution: 8))
        return settings
    }

    func gasNoiseCache() throws -> SimulationCache {
        try SimulationCache(directory: directory.appendingPathComponent("noise"),
                            diskQuotaBytes: diskQuotaBytes, resourceBroker: resourceBroker)
    }
}

private struct DetailSolver: SimulationSolver {
    typealias State = GasDetailState
    let bake: GasDetailBake
    let chunks: [SimulationChunk]
    let source: @Sendable (Int) throws -> FluidState

    var identity: SimulationIdentity {
        get throws {
            let key = try SimulationIdentity.digest(bake.fluid.identity)
            let recipe = try SimulationIdentity.encode(bake.settings)
            return SimulationIdentity(solver: "gas-detail", seed: bake.settings.seed,
                topology: "mac-grid-\(bake.resolution)-\(key)", settings: String(decoding: recipe, as: UTF8.self))
        }
    }

    func dependencies(at frame: Int) throws -> [SimulationDependency] {
        let chunk = chunks[frame]
        return [.init(id: "gas", digest: chunk.checksum), .init(id: "inputs", digest: chunk.dependencyChain)]
    }

    func initialState() throws -> State { try refine(0, previous: nil, dt: 0) }

    func step(_ state: inout State, clock: SimulationClock) throws {
        guard state.frame == clock.frame-1 else { throw SimulationCacheError("Inconsistent detail sequence.") }
        state = try refine(clock.frame, previous: state.signal, dt: clock.delta)
    }

    private func makeState(_ frame: Int, _ cells: Data, _ signal: Data) -> State {
        let settings = bake.fluid.settings
        return State(frame: frame, resolution: bake.resolution, origin: settings.origin,
                     spacing: settings.cellSize/Double(bake.settings.factor), cells: cells, signal: signal)
    }

    // Little-endian frame followed by packed MAC cells and transported scalar.
    func checkpoint(_ state: State) throws -> Data {
        var payload = Data(capacity: bake.checkpointBytes)
        withUnsafeBytes(of: UInt64(state.frame).littleEndian) { payload.append(contentsOf: $0) }
        payload.append(state.cells)
        payload.append(state.signal)
        return payload
    }

    func restore(_ payload: Data) throws -> State {
        guard payload.count == bake.checkpointBytes else { throw SimulationCacheError("Incomplete detail checkpoint.") }
        let frame = UInt64(littleEndian: payload.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) })
        guard frame < chunks.count else { throw SimulationCacheError("Invalid detail frame.") }
        let split = 8 + (payload.count-8)/32*28
        return makeState(Int(frame),payload.subdata(in: 8..<split),payload.subdata(in: split..<payload.count))
    }

    private func refine(_ frame: Int, previous: Data?, dt: Double) throws -> State {
        let broker = bake.cache.resourceBroker
        let lease = try broker.acquire(.init(cpuScratchBytes: bake.estimatedWorkingBytes))
        defer { lease.release() }
        let state = try source(frame)
        let settings = state.settings
        let p = bake.settings
        let n = settings.resolution, m = bake.resolution, count = m*m*m
        guard state.frame == frame, dt <= 0.25, previous == nil || previous?.count == count*4 else {
            throw SimulationCacheError("Invalid base frame, time step or previous signal.")
        }
        var parameters = PGGasDetail()
        parameters.resolution = Int32(n)
        parameters.factor = Int32(p.factor)
        parameters.delta = Float(dt)
        parameters.cellSize = Float(settings.cellSize)
        parameters.strength = Float(p.strength)
        parameters.wavelength = Float(p.wavelength)
        parameters.renewal = Float(p.renewal)
        parameters.seed = p.seed
        if !settings.collider.isEmpty {
            let c = SIMD3<Float>(settings.colliderCenter(at: Double(frame)) * Double(m))
            parameters.obstacle = (c.x,c.y,c.z,Float(settings.colliderRadius)*Float(m))
        }
        var cells = Data(count: count*28)
        var signal = Data(count: count*4)
        try state.packed.withUnsafeBytes { base in
            try cells.withUnsafeMutableBytes { fine in
                try signal.withUnsafeMutableBytes { next in
                    try (previous ?? Data()).withUnsafeBytes { prior in
                        for z in 0..<n {
                            try Task.checkCancellation()
                            let status = pg_gas_detail_plane(base.bindMemory(to: PGFluidCell.self).baseAddress,
                                n*n*n, previous == nil ? nil : prior.bindMemory(to: Float.self).baseAddress, count,
                                fine.bindMemory(to: PGFluidCell.self).baseAddress, next.bindMemory(to: Float.self).baseAddress,
                                &parameters, Int32(z))
                            guard status == PG_OK else {
                                throw SimulationCacheError("Invalid gas field or noise parameters at base frame \(frame).")
                            }
                        }
                    }
                }
            }
        }
        return makeState(frame, cells, signal)
    }
}
