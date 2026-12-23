import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import UniformTypeIdentifiers
import simd

extension PackageCodec {
    private static let referenceKeys: Set<String> = [
        "id", "name", "imageID", "position", "rotation", "size", "opacity", "flipHorizontal", "flipVertical",
        "visible", "locked", "depth", "onlyStraightOn"
    ]

    static func encodeReferencePictures(_ pictures: [ReferencePicture]) -> CanonicalJSONValue {
        .array(pictures.map { picture in
            .object([
                "id": .string(picture.id.uuidString.lowercased()), "name": .string(picture.name),
                "imageID": .string(picture.imageID.uuidString),
                "position": .array([.double(picture.position.x), .double(picture.position.y), .double(picture.position.z)]),
                "rotation": .array([.double(picture.rotation.x), .double(picture.rotation.y),
                                    .double(picture.rotation.z), .double(picture.rotation.w)]),
                "size": .array([.double(picture.size.x), .double(picture.size.y)]),
                "opacity": .double(picture.opacity),
                "flipHorizontal": .bool(picture.flipHorizontal), "flipVertical": .bool(picture.flipVertical),
                "visible": .bool(picture.isVisible), "locked": .bool(picture.isLocked),
                "depth": .string(picture.depth.rawValue), "onlyStraightOn": .bool(picture.onlyStraightOn)
            ])
        })
    }

    static func decodeReferencePictures(_ value: CanonicalJSONValue, member: String) throws -> [ReferencePicture] {
        func invalid(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let entries = value.arrayValue, (1...ReferencePicture.maximumCount).contains(entries.count) else {
            throw invalid("Invalid reference picture list.")
        }
        return try entries.map { entry in
            func numbers(_ value: CanonicalJSONValue?, _ count: Int) -> [Double]? {
                guard let array = value?.arrayValue, array.count == count else { return nil }
                let result = array.compactMap(\.doubleValue)
                return result.count == count ? result : nil
            }
            guard let record = entry.objectValue, Set(record.keys) == referenceKeys,
                  let id = record["id"]?.stringValue.flatMap(UUID.init(uuidString:)),
                  let name = record["name"]?.stringValue,
                  let image = record["imageID"]?.stringValue.flatMap(ImageID.init(uuidString:)),
                  let position = numbers(record["position"], 3), let rotation = numbers(record["rotation"], 4),
                  let size = numbers(record["size"], 2), let opacity = record["opacity"]?.doubleValue,
                  let horizontal = record["flipHorizontal"]?.boolValue, let vertical = record["flipVertical"]?.boolValue,
                  let visible = record["visible"]?.boolValue, let locked = record["locked"]?.boolValue,
                  let depth = record["depth"]?.stringValue.flatMap(ReferencePicture.Depth.init(rawValue:)),
                  let straight = record["onlyStraightOn"]?.boolValue else {
                throw invalid("Malformed or unsupported reference picture.")
            }
            let picture = ReferencePicture(
                id: id, name: name, imageID: image, position: SIMD3(position[0], position[1], position[2]),
                rotation: Quatd(x: rotation[0], y: rotation[1], z: rotation[2], w: rotation[3]),
                size: SIMD2(size[0], size[1]), opacity: opacity, flipHorizontal: horizontal, flipVertical: vertical,
                isVisible: visible, isLocked: locked, depth: depth, onlyStraightOn: straight)
            do { try picture.validate() } catch { throw invalid(error.localizedDescription) }
            return picture
        }
    }
}

/// Reads a PNG, JPEG, HEIC or TIFF picture for use as a reference: upright, bounded, and in a format packages store.
public enum ReferenceImageFile {
    public static let types: [UTType] = [.png, .jpeg, .heic, .heif, .tiff]
    public static let maximumFileBytes = 256 << 20
    public static let maximumSourceAxis = 32_768
    public static let maximumSourcePixels = 400_000_000
    /// Longer pictures are stored at this size.
    public static let maximumAxis = 4096

    public struct Failure: LocalizedError, Equatable {
        public let message: String
        public var errorDescription: String? { message }
    }

    public static func load(from url: URL) throws -> ImageResource {
        let name = url.lastPathComponent
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(handle.fileDescriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                throw Failure(message: "“\(name)” is not a picture file.")
            }
            guard info.st_size <= Int64(maximumFileBytes) else {
                throw Failure(message: "“\(name)” is larger than 256 MB. Save a smaller copy.")
            }
            data = try handle.read(upToCount: maximumFileBytes + 1) ?? Data()
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure(message: "“\(name)” could not be read. \(error.localizedDescription)")
        }
        return try load(data: data, name: name)
    }

    public static func load(data: Data, name: String) throws -> ImageResource {
        guard data.count <= maximumFileBytes else {
            throw Failure(message: "“\(name)” is larger than 256 MB. Save a smaller copy.")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), types.contains(type) else {
            throw Failure(message: "“\(name)” is not a PNG, JPEG, HEIC or TIFF picture.")
        }
        guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, isComplete(data, type) else {
            throw Failure(message: "“\(name)” is damaged or incomplete.")
        }
        guard max(width, height) <= maximumSourceAxis, width * height <= maximumSourcePixels else {
            throw Failure(message: "“\(name)” is \(width) × \(height) pixels, which is too large. Save a smaller copy.")
        }
        try Task.checkCancellation()
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        if orientation == 1, max(width, height) <= maximumAxis, type == .png || type == .jpeg {
            let header = try ImageHeaderInspector.inspect(data: data, memberName: name)
            return ImageResource(name: name, format: header.format, width: header.width, height: header.height, encodedBytes: data)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), maximumAxis),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure(message: "“\(name)” is damaged or incomplete.")
        }
        try Task.checkCancellation()
        let opaque = properties[kCGImagePropertyHasAlpha] as? Bool != true
        let format: ImageFormat = opaque && type != .png && type != .tiff ? .jpeg : .png
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, (format == .jpeg ? UTType.jpeg : .png).identifier as CFString, 1, nil) else {
            throw Failure(message: "“\(name)” could not be converted.")
        }
        CGImageDestinationAddImage(destination, upright, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure(message: "“\(name)” could not be converted.") }
        return ImageResource(name: name, format: format, width: upright.width, height: upright.height, encodedBytes: output as Data)
    }

    /// ImageIO fills the missing part of a cut-off PNG or JPEG with gray and reports success.
    private static func isComplete(_ data: Data, _ type: UTType) -> Bool {
        if type == .jpeg { return data.range(of: Data([0xFF, 0xD9]), options: .backwards) != nil }
        guard type == .png else { return true }
        var offset = 8
        while data.count - offset >= 12 {
            let start = data.startIndex + offset
            let length = data[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
            if data[start + 4..<start + 8].elementsEqual("IEND".utf8) { return true }
            offset += length + 12
        }
        return false
    }
}
