import CryptoKit
import Foundation

/// The initial state is at frame zero. Step n advances from n−1 to n.
/// Dependencies list the inputs for this transition, including animated
/// collider samples at all substeps. The cache sorts them by their stable IDs.
public protocol SimulationSolver: Sendable {
    associatedtype State: Codable & Sendable
    var identity: SimulationIdentity { get throws }
    func initialState() throws -> State
    func dependencies(at frame: Int) throws -> [SimulationDependency]
    func step(_ state: inout State, clock: SimulationClock) throws
    func checkpoint(_ state: State) throws -> Data
    func restore(_ payload: Data) throws -> State
}

public extension SimulationSolver {
    func dependencies(at frame: Int) throws -> [SimulationDependency] { [] }
    func checkpoint(_ state: State) throws -> Data { try SimulationIdentity.encode(state) }
    func restore(_ payload: Data) throws -> State { try JSONDecoder().decode(State.self, from: payload) }
}

public struct SimulationIdentity: Codable, Sendable, Equatable {
    public let solver: String
    public let version: Int
    public let seed: UInt64
    public let topology: String
    public let settings: String

    public init(solver: String, version: Int = 1, seed: UInt64 = 0, topology: String, settings: String) {
        self.solver = solver
        self.version = version
        self.seed = seed
        self.topology = topology
        self.settings = settings
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// Encode sets and non-string-keyed dictionaries as sorted arrays first.
    public static func digest<T: Encodable>(_ value: T) throws -> String {
        try hash(encode(value))
    }

    public static func hash(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

public struct SimulationDependency: Sendable, Codable, Equatable {
    public let id: String
    public let digest: String

    public init(id: String, digest: String) {
        self.id = id
        self.digest = digest
    }
}

public struct SimulationBakeOptions: Sendable, Codable, Equatable {
    public var fps: Double
    public var substeps: Int
    public var timeScale: Double
    public var checkpointInterval: Int

    public init(fps: Double = 24, substeps: Int = 1, timeScale: Double = 1, checkpointInterval: Int = 12) {
        self.fps = fps
        self.substeps = substeps
        self.timeScale = timeScale
        self.checkpointInterval = checkpointInterval
    }

    func validate() throws {
        guard (0.001...100_000).contains(fps), (1...4096).contains(substeps),
              (0.0001...1_000).contains(timeScale), (1...100_000).contains(checkpointInterval) else {
            throw SimulationCacheError("Invalid simulation frame rate, substeps, time scale or checkpoint interval.")
        }
    }
}

public struct SimulationClock: Sendable {
    public let frame: Int
    public let fps: Double
    public let substeps: Int
    public let timeScale: Double
    public let seed: UInt64
    public var seconds: Double { Double(frame) * delta }
    public var delta: Double { timeScale / fps }
    public var dt: Double { delta / Double(substeps) }

    public init(frame: Int, fps: Double = 24, substeps: Int = 1, timeScale: Double = 1, seed: UInt64 = 0) throws {
        try SimulationBakeOptions(fps: fps, substeps: substeps, timeScale: timeScale).validate()
        guard (0...10_000_000).contains(frame) else { throw SimulationCacheError("Invalid simulation frame.") }
        self.frame = frame
        self.fps = fps
        self.substeps = substeps
        self.timeScale = timeScale
        self.seed = seed
    }
}

public struct SimulationCacheError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct SimulationProgress: Sendable {
    public let frame: Int
    public let target: Int
    public let statistics: SimulationBakeStatistics
}

public struct SimulationBakeStatistics: Sendable, Equatable {
    public internal(set) var restoredFrame: Int?
    public internal(set) var invalidatedFrom: Int?
    public internal(set) var computedFrames = 0
    public internal(set) var evictedFrames = 0
    public internal(set) var diskBytes = 0
    public internal(set) var elapsedSeconds = 0.0
}

public struct SimulationBake<State: Sendable>: Sendable {
    public let state: State
    public let statistics: SimulationBakeStatistics
}
