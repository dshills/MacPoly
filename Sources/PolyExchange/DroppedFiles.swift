import Foundation

/// Decides what each file dropped on a window is for. It reads names only, so every rule can be tested without a window.
public struct DroppedFiles: Equatable, Sendable {
    /// Where the menu command for a model file leads. A drop opens the same review or import.
    public enum ModelRoute: Equatable, Sendable {
        case glb, obj, fbx, usd, stl, blender, motionCapture
        /// A clip for Match Video.
        case video
        /// The Exchange Profiles review.
        case profile(ExchangeFormat)
    }

    public struct Model: Equatable, Sendable {
        public let url: URL
        public let route: ModelRoute
    }

    public struct Refusal: Equatable, Sendable {
        public let url: URL
        public let reason: String
    }

    public var pictures: [URL] = []
    public var models: [Model] = []
    public var projects: [URL] = []
    public var refusals: [Refusal] = []

    /// Models that the import window takes, all at once.
    public var scenes: [URL] { models.map(\.url).filter(Self.isScene) }
    /// Models with a window of their own.
    public var others: [Model] { models.filter { !Self.isScene($0.url) } }
    private static func isScene(_ url: URL) -> Bool { SceneImportPlan.format(of: url) != nil }

    public static let maximumCount = 64
    public static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff"]

    public var isEmpty: Bool { pictures.isEmpty && models.isEmpty && projects.isEmpty }

    /// One line for the status bar, or nil when every file has a use.
    public var refusalText: String? {
        guard let first = refusals.first else { return nil }
        let others = refusals.count - 1
        return first.reason + (others == 0 ? "" : " \(others) more \(others == 1 ? "file was" : "files were") not used.")
    }

    /// `exists` tells a file from a folder and from something that is gone. Tests pass their own.
    public init(_ urls: [URL], exists: (URL) -> (found: Bool, folder: Bool) = Self.look) {
        var seen = Set<URL>()
        for url in urls {
            let name = url.lastPathComponent
            func refuse(_ reason: String) { refusals.append(Refusal(url: url, reason: reason)) }
            guard url.isFileURL else {
                refuse("Only files can be dropped here. Save “\(name)” to your Mac first.")
                continue
            }
            guard seen.insert(url.standardizedFileURL).inserted else { continue }
            guard seen.count <= Self.maximumCount else {
                refuse("“\(name)” was left out. Drop at most \(Self.maximumCount) files at once.")
                continue
            }
            let item = exists(url), ext = url.pathExtension.lowercased()
            guard item.found else {
                refuse("“\(name)” could not be found.")
                continue
            }
            // A project is a folder that Finder shows as one file.
            if ext == "macpoly" {
                projects.append(url)
            } else if item.folder {
                refuse("“\(name)” is a folder. Drop the files inside it.")
            } else if Self.pictureExtensions.contains(ext) {
                pictures.append(url)
            } else if let route = Self.route(ext) {
                if case .profile(let format) = route {
                    let profile = ExchangeRegistry.profile(format, direction: .read)
                    guard profile.available else {
                        refuse("“\(name)” cannot be imported here. " + (profile.notes.first ?? "This Mac has no reader for it."))
                        continue
                    }
                }
                models.append(Model(url: url, route: route))
            } else if ext == "hdr" || ext == "exr" {
                refuse("“\(name)” is a lighting image. Choose it in the Lighting panel.")
            } else {
                refuse("“\(name)” is not a picture, model or project that MacPoly can open.")
            }
        }
    }

    public static func route(_ fileExtension: String) -> ModelRoute? {
        switch fileExtension.lowercased() {
        case "glb": .glb
        case "obj": .obj
        case "fbx": .fbx
        case "usdz", "usda", "usdc", "usd": .usd
        case "stl": .stl
        case "mp4", "mov", "m4v": .video
        case "blend": .blender
        case "bvh": .motionCapture
        case let other: ExchangeFormat(rawValue: other).map { .profile($0) }
        }
    }

    public static func look(_ url: URL) -> (found: Bool, folder: Bool) {
        var folder: ObjCBool = false
        let found = FileManager.default.fileExists(atPath: url.path, isDirectory: &folder)
        return (found, folder.boolValue)
    }
}
