import Foundation
import simd

/// Lines that help to compose a picture. They show in the camera view only, never in a render.
public enum CameraGuide: String, Sendable, Hashable, Codable, CaseIterable {
    case thirds, center, diagonals, actionSafe, titleSafe

    /// The part of the picture that a safe area covers.
    public var safeFraction: Double? {
        switch self {
        case .actionSafe: 0.93
        case .titleSafe: 0.9
        default: nil
        }
    }
}

/// A picture or movie behind or in front of what one camera sees. It never shows in a render.
public struct CameraBackdrop: Identifiable, Sendable, Hashable, Codable {
    public enum Source: Sendable, Hashable, Codable {
        case picture(ImageID)
        /// A movie stays in its own file. The path is where it was when it was chosen.
        case movie(path: String)
    }

    public enum Fit: String, Sendable, Hashable, Codable, CaseIterable {
        /// Covers the whole picture and loses what sticks out.
        case fill
        /// Shows all of it, with room left over.
        case fit
        case stretch
    }

    public let id: UUID
    public var name: String
    public var source: Source
    public var opacity: Double
    public var isInFront: Bool
    public var fit: Fit
    public var isVisible: Bool
    /// The frame at which a movie starts.
    public var startFrame: Int

    public init(id: UUID = UUID(), name: String, source: Source, opacity: Double = 1, isInFront: Bool = false,
                fit: Fit = .fill, isVisible: Bool = true, startFrame: Int = 0) {
        self.id = id
        self.name = name
        self.source = source
        self.opacity = opacity
        self.isInFront = isInFront
        self.fit = fit
        self.isVisible = isVisible
        self.startFrame = startFrame
    }

    public var imageID: ImageID? { if case .picture(let id) = source { id } else { nil } }

    /// Seconds into the movie at a frame. The first and last pictures hold before and after it.
    public func movieTime(frame: Double, framesPerSecond: Double, duration: Double) -> Double {
        guard framesPerSecond > 0, duration.isFinite else { return 0 }
        return min(max((frame - Double(startFrame)) / framesPerSecond, 0), max(duration, 0))
    }

    /// Width and height as fractions of the camera picture.
    public func extent(aspectRatio: Double, pictureAspect: Double) -> SIMD2<Double> {
        guard fit != .stretch, aspectRatio > 0, pictureAspect > 0 else { return SIMD2(1, 1) }
        let wide = aspectRatio / pictureAspect
        return (wide > 1) == (fit == .fill) ? SIMD2(wide, 1) : SIMD2(1, 1 / wide)
    }
}

/// What a camera's own view shows around and over the picture.
public struct CameraViewfinder: Sendable, Hashable, Codable {
    public static let standard = CameraViewfinder()
    public static let maximumBackdrops = 8

    public var guides: Set<CameraGuide>
    /// How dark it is outside the picture, from 0 to 1.
    public var surround: Double
    /// Drawn in this order, so that the last one covers the others.
    public var backdrops: [CameraBackdrop]

    public init(guides: Set<CameraGuide> = [], surround: Double = 0.55, backdrops: [CameraBackdrop] = []) {
        self.guides = guides
        self.surround = surround
        self.backdrops = backdrops
    }

    private enum CodingKeys: String, CodingKey { case guides, surround, backdrops }

    /// A set has no order of its own, so the guides are written in the order of their list. Equal cameras are then equal files.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(CameraGuide.allCases.filter(guides.contains), forKey: .guides)
        try c.encode(surround, forKey: .surround)
        try c.encode(backdrops, forKey: .backdrops)
    }

    public func validate() throws {
        guard (0...1).contains(surround) else {
            throw PolyCoreError.invalidOperation("Choose a surround between 0 and 1.")
        }
        guard backdrops.count <= Self.maximumBackdrops else {
            throw PolyCoreError.invalidOperation("Keep at most \(Self.maximumBackdrops) background pictures on a camera.")
        }
        guard Set(backdrops.map(\.id)).count == backdrops.count else {
            throw PolyCoreError.invalidOperation("Each background picture needs its own identifier.")
        }
        for backdrop in backdrops {
            guard (0...1).contains(backdrop.opacity) else {
                throw PolyCoreError.invalidOperation("Choose a background opacity between 0 and 1.")
            }
            guard (-10_000_000...10_000_000).contains(backdrop.startFrame) else {
                throw PolyCoreError.invalidOperation("Choose a start frame inside the timeline.")
            }
            if case .movie(let path) = backdrop.source {
                guard path.hasPrefix("/"), path.utf8.count <= 4096, !path.contains("\0") else {
                    throw PolyCoreError.invalidOperation("Choose a movie file on this Mac.")
                }
            }
        }
    }
}

public extension CameraOptics {
    /// Free space around the picture in the camera view.
    static let viewfinderMargin = 1.28

    /// Width and height of the picture as fractions of the camera view. It is always in the middle.
    static func viewfinderFrame(pictureAspect: Double, viewAspect: Double) -> SIMD2<Double> {
        let picture = max(pictureAspect, 1e-6), view = max(viewAspect, 1e-6)
        return (view > picture ? SIMD2(picture / view, 1) : SIMD2(1, view / picture)) / viewfinderMargin
    }

    /// The same lens on a larger sensor, so that the camera view shows the whole picture and some room around it.
    /// `zoom` is how much wider the view is than the picture.
    func viewfinder(pictureAspect: Double, viewAspect: Double) -> (optics: CameraOptics, zoom: Double) {
        let picture = max(pictureAspect, 1e-6)
        let span = horizontalSpanMM(aspectRatio: picture)
        let zoom = 1 / Self.viewfinderFrame(pictureAspect: picture, viewAspect: viewAspect).x
        let shift = pictureShift(aspectRatio: picture)
        var optics = self
        optics.fit = .horizontal
        optics.sensorWidthMM = span * zoom
        optics.squeeze = 1
        optics.shiftX = shift.x / zoom
        optics.shiftY = shift.y / picture / zoom
        return (optics, zoom)
    }
}

public extension DocumentSnapshot {
    /// Pictures that a camera view shows. They have to stay in the project.
    var cameraBackdropImageIDs: Set<ImageID> {
        objects.values.reduce(into: []) { result, object in
            for backdrop in object.kind.cameraData?.viewfinder.backdrops ?? [] {
                if let id = backdrop.imageID { result.insert(id) }
            }
        }
    }

    /// Every picture that something still shows. Cleanup must keep these.
    var usedImageIDs: Set<ImageID> {
        referencedImages().union(referencePictureImageIDs).union(paintImageIDs).union(cameraBackdropImageIDs)
            .union(assetPreviewIDs).union(compositeGraph?.imageIDs ?? [])
    }
}

public extension LengthUnit {
    /// A distance as you would say it, such as 1.86 m or 4.6 cm.
    func spoken(_ meters: Double) -> String {
        if self == .meters, abs(meters) < 1 { return LengthUnit.centimeters.format(meters, maxFractionDigits: abs(meters) < 0.1 ? 1 : 0) }
        return format(meters, maxFractionDigits: 2)
    }
}
