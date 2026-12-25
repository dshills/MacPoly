import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange

/// Detail levels and collision for one object, as given on the command line.
struct GameAssetRequest: Sendable, Equatable {
    var object: String?
    var ratios = [Double]()
    var levelObjects = [String]()
    var coverages = [Double]()
    var cull = 0.0
    var fits = [CollisionShape.Fit]()
    var keepsOpenings = false
    var collisionObjects = [String]()

    var isValid: Bool {
        object != nil && (ratios.isEmpty || levelObjects.isEmpty)
            && (coverages.isEmpty || coverages.count == max(ratios.count, levelObjects.count))
    }

    /// False for an unknown option.
    mutating func read(_ option: String, _ value: String) throws -> Bool {
        let parts = value.components(separatedBy: ",")
        func numbers() -> [Double]? {
            let result = parts.compactMap(Double.init)
            return result.count == parts.count ? result : nil
        }
        switch option {
        case "--object": object = value
        case "--lods":
            guard let values = numbers() else { return false }
            ratios = values
        case "--lod-objects": levelObjects = parts
        case "--screen":
            guard let values = numbers() else { return false }
            coverages = values
        case "--cull":
            guard let value = Double(value) else { return false }
            cull = value
        case "--collision":
            let plain = parts.filter { $0 != "hollow" }
            keepsOpenings = plain.count < parts.count
            fits = plain.compactMap(CollisionShape.Fit.init(rawValue:))
            return fits.count == plain.count
        case "--collision-objects": collisionObjects = parts
        default: return false
        }
        return true
    }

    private static func find(_ query: String, in snapshot: DocumentSnapshot) throws -> ObjectID {
        if let id = ObjectID(uuidString: query), snapshot.objects[id] != nil { return id }
        let matches = snapshot.objectOrder.filter { snapshot.objects[$0]?.name == query }
        guard matches.count == 1, let id = matches.first else {
            throw ExchangeError.invalidInput("Choose a unique object name or UUID. ‘\(query)’ has \(matches.count) matches.")
        }
        return id
    }

    func apply(to snapshot: DocumentSnapshot) throws -> (DocumentSnapshot, [String]) {
        let id = try Self.find(object ?? "", in: snapshot)
        var spec = GameAssetSpec(cullCoverage: cull)
        let sources: [DetailLevel.Source] = try ratios.map { .reduced(ratio: $0) } + levelObjects.map { .authored(try Self.find($0, in: snapshot)) }
        spec.levels = sources.enumerated().map { index, source in
            DetailLevel(source: source, screenCoverage: coverages.isEmpty ? 0.5 / Double(1 << index) : coverages[index])
        }
        if !fits.isEmpty {
            let points = try GameAssetRealization.restPoints(of: id, in: snapshot)
            spec.collisions = try fits.map { try .fitting($0, to: points) }
        }
        if keepsOpenings {
            let made = try GameAssetRealization.hollowCollision(of: id, in: snapshot)
            spec.collisions += made.shapes
            spec.hullsFittedTo = made.mesh
        }
        spec.collisions += try collisionObjects.map { .init(geometry: .convexHull(source: try Self.find($0, in: snapshot))) }
        let command = DocumentCommand.setGameAsset(objectID: id, spec: spec.isEmpty && cull == 0 ? nil : spec)
        let outcome = try DocumentReducer.apply(command: command, to: snapshot, selection: SelectionState()).get()
        // Fail now instead of at export time.
        let realized = GameAssetRealization(outcome.snapshot, owners: [id])
        if let error = realized.errors.first { throw ExchangeError.invalidInput(error.message) }
        var notes = realized.warnings.map(\.message)
        for (index, level) in (realized.assets[id]?.levels ?? []).enumerated() {
            guard let mesh = realized.snapshot.objects[level.objectID]?.kind.meshData.flatMap({ realized.snapshot.meshes[$0.meshID] }) else { continue }
            notes.append("LOD\(index + 1) has \(mesh.cornerCount - 2 * mesh.faceCount) triangles below \(level.screenCoverage) of the screen height.")
        }
        let hulls = spec.collisions.filter(\.geometry.isFittedHull).count
        if hulls > 0 { notes.append("\(hulls) fitted hull\(hulls == 1 ? "" : "s").") }
        for shape in spec.collisions where !shape.geometry.isFittedHull { notes.append("\(shape.geometry.displayName) collision.") }
        return (outcome.snapshot, notes)
    }
}
