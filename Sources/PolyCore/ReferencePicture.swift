import Foundation
import simd

/// A picture to model against. It belongs to the working view only: the evaluated scene never carries one,
/// so renders, exports, print checks and bounds cannot see it.
public struct ReferencePicture: Identifiable, Equatable, Sendable {
    public enum Depth: String, CaseIterable, Sendable {
        /// Drawn after everything else in the background, whatever its position.
        case behind
        /// Drawn where it stands, so nearer parts of the model cover it.
        case inScene
    }

    public let id: UUID
    public var name: String
    public var imageID: ImageID
    /// Center of the picture in meters.
    public var position: SIMD3<Double>
    /// The picture's right is local +X, its top is +Y and it faces +Z.
    public var rotation: Quatd
    /// Width and height in meters.
    public var size: SIMD2<Double>
    public var opacity: Double
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var isVisible: Bool
    public var isLocked: Bool
    public var depth: Depth
    public var onlyStraightOn: Bool

    public init(id: UUID = UUID(), name: String, imageID: ImageID, position: SIMD3<Double> = .zero,
                rotation: Quatd = .identity, size: SIMD2<Double>, opacity: Double = 0.6,
                flipHorizontal: Bool = false, flipVertical: Bool = false, isVisible: Bool = true,
                isLocked: Bool = false, depth: Depth = .behind, onlyStraightOn: Bool = false) {
        self.id = id
        self.name = name
        self.imageID = imageID
        self.position = position
        self.rotation = rotation
        self.size = size
        self.opacity = opacity
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.isVisible = isVisible
        self.isLocked = isLocked
        self.depth = depth
        self.onlyStraightOn = onlyStraightOn
    }

    public static let maximumCount = 64
    public static let sizeRange = 1e-4...1e5
    static let maximumPosition = 1e7

    // MARK: - Direction

    public enum Facing: String, CaseIterable, Sendable {
        case front, back, left, right, top, bottom

        public var rotation: Quatd {
            switch self {
            case .front: .identity
            case .back: Quatd(axis: SIMD3(0, 1, 0), angleRadians: .pi)
            case .right: Quatd(axis: SIMD3(0, 1, 0), angleRadians: .pi / 2)
            case .left: Quatd(axis: SIMD3(0, 1, 0), angleRadians: -.pi / 2)
            case .top: Quatd(axis: SIMD3(1, 0, 0), angleRadians: -.pi / 2)
            case .bottom: Quatd(axis: SIMD3(1, 0, 0), angleRadians: .pi / 2)
            }
        }
    }

    /// The named side this picture faces, or nil when it is turned some other way.
    public var facing: Facing? {
        Facing.allCases.first { $0.rotation.angularDistanceDegrees(to: rotation) < 0.05 }
    }

    public var normal: SIMD3<Double> { rotation.rotate(SIMD3(0, 0, 1)) }

    /// `forward` is the direction the viewer looks in.
    public func isStraightOn(forward: SIMD3<Double>) -> Bool {
        guard let forward = forward.normalized() else { return false }
        return simd_dot(forward, normal) < -cos(3 * .pi / 180)
    }

    public func isShown(forward: SIMD3<Double>) -> Bool {
        isVisible && opacity > 0 && (!onlyStraightOn || isStraightOn(forward: forward))
    }

    // MARK: - Placement

    /// The side a viewer looking along `forward` would call the front of a new picture.
    public static func facing(forward: SIMD3<Double>) -> Facing {
        Facing.allCases.max { simd_dot($0.rotation.rotate(SIMD3(0, 0, 1)), -forward) < simd_dot($1.rotation.rotate(SIMD3(0, 0, 1)), -forward) }!
    }

    /// A picture as tall as the model it faces and centered on it, or 2 m tall and standing on the ground in an empty scene.
    public static func placed(name: String, image: ImageResource, facing: Facing, around bounds: BoundingBox3d) -> Self {
        let up = facing.rotation.rotate(SIMD3(0, 1, 0))
        let extent = bounds.isValid ? abs(simd_dot(bounds.max - bounds.min, up)) : 0
        let height = extent >= 0.001 ? min(extent, 1e4) : 2
        let center = bounds.isValid ? bounds.center : facing == .top || facing == .bottom ? .zero : SIMD3(0, height / 2, 0)
        var size = size(imageWidth: image.width, imageHeight: image.height, height: height)
        // A long strip keeps its shape inside the allowed range.
        size *= min(1, sizeRange.upperBound / size.x)
        size *= max(1, sizeRange.lowerBound / min(size.x, size.y))
        return Self(name: name, imageID: image.id, position: center, rotation: facing.rotation, size: size)
    }

    /// Moved sideways past any picture that faces the same way and is already at the same spot.
    public func beside(_ others: [Self]) -> Self {
        var result = self
        let right = frame.columns.0
        for _ in 0...others.count {
            guard let taken = others.first(where: {
                simd_dot($0.normal, normal) > 0.999 && simd_distance($0.position, result.position) < ($0.size.x + size.x) * 0.5
            }) else { break }
            // Measure from the other picture, so that the gap is the same however the two overlap.
            result.position += right * (simd_dot(taken.position - result.position, right) + (taken.size.x + size.x) * 0.55)
        }
        return result
    }

    /// Turned square to a viewer and moved to the middle of the view, as far away as it was.
    public mutating func face(eye: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>, distance: Double) {
        let back = simd_cross(right, up)
        rotation = Quatd.fromRotationMatrix(simd_double3x3(columns: (right, up, back))).normalized() ?? rotation
        let current = simd_dot(position - eye, -back)
        position = eye - back * (current > 0.01 ? current : distance)
    }

    /// Turned around a point in the scene.
    public mutating func turn(axis: SIMD3<Double>, radians: Double, around pivot: SIMD3<Double>) {
        let turn = Quatd(axis: axis, angleRadians: radians)
        rotation = (turn * rotation).normalized() ?? rotation
        position = pivot + turn.rotate(position - pivot)
    }

    /// Resized without changing its shape, as far as the allowed sizes go.
    public mutating func resize(by factor: Double) {
        guard factor.isFinite else { return }
        let least = Self.sizeRange.lowerBound / min(size.x, size.y), most = Self.sizeRange.upperBound / max(size.x, size.y)
        size *= min(max(abs(factor), least), most)
        size = simd_clamp(size, SIMD2(repeating: Self.sizeRange.lowerBound), SIMD2(repeating: Self.sizeRange.upperBound))
    }

    // MARK: - Points

    /// World position of a point on the picture as it is seen: (0, 0) is its top left, (1, 1) its bottom right.
    public func worldPoint(_ point: SIMD2<Double>) -> SIMD3<Double> {
        position + rotation.rotate(SIMD3((point.x - 0.5) * size.x, (0.5 - point.y) * size.y, 0))
    }

    /// Where a ray meets the picture's rectangle, from either side.
    public func hit(origin: SIMD3<Double>, direction: SIMD3<Double>) -> (point: SIMD2<Double>, distance: Double)? {
        let slope = simd_dot(direction, normal)
        guard abs(slope) > 1e-9 else { return nil }
        let distance = simd_dot(position - origin, normal) / slope
        guard distance.isFinite, distance > 0 else { return nil }
        let local = rotation.inverse.rotate(origin + direction * distance - position)
        let point = SIMD2(local.x / size.x + 0.5, 0.5 - local.y / size.y)
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
        return (point, distance)
    }

    /// The picture a press reaches, or nil. `nearest` is the distance to the model under the pointer. A picture that stands
    /// in the scene can be in front of the model. One that stays behind is reached only where nothing covers it.
    /// Hidden and locked pictures, and those this view does not show, are never picked.
    public static func pick(_ pictures: [Self], origin: SIMD3<Double>, direction: SIMD3<Double>, forward: SIMD3<Double>,
                            nearest: Double?) -> UUID? {
        let hits = pictures.compactMap { picture -> (picture: Self, distance: Double)? in
            guard !picture.isLocked, picture.isShown(forward: forward),
                  let hit = picture.hit(origin: origin, direction: direction) else { return nil }
            return (picture, hit.distance)
        }.sorted { $0.distance < $1.distance }
        if let front = hits.first(where: { $0.picture.depth == .inScene }), nearest.map({ front.distance < $0 }) ?? true {
            return front.picture.id
        }
        return nearest == nil ? hits.first?.picture.id : nil
    }

    /// Its right, up and facing directions.
    public var frame: simd_double3x3 {
        simd_double3x3(columns: (rotation.rotate(SIMD3(1, 0, 0)), rotation.rotate(SIMD3(0, 1, 0)), normal))
    }

    public var corners: [SIMD3<Double>] {
        [SIMD2(0.0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)].map(worldPoint)
    }

    /// The picture resized so that two marked points are `distance` meters apart. The first point stays where it is.
    public func calibrated(from a: SIMD2<Double>, to b: SIMD2<Double>, distance: Double) throws -> Self {
        guard [a.x, a.y, b.x, b.y].allSatisfy({ (0...1).contains($0) }) else {
            throw PolyCoreError.invalidOperation("Mark both points on the picture.")
        }
        guard distance.isFinite, distance > 0 else {
            throw PolyCoreError.invalidOperation("Type a distance greater than zero.")
        }
        let current = simd_distance(worldPoint(a), worldPoint(b))
        guard current > simd_length(size) * 1e-4 else {
            throw PolyCoreError.invalidOperation("Mark two points that are farther apart.")
        }
        var result = self
        result.size *= distance / current
        result.position += worldPoint(a) - result.worldPoint(a)
        try result.validate()
        return result
    }

    /// Width and height for a new picture that is `height` meters tall.
    public static func size(imageWidth: Int, imageHeight: Int, height: Double = 2) -> SIMD2<Double> {
        let aspect = Double(max(imageWidth, 1)) / Double(max(imageHeight, 1))
        return SIMD2(height * aspect, height)
    }

    // MARK: - Checks

    public func validate() throws {
        guard (1...160).contains(name.utf8.count), name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PolyCoreError.invalidOperation("Give the reference picture a name of 1 to 160 bytes.")
        }
        guard position.isFinite, abs(position).max() <= Self.maximumPosition, rotation.isNormalized else {
            throw PolyCoreError.invalidOperation("The reference picture's position or rotation is out of range.")
        }
        guard Self.sizeRange.contains(size.x), Self.sizeRange.contains(size.y) else {
            throw PolyCoreError.invalidOperation("Keep a reference picture between 0.1 mm and 100 km wide and tall.")
        }
        guard (0...1).contains(opacity) else {
            throw PolyCoreError.invalidOperation("Opacity runs from 0 to 1.")
        }
    }

    public static func validate(_ pictures: [Self], images: [ImageID: ImageResource]) throws {
        guard pictures.count <= maximumCount else {
            throw PolyCoreError.invalidOperation("Keep at most \(maximumCount) reference pictures in a scene.")
        }
        var ids = Set<UUID>()
        for picture in pictures {
            try picture.validate()
            guard ids.insert(picture.id).inserted else {
                throw PolyCoreError.duplicateIdentifier("Reference picture \(picture.id.uuidString)")
            }
            guard let image = images[picture.imageID] else { throw PolyCoreError.imageNotFound(picture.imageID) }
            guard image.format != .hdr else {
                throw PolyCoreError.invalidOperation("A reference picture cannot use an HDR environment image.")
            }
        }
    }

    /// Enforced for every edit, whoever makes it.
    static func validate(change old: [Self], to new: [Self], images: [ImageID: ImageResource]) throws {
        try validate(new, images: images)
        let next = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        for picture in old where picture.isLocked {
            guard var after = next[picture.id] else { throw locked(picture) }
            guard after.isLocked else { continue }
            after.name = picture.name
            after.isVisible = picture.isVisible
            guard after == picture else { throw locked(picture) }
        }
    }

    private static func locked(_ picture: Self) -> PolyCoreError {
        .invalidOperation("“\(picture.name)” is locked. Unlock the reference picture first.")
    }

    // MARK: - Edits

    /// One undo step that brings the picture file and its placement in together.
    public static func add(_ pictures: [(picture: Self, image: ImageResource)], in document: DocumentSnapshot) throws -> DocumentCommand {
        guard !pictures.isEmpty else { throw PolyCoreError.invalidOperation("Choose a picture to add.") }
        var next = document.referencePictures, images = document.images, added: [DocumentCommand] = []
        for (picture, image) in pictures {
            var picture = picture
            picture.name = uniqueName(picture.name, among: next)
            next.append(picture)
            if images[image.id] == nil {
                images[image.id] = image
                added.append(.addImage(image: image))
            }
        }
        try validate(next, images: images)
        return .batch(commands: added + [.setReferencePictures(next)],
                      label: pictures.count == 1 ? "Add Reference Picture" : "Add Reference Pictures")
    }

    public static func edit(_ id: UUID, in document: DocumentSnapshot, _ change: (inout Self) throws -> Void) throws -> DocumentCommand {
        var next = document.referencePictures
        guard let index = next.firstIndex(where: { $0.id == id }) else { throw missing }
        try change(&next[index])
        guard next[index].id == id else { throw missing }
        try validate(change: document.referencePictures, to: next, images: document.images)
        return .setReferencePictures(next)
    }

    public static func duplicate(_ id: UUID, newID: UUID = UUID(), in document: DocumentSnapshot) throws -> DocumentCommand {
        var next = document.referencePictures
        guard let index = next.firstIndex(where: { $0.id == id }) else { throw missing }
        let source = next[index]
        let copy = Self(id: newID, name: uniqueName(source.name, among: next), imageID: source.imageID,
                        position: source.position + source.rotation.rotate(SIMD3(source.size.x * 0.1, -source.size.y * 0.1, 0)),
                        rotation: source.rotation, size: source.size, opacity: source.opacity,
                        flipHorizontal: source.flipHorizontal, flipVertical: source.flipVertical,
                        depth: source.depth, onlyStraightOn: source.onlyStraightOn)
        next.insert(copy, at: index + 1)
        try validate(next, images: document.images)
        return .setReferencePictures(next)
    }

    public static func remove(_ id: UUID, in document: DocumentSnapshot) throws -> DocumentCommand {
        guard document.referencePictures.contains(where: { $0.id == id }) else { throw missing }
        let next = document.referencePictures.filter { $0.id != id }
        try validate(change: document.referencePictures, to: next, images: document.images)
        return .setReferencePictures(next)
    }

    private static var missing: PolyCoreError { .invalidOperation("That reference picture is no longer in the scene.") }

    static func uniqueName(_ wanted: String, among pictures: [Self]) -> String {
        let used = Set(pictures.map(\.name))
        var base = String(wanted.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.utf8.count > 150 { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = "Reference" }
        guard used.contains(base) else { return base }
        // "Side 2" continues as "Side 3".
        if let space = base.lastIndex(of: " "), let number = Int(base[base.index(after: space)...]), (2...999).contains(number) {
            base = String(base[..<space])
        }
        var number = 2
        while used.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}

extension DocumentSnapshot {
    /// Reference pictures are not scene content, so `referencedImages()` leaves these out.
    public var referencePictureImageIDs: Set<ImageID> { Set(referencePictures.map(\.imageID)) }

    /// Drop the files of removed pictures unless a material, the sky, another picture or an image link needs them.
    mutating func releaseImages(of old: [ReferencePicture]) {
        let gone = Set(old.map(\.imageID)).subtracting(referencePictureImageIDs).subtracting(referencedImages()).subtracting(compositeGraph?.imageIDs ?? [])
        guard !gone.isEmpty, unknownOptionalJSON["manifest:sourceInventory"] == nil else { return }
        for id in gone {
            images[id] = nil
            repairIssues.removeAll { $0.targetEntity == id.uuidString }
        }
    }
}
