import Foundation

/// Light and shadow that were traced once and kept in an image, so that a game shows them at almost no cost.
public struct BakedLight: Sendable, Hashable, Codable {
    /// An sRGB image with a UV map of its own, in which no two places of a surface share a point.
    public var texture: TextureBinding
    /// What white in the image stands for. A white wall in full light of strength 1 shows as white.
    public var strength: Double
    /// What the light was traced for. Nil for light from other apps and earlier projects.
    public var record: BakeRecord?

    public init(texture: TextureBinding, strength: Double, record: BakeRecord? = nil) {
        self.texture = texture
        self.strength = strength
        self.record = record
    }

    public static let strengths = 0.0001...10_000.0
}

public struct LightBakeSettings: Sendable, Hashable, Codable {
    /// Name of the image and of the new UV map.
    public var name = "Light"
    /// Width of the image. Light is soft, so it needs far fewer points than color.
    public var size = 512
    /// Rays that look around from every image point. More give less noise and take longer.
    public var samples = 64
    /// How often light passes on from surface to surface. Zero keeps only what lamps and the sky send directly.
    public var bounces = 3
    public var padding = 4
    /// Evens out noise without crossing edges.
    public var smooths = true

    public static let sizes = 64...2048
    public static let sampleCounts = 1...4096
    public static let bounceCounts = 0...16

    public init(name: String = "Light", size: Int = 512, samples: Int = 64, bounces: Int = 3, padding: Int = 4, smooths: Bool = true) {
        self.name = name
        self.size = size
        self.samples = samples
        self.bounces = bounces
        self.padding = padding
        self.smooths = smooths
    }

    public func validate() throws {
        guard Self.sizes.contains(size) else {
            throw PolyCoreError.invalidOperation("Choose an image size from \(Self.sizes.lowerBound) to \(Self.sizes.upperBound).")
        }
        guard Self.sampleCounts.contains(samples) else {
            throw PolyCoreError.invalidOperation("Choose \(Self.sampleCounts.lowerBound) to \(Self.sampleCounts.upperBound) rays for each point.")
        }
        guard Self.bounceCounts.contains(bounces) else {
            throw PolyCoreError.invalidOperation("Choose \(Self.bounceCounts.lowerBound) to \(Self.bounceCounts.upperBound) bounces.")
        }
        try TextureSetSettings(name: name, size: size, padding: padding).validate()
    }
}

/// What a light bake made. Nothing changes until `command` is committed.
public struct LightBakeResult: Sendable {
    /// One undo step.
    public let command: DocumentCommand
    public let imageID: ImageID
    public let objectIDs: [ObjectID]
    public let materialIDs: [MaterialID]
    public let width: Int
    public let height: Int
    /// Share of the image that shows a surface.
    public let coverage: Double
    /// Image points per meter of surface.
    public let pointsPerMeter: Double
    public let notes: [String]

    public init(command: DocumentCommand, imageID: ImageID, objectIDs: [ObjectID], materialIDs: [MaterialID], width: Int, height: Int,
                coverage: Double, pointsPerMeter: Double, notes: [String]) {
        self.command = command
        self.imageID = imageID
        self.objectIDs = objectIDs
        self.materialIDs = materialIDs
        self.width = width
        self.height = height
        self.coverage = coverage
        self.pointsPerMeter = pointsPerMeter
        self.notes = notes
    }
}

/// What a light bake into the points of meshes made. Nothing changes until `command` is committed.
public struct PointLightResult: Sendable {
    /// One undo step.
    public let command: DocumentCommand
    public let objectIDs: [ObjectID]
    /// Places that hold a light of their own. A hard edge has one for each side.
    public let points: Int
    public let notes: [String]

    public init(command: DocumentCommand, objectIDs: [ObjectID], points: Int, notes: [String]) {
        self.command = command
        self.objectIDs = objectIDs
        self.points = points
        self.notes = notes
    }
}

extension MaterialResource {
    public var withoutBakedLight: MaterialResource {
        guard bakedLight != nil else { return self }
        var copy = self
        copy.bakedLight = nil
        return copy
    }
}

extension DocumentSnapshot {
    /// UV maps that hold baked light. Files for engines write them right after the first map.
    public var bakedLightMaps: Set<UInt32> { Set(materials.values.compactMap { $0.bakedLight?.texture.uvLayerID }) }
}
