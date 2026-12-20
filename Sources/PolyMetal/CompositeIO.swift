import Foundation
import PolyCore

/// Boundary conversions. Files and scene renders are resolved by the caller,
/// so a graph from a document never grants access to arbitrary filesystem paths.
public enum CompositeIO {
    public static func read(from url: URL) throws -> LinearFilm {
        switch url.pathExtension.lowercased() {
        case "exr": return try EXRFilmReader.read(from: url)
        case "png", "jpg", "jpeg", "tiff", "tif":
            return try image(Data(contentsOf: url, options: .mappedIfSafe))
        default: throw CompositeError("Supply a supported image or a decoded movie frame.")
        }
    }

    public static func image(_ data: Data) throws -> LinearFilm {
        guard let decoded = ColorService.decodeRGBA8(data: data, isSRGB: true) else {
            throw CompositeError("Cannot decode image into sRGB.")
        }
        let pixels = stride(from: 0, to: decoded.bytes.count, by: 4).map { i in
            let a = Float(decoded.bytes[i+3]) / 255
            return SIMD4<Float>(ColorService.sRGBToLinear(Float(decoded.bytes[i]) / 255) * a,
                                ColorService.sRGBToLinear(Float(decoded.bytes[i+1]) / 255) * a,
                                ColorService.sRGBToLinear(Float(decoded.bytes[i+2]) / 255) * a, a)
        }
        return film(width: decoded.width, height: decoded.height, pixels: pixels)
    }

    static func film(width: Int, height: Int, pixels: [SIMD4<Float>]) -> LinearFilm {
        var film = LinearFilm(width: width, height: height,
                              metadata: ["macpoly/workingSpace": "Linear Rec.709", "macpoly/alpha": "premultiplied"])
        film.setRGBA("ViewLayer.Combined", pixels)
        return film
    }

    public static func png(_ film: LinearFilm, color: FilmColorConfiguration? = nil) throws -> Data {
        try color?.validate()
        let source = try CompositePlanes(film, .init("Image"))
        let pixels = source.tile(.init(x: 0, y: 0, width: film.width, height: film.height)).pixels
        let bytes: [UInt8]
        if let color { bytes = color.displayRGBA8(pixels, premultiplied: true) }
        else {
            var rgba = [UInt8]()
            rgba.reserveCapacity(pixels.count * 4)
            for p in pixels {
                let inv: Float = p.w > 0 ? 1 / p.w : 0
                rgba.append(ColorService.linearToSRGB8(p.x * inv))
                rgba.append(ColorService.linearToSRGB8(p.y * inv))
                rgba.append(ColorService.linearToSRGB8(p.z * inv))
                rgba.append(ColorService.linearToUInt8(p.w))
            }
            bytes = rgba
        }
        return try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: film.width,
                                                    height: film.height, transparentBackground: true)
    }

    public static func write(_ film: LinearFilm, to url: URL, color: FilmColorConfiguration? = nil) throws {
        switch url.pathExtension.lowercased() {
        case "png": try png(film, color: color).write(to: url, options: .atomic)
        case "exr":
            try color?.validate()
            var output = film
            if let color { output.metadata.merge(color.metadata) { _, new in new } }
            try EXRFilmWriter.write(output, to: url)
        default: throw CompositeError("Choose a PNG or EXR output.")
        }
    }

    /// Old saved grades consume premultiplied 8-bit sRGB and emit opaque PNG.
    /// Keep the original byte path for legacy PNG clients.
    public static func legacyPNG(_ data: Data, graph: CompositeGraph) throws -> CompositorResult {
        let schedule = try graph.schedule()
        guard schedule.order.count == 4, graph.outputs.count == 1,
              case .input = schedule.order[0].operation, case .toDisplay8 = schedule.order[1].operation,
              case .legacyGrade(let pipeline) = schedule.order[2].operation,
              case .fromDisplay8 = schedule.order[3].operation, graph.outputs[0].node == schedule.order[3].id else {
            throw CompositeError("This graph is not an isolated legacy grade.")
        }
        let result = try CompositorProcessor.process(pngData: data, pipeline: pipeline)
        guard result.width == graph.canvas.width, result.height == graph.canvas.height else {
            throw CompositeError("The legacy image dimensions must match the canvas.")
        }
        return result
    }
}

struct CompositePlanes {
    let width: Int
    let planes: [FilmPlane]
    let names: [String]
    let straight: Bool

    init(_ film: LinearFilm, _ reference: CompositeReference) throws {
        guard (1...16384).contains(film.width), (1...16384).contains(film.height) else {
            throw CompositeError("Invalid film dimensions.")
        }
        width = film.width
        let prefix = [reference.layer, reference.pass].filter { !$0.isEmpty }.joined(separator: ".")
        func channel(_ key: String) -> String { prefix.isEmpty ? key : prefix + "." + key }
        var required: [String]
        switch reference.socket {
        case .color:
            guard (film.metadata["macpoly/workingSpace"] ?? "Linear Rec.709") == "Linear Rec.709",
                  ["premultiplied", "straight"].contains(film.metadata["macpoly/alpha"] ?? "premultiplied") else {
                throw CompositeError("Convert this source to Linear Rec.709 with declared alpha first.")
            }
            required = ["R","G","B"]
            if film.channels[channel("A")] != nil { required.append("A") }
        case .normal: required = ["X", "Y", "Z"]
        case .albedo: required = ["R", "G", "B"]
        case .motion:
            required = ["X", "Y"]
            if film.channels[channel("Z")] != nil { required += ["Z", "W"] }
        case .depth: required = ["Z"]
        case .mask:
            if film.channels[channel("Z")] != nil { required = ["Z"] }
            else if film.channels[channel("X")] != nil { required = ["X"] }
            else { required = ["R"] }
        case .id: required = ["ID"]
        case .crypto: required = ["R","G","B","A"]
        case .straight, .display8: throw CompositeError("Use a conversion node for this type.")
        }
        straight = reference.socket == .color && film.metadata["macpoly/alpha"] == "straight"
        names = required.map(channel)
        planes = try names.map { name in
            guard let plane = film.channels[name], plane.count == film.width * film.height else {
                throw CompositeError("Missing or incomplete \(reference.source) channel \(name).")
            }
            switch (reference.socket, plane) {
            case (.id, .uint), (.crypto, .float): break
            case (.id, _), (.crypto, _), (_, .uint):
                throw CompositeError("Incompatible channel precision for \(name).")
            default: break
            }
            return plane
        }
    }

    func tile(_ region: FilmRegion) -> CompositeTile {
        var pixels = [SIMD4<Float>](repeating: SIMD4(0,0,0,1), count: region.width * region.height)
        for (component, plane) in planes.enumerated() {
            func copy(_ read: (Int) -> Float) {
                var j = 0
                for y in region.y..<(region.y + region.height) {
                    let row = y * width + region.x
                    for x in 0..<region.width {
                        pixels[j][component] = read(row + x)
                        j += 1
                    }
                }
            }
            switch plane {
            case .float(let values): copy { values[$0] }
            case .half(let values): copy { Float(values[$0]) }
            case .uint(let values): copy { Float(bitPattern: values[$0]) }
            }
        }
        if straight {
            for i in pixels.indices {
                let p = pixels[i]
                pixels[i] = p * SIMD4(p.w, p.w, p.w, 1)
            }
        }
        return CompositeTile(region: region, pixels: pixels)
    }
}
