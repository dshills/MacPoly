import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyMetal

extension MCPToolRegistry {
    static let lightMixSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "light_mix",
                description: "Change the strength and color of light groups in a finished ray traced picture without rendering it again. Use groupEach to set up individual controls. The next mix of the same picture is quick.",
                inputSchema: S.object(properties: [
                    "action": S.string("inspect lists groups. groupEach gives each ungrouped visible light its own group. picture renders the mix. apply gives the lights in the scene the strength and color of the mix, as one undo step.", enumValues: ["inspect", "groupEach", "picture", "apply"]),
                    "mixes": S.array(items: S.object(properties: [
                        "group": S.string("Group name. 'Other Light' is the sky, glowing surfaces and lights without a group."),
                        "stops": S.number("Change in stops, -8 to 8. Each step up doubles the light."),
                        "tint": S.vec3("Linear RGB that multiplies the color of the light."),
                        "on": S.boolean("false turns the group off.")
                    ], required: ["group"]), description: "Changes, one for each group. Groups that are left out stay as they are."),
                    "outputPath": S.string("Path of a .png or .exr file for the picture. An .exr also holds each light group."),
                    "camera": S.string("Camera name or UUID. The shot camera by default."),
                    "frame": S.integer("Frame. The first by default."),
                    "width": S.integer("Width in pixels."),
                    "height": S.integer("Height in pixels."),
                    "samples": S.integer("Samples for each pixel, 1 to 4096. More gives less grain."),
                    "includeImage": S.boolean("Return the picture in the reply too.")
                ], required: ["action"]))
        ]
    }()

    /// The last picture, so that the next mix does not trace it again.
    struct KeptLightMix: Sendable {
        struct Key: Equatable, Sendable {
            let document: DocumentID, revision, generation: UInt64
            let camera: ObjectID?, frame, width, height: Int
            let settings: PathTracerSettings
        }
        let key: Key, packet: RenderPacket, picture: LightMixPicture
    }

    func handleLightMix(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_LIGHT_MIX", message: message) }
        func whole(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.intValue, range.contains(value) else { throw fail("Give '\(key)' as a whole number from \(range.lowerBound) to \(range.upperBound).") }
            return value
        }
        let snapshot = await host.readSnapshot(), action = try requireString("action", in: args)
        let mixes = try lightMixes(args["mixes"])
        let groups = LightMix.lights(in: snapshot)
        func report(_ snapshot: DocumentSnapshot) -> JSONValue {
            .array(LightMix.lights(in: snapshot).sorted { $0.key < $1.key }.map { name, ids in
                .object(["group": .string(name), "lights": .array(ids.map { .string(snapshot.objects[$0]?.name ?? $0.uuidString) })])
            })
        }
        switch action {
        case "inspect":
            return .json(.object(["groups": report(snapshot), "limit": .int(Int64(LightGroupPasses.limit))]))
        case "groupEach":
            guard mixes.isEmpty else { throw fail("Use picture or apply to change a mix.") }
            if let command = LightMix.commandToGroupEachLight(in: snapshot) {
                let updated = try await host.applyCommand(command, label: "Group Lights").snapshot
                return .json(.object(["groups": report(updated), "changed": .bool(true)]))
            }
            if snapshot.objects.values.contains(where: { $0.renderVisible && $0.kind.lightData.map { $0.shaping.group == nil } == true }) {
                throw fail("Too many lights. Group related lights with light_edit first.")
            }
            return .json(.object(["groups": report(snapshot), "changed": .bool(false)]))
        case "apply":
            do {
                guard let command = try LightMix.command(for: mixes, in: snapshot) else { throw fail("Nothing would change. Give 'mixes' with a group of lights and stops, tint or on.") }
                let updated = try await host.applyCommand(command, label: "Mix Lights").snapshot
                return .json(.object(["groups": report(updated), "changed": .array(mixes.keys.sorted().map { .string($0) })]))
            } catch let error as PolyCoreError { throw fail(error.localizedDescription) }
        case "picture": break
        default: throw fail("Choose inspect, groupEach, picture or apply.")
        }

        guard !groups.isEmpty else { throw fail("This scene has no light groups. Use groupEach to set up individual controls.") }
        let output = args["outputPath"]?.stringValue.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : resolvePathURL($0) }
        guard output != nil || args["includeImage"]?.boolValue == true else { throw fail("Give outputPath, or includeImage as true.") }
        if let output, !["png", "exr"].contains(output.pathExtension.lowercased()) { throw fail("Choose a .png or .exr file.") }
        let settings = snapshot.renderSettings, size = RenderSettings.minDimension...RenderSettings.maxDimension
        let width = try whole("width", size) ?? settings.width, height = try whole("height", size) ?? settings.height
        let frame = try whole("frame", 0...1_000_000) ?? 0
        let camera = try args["camera"].map { raw -> ObjectID in
            guard let name = raw.stringValue else { throw fail("Give 'camera' as a name.") }
            let object = try resolveObject(name, in: snapshot)
            guard object.kind.cameraData != nil else { throw fail("\(object.name) is not a camera.") }
            return object.id
        }
        let tracing = settings.pathTracing(samples: try whole("samples", 1...4096))
        let clip = settings.activeClipID
        let key = KeptLightMix.Key(document: snapshot.documentID, revision: snapshot.revision, generation: snapshot.generation, camera: camera, frame: frame,
                           width: width, height: height, settings: tracing)
        do {
            let known = renderEngine.lastLightMix.withLock { $0?.key == key ? $0 : nil }
            let packet = known?.packet ?? SceneEvaluator().evaluate(snapshot: snapshot, clipID: clip, frame: frame, quality: .full, cameraObjectID: camera,
                                                   aspectRatio: Double(width) / Double(height))
            let transparent = settings.transparentBackground
            let (picture, png) = try renderEngine.withPathTracer { tracer in
                let picture = try known?.picture ?? LightMixPicture.trace(packet, width: width, height: height, settings: tracing, transparentBackground: transparent, with: tracer)
                return (picture, try tracer.finishedPNG(picture, mixes: mixes, look: packet, denoise: tracing.enableDenoiser, sceneGlow: tracing.sceneGlow, transparentBackground: transparent))
            }
            // A large picture takes hundreds of megabytes, so it is not kept.
            renderEngine.lastLightMix.withLock { $0 = width * height <= 1_100_000 ? KeptLightMix(key: key, packet: packet, picture: picture) : nil }
            var reply: [String: JSONValue] = ["groups": .array(picture.names.map { .string($0) }), "width": .int(Int64(width)), "height": .int(Int64(height)),
                                              "tracedAgain": .bool(known == nil)]
            if let output {
                try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
                if output.pathExtension.lowercased() == "exr" { try CompositeIO.write(picture.film(mixes), to: output, color: packet.filmColor) } else {
                    try png.write(to: output, options: .atomic)
                }
                reply["outputPath"] = .string(output.path)
            }
            return .json(.object(reply), extraContent: args["includeImage"]?.boolValue == true ? [.image(base64Data: png.base64EncodedString(), mimeType: "image/png")] : [])
        } catch let error as PolyCoreError { throw fail(error.localizedDescription) }
    }

    private func lightMixes(_ raw: JSONValue?) throws -> [String: LightMix] {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_LIGHT_MIX", message: message) }
        guard let raw else { return [:] }
        guard let list = raw.arrayValue else { throw fail("Give 'mixes' as a list.") }
        var mixes = [String: LightMix]()
        for item in list {
            guard let item = item.objectValue, let group = item["group"]?.stringValue else { throw fail("Each mix needs a 'group'.") }
            if let odd = item.keys.sorted().first(where: { !["group", "stops", "tint", "on"].contains($0) }) { throw fail("A mix has no setting named '\(odd)'.") }
            var mix = LightMix()
            if let value = item["stops"] {
                guard let stops = value.doubleValue else { throw fail("Give 'stops' as a number.") }
                mix.stops = stops
            }
            if let value = item["tint"] {
                guard let tint = value.vec3Value else { throw fail("Give 'tint' as [red, green, blue].") }
                mix.tint = tint
            }
            if let value = item["on"] {
                guard let on = value.boolValue else { throw fail("Give 'on' as true or false.") }
                mix.isOn = on
            }
            do { try mix.validate() } catch { throw fail(error.localizedDescription) }
            guard mixes.updateValue(mix, forKey: LightGroupPasses.label(group)) == nil else { throw fail("\(group) is in the list twice.") }
        }
        return mixes
    }
}
