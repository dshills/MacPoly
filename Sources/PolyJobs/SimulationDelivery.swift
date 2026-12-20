import Foundation
import PolyCore
import PolyEvaluation

/// A portable simulation binding. Paths are relative to the delivery job, and
/// only previously baked frames can be used by a render worker.
public struct SimulationDelivery: Sendable, Codable {
    public enum Source: Sendable, Codable {
        case solid(mode: SolidMode, objects: [ObjectID], settings: SolidSettings,
                   bodies: [RigidBodyConfig], keys: [ColliderKey])
        case surface(object: ObjectID, settings: FluidSettings, smooth: Bool)
    }
    public let version: Int
    public let tracks: [Track]

    public struct Track: Sendable, Codable {
        public let directory: String
        public let options: SimulationBakeOptions
        public let source: Source

        public init(directory: String, options: SimulationBakeOptions = .init(), source: Source) {
            self.directory = directory
            self.options = options
            self.source = source
        }
    }

    public init(tracks: [Track]) {
        self.version = 1
        self.tracks = tracks
    }

    func register(shot: DeliveryShot, rate: RationalRate, include: (String) throws -> URL) throws {
        guard version == 1, (1...64).contains(tracks.count), shot.start >= 0, shot.graph == nil,
              Set(tracks.map(\.directory)).count == tracks.count else {
            throw DeliveryError("Use distinct simulation timelines on a source shot starting at frame zero or later.")
        }
        var targets = Set<ObjectID>()
        for track in tracks {
            let ids: [ObjectID]
            switch track.source {
            case .solid(_, let objects, _, _, _): ids = objects
            case .surface(let object, _, _): ids = [object]
            }
            guard !ids.isEmpty, ids.allSatisfy({ targets.insert($0).inserted }) else {
                throw DeliveryError("Give each simulated object a single track in \(shot.name).")
            }
            let file = try include(track.directory + "/simulation-v1.json")
            let index = try DeliveryFiles.decode(SimulationManifest.self, at: file, limit: 32 << 20)
            guard index.version == 1, index.options == track.options, abs(rate.value - track.options.fps) < 1e-8 else {
                throw DeliveryError("Simulation timing changed for \(track.directory). Bake at the delivery frame rate.")
            }
            let available = Set(index.chunks.map(\.frame))
            for frame in shot.start...shot.end where !available.contains(frame) {
                throw DeliveryError("Missing \(track.directory) frame \(frame). Restore or rebake the timeline.")
            }
        }
    }

    func apply(frame: Int, to snapshot: DocumentSnapshot, files: DeliveryFiles,
               dependencies: [String: String]) throws -> DocumentSnapshot {
        var commands = [DocumentCommand]()
        for track in tracks {
            try Task.checkCancellation()
            let path = track.directory + "/simulation-v1.json"
            let url = try files.input(path)
            guard try DeliveryFiles.digest(url) == dependencies[path] else {
                throw DeliveryError("Simulation cache changed during delivery. Freeze \(track.directory) before restarting.")
            }
            let cache = try SimulationCache(directory: url.deletingLastPathComponent())
            switch track.source {
            case .solid(let mode, let ids, let settings, let bodies, let keys):
                let solver = try SolidSolver(snapshot: snapshot, objectIDs: ids, mode: mode, settings: settings,
                                             bodies: bodies, colliderKeys: keys)
                let state = try cache.read(solver, frame: frame, options: track.options)
                do {
                    commands += try solver.commands(for: state)
                } catch {
                    throw DeliveryError("Could not apply \(track.directory) at frame \(frame). \(error.localizedDescription)")
                }
            case .surface(let object, let settings, let smooth):
                guard let mesh = snapshot.objects[object]?.kind.meshData?.meshID else {
                    throw DeliveryError("Missing mesh for the cached fluid surface.")
                }
                let solver = try FluidSimulation(settings: settings)
                let state = try cache.read(solver, frame: frame, options: track.options)
                var surface = try state.surfaceMesh()
                if smooth { surface = try surface.setFaceAttributes(faceIDs: surface.faces.map(\.id),smooth:true).get().mesh }
                // Extraction creates a new topology. Keep the authored data-block
                // identity so material slots, linked instances and picks agree.
                commands.append(.replaceMesh(meshID: mesh, newMesh: surface.clone(withNewID: mesh), label: "Fluid surface"))
            }
            guard try DeliveryFiles.digest(url) == dependencies[path] else {
                throw DeliveryError("Simulation changed while reading frame \(frame).")
            }
        }
        guard !commands.isEmpty else { return snapshot }
        do {
            return try DocumentReducer.apply(command: .batch(commands: commands, label: "Simulation frame"),
                                             to: snapshot, selection: .init()).get().snapshot
        } catch {
            throw DeliveryError("Invalid simulated geometry at frame \(frame). \(error.localizedDescription)")
        }
    }
}
