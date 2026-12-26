import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyMetal

extension MCPToolRegistry {
    static let lightLayerSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "light_layers",
                description: "Render a ray traced picture and split its light into layers for compositing: matte light, reflections, light through glass, glow, fog, direct light, bounced light and shadow. The reply says how much light each one holds.",
                inputSchema: S.object(properties: [
                    "layers": S.array(items: S.string("Layer", enumValues: LightLayer.allCases.map(\.rawValue)),
                                      description: "Layers to save or return. All by default. matte, reflections, throughGlass, glow and fog add up to the picture."),
                    "outputPath": S.string("Path of an .exr file that holds the picture and the layers in full range, for compositing."),
                    "outputDirectory": S.string("Folder for the picture and each layer as PNG files, to look at. Layers without light are left out."),
                    "camera": S.string("Camera name or UUID. The shot camera by default."),
                    "frame": S.integer("Frame. The first by default."),
                    "width": S.integer("Width in pixels. The layers fit up to 4096 by 2160."),
                    "height": S.integer("Height in pixels."),
                    "samples": S.integer("Samples for each pixel, 1 to 4096. More gives less grain."),
                    "includeImages": S.boolean("Return the layers as pictures in the reply too, in the order of the reply. Name a few layers to keep it short.")
                ]))
        ]
    }()

    /// The last picture, so that asking for another layer does not trace it again.
    struct KeptLightLayers: Sendable {
        struct Key: Equatable, Sendable {
            let document: DocumentID, revision, generation: UInt64
            let camera: ObjectID?, frame, width, height: Int
            let settings: PathTracerSettings
        }
        let key: Key, packet: RenderPacket, picture: LightLayerPicture
    }

    func handleLightLayers(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_LIGHT_LAYERS", message: message) }
        func whole(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.intValue, range.contains(value) else { throw fail("Give '\(key)' as a whole number from \(range.lowerBound) to \(range.upperBound).") }
            return value
        }
        func place(_ key: String) -> URL? { args[key]?.stringValue.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : resolvePathURL($0) } }
        var layers = LightLayer.allCases
        if let raw = args["layers"] {
            guard let names = raw.arrayValue, !names.isEmpty else { throw fail("Give 'layers' as a list with at least one layer, or leave it out for all of them.") }
            let chosen = try names.map { name -> LightLayer in
                guard let text = name.stringValue, let layer = LightLayer(rawValue: text) else {
                    throw fail("There is no such layer. Choose from \(LightLayer.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                return layer
            }
            layers = layers.filter(chosen.contains)
        }
        let file = place("outputPath"), folder = place("outputDirectory"), includesImages = args["includeImages"]?.boolValue == true
        guard file != nil || folder != nil || includesImages else { throw fail("Give outputPath, outputDirectory, or includeImages as true.") }
        if let file, file.pathExtension.lowercased() != "exr" { throw fail("Choose an .exr file for outputPath. Use outputDirectory for PNG files.") }

        let snapshot = await host.readSnapshot(), settings = snapshot.renderSettings, size = RenderSettings.minDimension...RenderSettings.maxDimension
        let width = try whole("width", size) ?? settings.width, height = try whole("height", size) ?? settings.height
        let frame = try whole("frame", 0...1_000_000) ?? 0
        let camera = try args["camera"].map { raw -> ObjectID in
            guard let name = raw.stringValue else { throw fail("Give 'camera' as a name.") }
            let object = try resolveObject(name, in: snapshot)
            guard object.kind.cameraData != nil else { throw fail("\(object.name) is not a camera.") }
            return object.id
        }
        let tracing = settings.pathTracing(samples: try whole("samples", 1...4096)), transparent = settings.transparentBackground
        let key = KeptLightLayers.Key(document: snapshot.documentID, revision: snapshot.revision, generation: snapshot.generation, camera: camera, frame: frame,
                           width: width, height: height, settings: tracing)
        do {
            let known = renderEngine.lastLightLayers.withLock { $0?.key == key ? $0 : nil }
            let packet = known?.packet ?? SceneEvaluator().evaluate(snapshot: snapshot, clipID: settings.activeClipID, frame: frame, quality: .full, cameraObjectID: camera,
                                                   aspectRatio: Double(width) / Double(height))
            let (picture, files, images) = try renderEngine.withPathTracer { tracer in
                let picture = try known?.picture ?? LightLayerPicture.trace(packet, width: width, height: height, settings: tracing, transparentBackground: transparent, with: tracer)
                let files = try folder.map { try tracer.writePictures(picture, layers: layers, to: $0, look: packet, sceneGlow: tracing.sceneGlow, transparentBackground: transparent) } ?? []
                let images = try includesImages ? picture.filled.filter(layers.contains).map { try tracer.finishedPNG(picture, layer: $0, look: packet) } : []
                return (picture, files, images)
            }
            // A large picture takes hundreds of megabytes, so it is not kept.
            renderEngine.lastLightLayers.withLock { $0 = width * height <= 1_100_000 ? KeptLightLayers(key: key, packet: packet, picture: picture) : nil }
            var written = files
            if let file {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try CompositeIO.write(picture.film(layers), to: file, color: packet.filmColor)
                written.append(file)
            }
            let filled = Set(picture.filled)
            let report = layers.map { layer -> JSONValue in
                var line: [String: JSONValue] = ["layer": .string(layer.rawValue), "title": .string(layer.title), "pass": .string(layer.pass), "isEmpty": .bool(!filled.contains(layer))]
                if let share = picture.shares[layer] { line["shareOfLight"] = .double((share * 1000).rounded() / 1000) }
                return .object(line)
            }
            return .json(.object(["layers": .array(report), "files": .array(written.map { .string($0.path) }), "width": .int(Int64(width)), "height": .int(Int64(height)),
                                  "tracedAgain": .bool(known == nil)]),
                         extraContent: images.map { .image(base64Data: $0.base64EncodedString(), mimeType: "image/png") })
        } catch let error as PolyCoreError { throw fail(error.localizedDescription) }
    }
}
