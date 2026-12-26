import Foundation
import simd

/// How several textured objects become one material with one shared set of images.
public struct TextureSetSettings: Sendable, Equatable {
    public enum Detail: String, CaseIterable, Codable, Sendable {
        /// Every surface gets the same number of image points per meter.
        case even
        /// Pieces that had finer images keep more room than the others.
        case asBefore
    }

    public var name = "Texture Set"
    /// Width of the shared images, and their height when `trims` is off.
    public var size = 2048
    /// Take smaller images than `size` when they hold as much as the pictures that go in.
    public var fitsPictures = false
    /// Image points kept free between pieces.
    public var padding = 8
    public var detail = Detail.even
    public var rotation = UVPackSettings.Rotation.any
    /// Pieces that lie on top of each other and show the same material keep sharing one place.
    public var sharesPlaces = true
    /// Keep the earlier UV maps beside the new one.
    public var keepsMaps = true
    /// Halve the height of the images for as long as every piece keeps its size, instead of leaving the lower part empty.
    public var trims = true
    /// Cut rings, frames and curved pieces apart in the new map when that leaves much less of the images empty.
    public var splits = true

    /// The least height of an image, compared to its width.
    public static let flattest = 0.0625
    public static let sizes = 64...4096
    public static let paddings = 1...64
    public static let maximumObjects = 256

    public init(name: String = "Texture Set", size: Int = 2048, padding: Int = 8, detail: Detail = .even,
                rotation: UVPackSettings.Rotation = .any, sharesPlaces: Bool = true, keepsMaps: Bool = true, trims: Bool = true, splits: Bool = true) {
        self.name = name
        self.size = size
        self.padding = padding
        self.detail = detail
        self.rotation = rotation
        self.sharesPlaces = sharesPlaces
        self.keepsMaps = keepsMaps
        self.trims = trims
        self.splits = splits
    }

    public func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 100,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw PolyCoreError.invalidOperation("Give the texture set a name of up to 100 bytes.")
        }
        guard Self.sizes.contains(size) else {
            throw PolyCoreError.invalidOperation("Choose an image size from \(Self.sizes.lowerBound) to \(Self.sizes.upperBound).")
        }
        guard Self.paddings.contains(padding), padding * 8 <= size else {
            throw PolyCoreError.invalidOperation("Choose a padding from 1 to 64 pixels that is at most an eighth of the image size.")
        }
    }
}

/// One thing that can be carried from a detailed model to its low-poly copy.
public enum DetailMap: String, CaseIterable, Codable, Sendable {
    case color, roughness, metal, glow, normal, occlusion, curvature, height

    public var displayName: String {
        switch self {
        case .color: "Color"
        case .roughness: "Roughness"
        case .metal: "Metal"
        case .glow: "Glow"
        case .normal: "Normal"
        case .occlusion: "Occlusion"
        case .curvature: "Curvature"
        case .height: "Height"
        }
    }

    /// Curvature and height are data for other tools. No part of a material shows them.
    public var isShown: Bool { self != .curvature && self != .height }
}

/// A low-poly object and the detailed objects it stands for.
public struct DetailPair: Sendable, Equatable {
    public var low: ObjectID
    public var high: [ObjectID]

    public init(low: ObjectID, high: [ObjectID]) {
        self.low = low
        self.high = high
    }

    private static let lowEndings = ["_low", "_lp", "-low", " low", ".low"]
    private static let highEndings = ["_high", "_hp", "-high", " high", ".high"]

    /// Finds pairs by name, such as `Barrel_low` with `Barrel_high` and `Barrel_high_bolts`.
    /// `ids` limits the search to some objects, or to their partners when only one side is chosen.
    public static func matching(_ ids: [ObjectID]? = nil, in snapshot: DocumentSnapshot) -> [DetailPair] {
        func stem(_ name: String, _ endings: [String], open: Bool) -> String? {
            let name = name.lowercased()
            for ending in endings {
                if name.hasSuffix(ending), name.count > ending.count { return String(name.dropLast(ending.count)) }
                if open, let range = name.range(of: ending, options: .backwards), range.lowerBound > name.startIndex,
                   name[range.upperBound...].first.map({ !$0.isLetter }) == true {
                    return String(name[..<range.lowerBound])
                }
            }
            return nil
        }
        var lows = [(ObjectID, String)](), highs = [String: [ObjectID]]()
        for id in snapshot.objectOrder {
            guard let object = snapshot.objects[id], object.kind.meshData != nil else { continue }
            if let key = stem(object.name, lowEndings, open: false) {
                lows.append((id, key))
            } else if let key = stem(object.name, highEndings, open: true) {
                highs[key, default: []].append(id)
            }
        }
        let wanted = ids.map(Set.init)
        return lows.compactMap { low, key in
            guard let found = highs[key], wanted.map({ $0.contains(low) || !$0.isDisjoint(with: found) }) ?? true else { return nil }
            return DetailPair(low: low, high: found)
        }
    }

    /// Where the detailed objects have to go to lie on their light copies. Empty when all of them are close enough to find.
    /// Moves only the detailed objects, and those of one pair together.
    public static func moves(_ pairs: [DetailPair], in snapshot: DocumentSnapshot) -> [ObjectID: Transform] {
        func box(_ ids: [ObjectID]) -> (center: SIMD3<Double>, size: Double)? {
            var low = SIMD3(repeating: Double.infinity), high = -low
            for id in ids {
                guard let mesh = (snapshot.objects[id]?.kind.meshData?.meshID).flatMap({ snapshot.meshes[$0] }), mesh.vertexCount > 0 else { continue }
                let bounds = mesh.bounds, world = snapshot.worldMatrix(objectID: id)
                for i in 0..<8 {
                    let p = world * SIMD4(i & 1 == 0 ? bounds.min.x : bounds.max.x, i & 2 == 0 ? bounds.min.y : bounds.max.y,
                                          i & 4 == 0 ? bounds.min.z : bounds.max.z, 1)
                    low = simd_min(low, SIMD3(p.x, p.y, p.z))
                    high = simd_max(high, SIMD3(p.x, p.y, p.z))
                }
            }
            return low.x <= high.x ? ((low + high) / 2, simd_length(high - low)) : nil
        }
        func ancestors(_ id: ObjectID) -> Set<ObjectID> {
            var found = Set<ObjectID>(), next = snapshot.objects[id]?.parentID
            while let id = next, found.insert(id).inserted { next = snapshot.objects[id]?.parentID }
            return found
        }
        func origin(_ id: ObjectID) -> SIMD3<Double> { let m = snapshot.worldMatrix(objectID: id).columns.3; return SIMD3(m.x, m.y, m.z) }
        var moved = [ObjectID: Transform]()
        for pair in pairs {
            guard let main = pair.high.first, let light = box([pair.low]), let detailed = box(pair.high), light.size > 0,
                  ancestors(pair.low).isDisjoint(with: pair.high) else { continue }
            var offset = light.center - detailed.center
            guard simd_length(offset) > light.size * 0.05 else { continue }
            // Copies have their origins in the same spot, which fits better than the middle when one has more detail on a side.
            let copy = origin(pair.low) - origin(main)
            if simd_length(copy - offset) < light.size * 0.1 { offset = copy }
            for id in pair.high where moved[id] == nil && ancestors(id).isDisjoint(with: pair.high) {
                guard var place = snapshot.objects[id]?.transform else { continue }
                let parent = snapshot.worldMatrix(objectID: id) * place.matrix.inverse
                let step = parent.inverse * SIMD4(offset, 0)
                place.translation += SIMD3(step.x, step.y, step.z)
                if place.translation.isFinite { moved[id] = place }
            }
        }
        return moved
    }
}

public extension TextureSetSettings {
    /// Objects outside `ids` that use a mesh of one inside. A set needs all of them, because they get the same new UV map.
    static func missingCopies(_ ids: [ObjectID], in snapshot: DocumentSnapshot) -> [ObjectID] {
        let wanted = Set(ids), meshes = Set(ids.compactMap { snapshot.objects[$0]?.kind.meshData?.meshID })
        return snapshot.objectOrder.filter { id in
            guard !wanted.contains(id), let mesh = snapshot.objects[id]?.kind.meshData?.meshID else { return false }
            return meshes.contains(mesh)
        }
    }
}

public struct DetailBakeSettings: Sendable, Hashable {
    public var name = "Baked Textures"
    public var maps: Set<DetailMap> = [.color, .roughness, .metal, .glow, .normal, .occlusion]
    public var size = 2048
    /// Image points filled in around each piece.
    public var padding = 8
    /// How far from the low-poly surface detail is looked for, in meters of the low-poly object's own space.
    /// Nil follows the size of each object.
    public var distance: Double?
    public var occlusionSamples = 32
    /// Give all low-poly objects a new shared UV map first, so that each one has its own place.
    public var packs = false
    /// With a new map, make the images flatter instead of leaving their lower part empty.
    public var trims = true
    /// With a new map, cut rings and curved pieces apart when that leaves much less of the images empty.
    public var splits = true

    public static let sampleCounts = 4...256

    public init(name: String = "Baked Textures", maps: Set<DetailMap> = [.color, .roughness, .metal, .glow, .normal, .occlusion],
                size: Int = 2048, padding: Int = 8, distance: Double? = nil, occlusionSamples: Int = 32, packs: Bool = false, trims: Bool = true, splits: Bool = true) {
        self.name = name
        self.maps = maps
        self.size = size
        self.padding = padding
        self.distance = distance
        self.occlusionSamples = occlusionSamples
        self.packs = packs
        self.trims = trims
        self.splits = splits
    }

    /// The layout and drawing part of these settings.
    public var set: TextureSetSettings { .init(name: name, size: size, padding: padding, trims: trims, splits: splits) }

    public func validate() throws {
        try set.validate()
        guard !maps.isEmpty else { throw PolyCoreError.invalidOperation("Choose at least one map to bake.") }
        guard distance.map({ $0.isFinite && $0 > 1e-6 && $0 <= 1e4 }) ?? true else {
            throw PolyCoreError.invalidOperation("Give a search distance above zero, or leave it out.")
        }
        guard Self.sampleCounts.contains(occlusionSamples) else {
            throw PolyCoreError.invalidOperation("Choose 4 to 256 occlusion samples.")
        }
    }
}

/// What a texture set or a detail bake made. Nothing changes until `command` is committed.
public struct TextureSetResult: Sendable {
    /// Some pictures together. The file grows with their bytes, and the memory of a game with their points.
    public struct Pictures: Sendable, Equatable {
        public var count = 0, points = 0, bytes = 0

        public init(_ images: some Sequence<ImageResource>) {
            for image in images { count += 1; points += image.width * image.height; bytes += image.encodedBytes.count }
        }

        var words: String {
            let locale = Locale(identifier: "en_US_POSIX")
            func short(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...2)).locale(locale)) }
            let size = bytes < 1_000_000 ? "\(short(max(1, Double(bytes) / 1000))) KB" : "\(short(Double(bytes) / 1_000_000)) MB"
            return "\(count) with \(points < 1_000_000 ? points.formatted(.number.locale(Locale(identifier: "en_US"))) : short(Double(points) / 1_000_000) + " million") points, \(size)"
        }
    }

    /// One material with its images.
    public struct Made: Sendable, Equatable {
        public let materialID: MaterialID
        public let name: String
        /// New images by what they hold: color, surface (occlusion, roughness, metal), normal, glow, curvature, height.
        public let images: [String: ImageID]
        public let objectIDs: [ObjectID]
        /// Size of the images.
        public let width: Int
        public let height: Int
        /// Share of the images that shows a surface.
        public let coverage: Double
        /// Image points per meter of surface.
        public let pointsPerMeter: Double

        public init(materialID: MaterialID, name: String, images: [String: ImageID], objectIDs: [ObjectID], width: Int, height: Int,
                    coverage: Double, pointsPerMeter: Double) {
            self.materialID = materialID
            self.name = name
            self.images = images
            self.objectIDs = objectIDs
            self.width = width
            self.height = height
            self.coverage = coverage
            self.pointsPerMeter = pointsPerMeter
        }
    }

    /// One undo step.
    public let command: DocumentCommand
    /// At least one. There are more when the materials could not become one, such as for different clear coats.
    public let sets: [Made]
    public let materialsBefore: Int
    /// Share of the surface where no detailed model was found. Zero for a plain texture set.
    public let missed: Double
    public let notes: [String]
    /// Objects with faces that lie on others in their UV map, and so show the same part of the images. Only a detail bake looks for them.
    public var overlapping = [ObjectID]()
    /// The pictures that these objects showed before, and the new ones. Only for a plain texture set.
    public var before: Pictures?, after: Pictures?

    /// Both in one sentence.
    public static func note(_ before: Pictures, _ after: Pictures) -> String? {
        before.count > 0 && after.count > 0 ? "Pictures before: \(before.words). Now: \(after.words)." : nil
    }

    public init(command: DocumentCommand, sets: [Made], materialsBefore: Int, missed: Double, notes: [String]) {
        precondition(!sets.isEmpty)
        self.command = command
        self.sets = sets
        self.materialsBefore = materialsBefore
        self.missed = missed
        self.notes = notes
    }

    /// Each object once, also when its materials went into different sets.
    public var objectIDs: [ObjectID] {
        var seen = Set<ObjectID>()
        return sets.flatMap(\.objectIDs).filter { seen.insert($0).inserted }
    }
    // The first set, which is the only one in most cases.
    public var materialID: MaterialID { sets[0].materialID }
    public var images: [String: ImageID] { sets[0].images }
    public var width: Int { sets[0].width }
    public var height: Int { sets[0].height }
    public var coverage: Double { sets[0].coverage }
    public var pointsPerMeter: Double { sets[0].pointsPerMeter }
}
