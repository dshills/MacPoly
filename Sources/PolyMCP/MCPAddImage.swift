import CoreGraphics
import Foundation
import ImageIO
import PolyCore

/// Brings a small picture into the project, from a file or from a list of colors.
extension MCPToolRegistry {
    static let addImageSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "image_add",
            description: "Add an image to the project for use as a texture, from a PNG or JPEG file or as a color palette. "
                + "One palette texture (atlas) lets many objects share one material, which game engines like. The reply gives the UV of the middle of every color. "
                + #"Then use build_steps: {"op":"material.texture","materialID":"Hero","channel":"baseColor","imageID":"Palette"}, and mesh.add with uvs. "#
                + #"Example colors: [["#6b4a2f","#d9b38c"],["#2f5d3a","#e8e2d0"]]."#,
            inputSchema: S.object(properties: [
                "name": S.string("Name of the image. A file keeps its own name by default."),
                "path": S.string("Absolute path of a PNG or JPEG file, at most 16 MB and 8192 pixels a side."),
                "colors": S.array(items: S.array(items: S.string("Color such as #6b4a2f, or #6b4a2f80 with alpha."), description: "One row, from left to right."),
                                  description: "Rows of colors from top to bottom, all of the same length, instead of a file."),
                "cellSize": S.integer("Pixels per color, 1 to 256. Default 16.")
            ]))]
    }()

    func handleImageAdd(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String, _ next: String? = nil) -> MCPToolError { MCPToolError(code: "INVALID_IMAGE", message: message + " Nothing was changed.", suggestedAction: next) }
        guard (args["path"] == nil) != (args["colors"] == nil) else { throw fail("Give either a path or colors.") }
        var image: ImageResource, cells: JSONValue?
        if let path = args["path"]?.stringValue {
            guard path.hasPrefix("/") else { throw fail("Use an absolute path that starts with a slash.") }
            guard FileManager.default.isReadableFile(atPath: path) else { throw fail("There is no readable file at \(path).") }
            do { image = try ExtensionImages.read([URL(filePath: path)])[0] }
            catch { throw fail("This file cannot be used.", "Use a complete PNG or JPEG of at most 16 MB and 8192 pixels a side.") }
            if let name = args["name"]?.stringValue, !name.isEmpty { image.name = name }
        } else {
            let rows = (args["colors"]?.arrayValue ?? []).map { ($0.arrayValue ?? []).map { $0.stringValue ?? "" } }
            guard let wide = rows.first?.count, wide > 0, rows.allSatisfy({ $0.count == wide }) else {
                throw fail("colors has to be a list of rows that all have the same number of colors.", #"For one row write [["#6b4a2f","#d9b38c"]]."#)
            }
            let size = Int(args["cellSize"]?.intValue ?? 16), width = wide * size, height = rows.count * size
            guard (1...256).contains(size), width <= 4096, height <= 4096 else { throw fail("Use a cellSize from 1 to 256, and at most 4096 pixels a side.") }
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for (y, row) in rows.enumerated() {
                for (x, text) in row.enumerated() {
                    let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
                    guard [6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit), let number = UInt32(digits, radix: 16) else {
                        throw fail("'\(text.prefix(24))' in row \(y + 1) is not a color.", "Write colors as #6b4a2f.")
                    }
                    let whole = digits.count == 6 ? number << 8 | 255 : number
                    let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: whole >> UInt32($0)) }
                    for line in y * size..<(y + 1) * size {
                        for column in x * size..<(x + 1) * size { pixels.replaceSubrange((line * width + column) * 4..<(line * width + column) * 4 + 4, with: bytes) }
                    }
                }
            }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let source = CGDataProvider(data: Data(pixels) as CFData),
                  let picture = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: source, decode: nil,
                                        shouldInterpolate: false, intent: .defaultIntent) else { throw fail("The picture could not be made.") }
            let data = NSMutableData()
            guard let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw fail("The picture could not be made.") }
            CGImageDestinationAddImage(file, picture, nil)
            guard CGImageDestinationFinalize(file) else { throw fail("The picture could not be made.") }
            let name = args["name"]?.stringValue ?? ""
            image = ImageResource(name: name.isEmpty ? "Palette" : name, format: .png, width: width, height: height, encodedBytes: data as Data)
            cells = .array(rows.enumerated().map { y, row in
                .array(row.enumerated().map { x, color in
                    // V points down, as everywhere in a project.
                    .object(["color": .string(color), "uv": .array([.double((Double(x) + 0.5) / Double(wide)), .double((Double(y) + 0.5) / Double(rows.count))])])
                })
            })
        }
        let scene = await host.readSnapshot()
        guard !scene.images.values.contains(where: { $0.name == image.name }) else { throw fail("An image is already named '\(image.name)'.", "Use that one, or give another name.") }
        _ = try await host.applyCommand(.addImage(image: image), label: "Add \(image.name)")
        var reply: [String: JSONValue] = ["imageID": .string(image.id.uuidString), "name": .string(image.name), "width": .int(Int64(image.width)), "height": .int(Int64(image.height))]
        if let cells { reply["cells"] = cells }
        return .json(.object(reply))
    }
}
