import Foundation

/// How several textured objects become one material with one shared set of images.
public struct TextureSetSettings: Sendable, Equatable {
    public enum Detail: String, CaseIterable, Codable, Sendable {
        /// Every surface gets the same number of image points per meter.
        case even
        /// Pieces that had finer images keep more room than the others.
        case asBefore
    }

    public var name = "Texture Set"
    /// Width and height of the shared images.
    public var size = 2048
    /// Image points kept free between pieces.
    public var padding = 8
    public var detail = Detail.even
    public var rotation = UVPackSettings.Rotation.quarter
    /// Pieces that lie on top of each other and show the same material keep sharing one place.
    public var sharesPlaces = true
    /// Keep the earlier UV maps beside the new one.
    public var keepsMaps = true

    public static let sizes = 64...4096
    public static let paddings = 1...64
    public static let maximumObjects = 256

    public init(name: String = "Texture Set", size: Int = 2048, padding: Int = 8, detail: Detail = .even,
                rotation: UVPackSettings.Rotation = .quarter, sharesPlaces: Bool = true, keepsMaps: Bool = true) {
        self.name = name
        self.size = size
        self.padding = padding
        self.detail = detail
        self.rotation = rotation
        self.sharesPlaces = sharesPlaces
        self.keepsMaps = keepsMaps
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
}

public struct DetailBakeSettings: Sendable, Equatable {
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

    public static let sampleCounts = 4...256

    public init(name: String = "Baked Textures", maps: Set<DetailMap> = [.color, .roughness, .metal, .glow, .normal, .occlusion],
                size: Int = 2048, padding: Int = 8, distance: Double? = nil, occlusionSamples: Int = 32, packs: Bool = false) {
        self.name = name
        self.maps = maps
        self.size = size
        self.padding = padding
        self.distance = distance
        self.occlusionSamples = occlusionSamples
        self.packs = packs
    }

    /// The layout and drawing part of these settings.
    public var set: TextureSetSettings { .init(name: name, size: size, padding: padding) }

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
    /// One undo step.
    public let command: DocumentCommand
    public let materialID: MaterialID
    /// New images by what they hold: color, surface (occlusion, roughness, metal), normal, glow, curvature, height.
    public let images: [String: ImageID]
    public let objectIDs: [ObjectID]
    public let materialsBefore: Int
    /// Share of the image that shows a surface.
    public let coverage: Double
    /// Image points per meter of surface.
    public let pointsPerMeter: Double
    /// Share of the surface where no detailed model was found. Zero for a plain texture set.
    public let missed: Double
    public let notes: [String]

    public init(command: DocumentCommand, materialID: MaterialID, images: [String: ImageID], objectIDs: [ObjectID], materialsBefore: Int,
                coverage: Double, pointsPerMeter: Double, missed: Double, notes: [String]) {
        self.command = command
        self.materialID = materialID
        self.images = images
        self.objectIDs = objectIDs
        self.materialsBefore = materialsBefore
        self.coverage = coverage
        self.pointsPerMeter = pointsPerMeter
        self.missed = missed
        self.notes = notes
    }
}
