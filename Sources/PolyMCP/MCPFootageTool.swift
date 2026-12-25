import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Finds how the camera of a video moved and puts that camera into the scene, with the video behind it.
extension MCPToolRegistry {
    static let footageSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func place(_ text: String) -> JSONValue { S.array(items: S.number("Pixel"), description: text + " [x, y] in pixels of the video, from its top left.") }
        return [MCPToolSchema(
            name: "match_video",
            description: "Find out how the camera of a video moved, so that 3D objects stand firmly in it. In one call and one undo step it adds a camera that moves as in the video, shows the video behind the scene, "
                + "and puts the floor of the video at height 0 with the middle of the scene on it. Works for a clip where nothing moves but the camera, filmed while walking a step or two. "
                + "Look at 'quality' in the reply: good, fair or poor, with advice for a better clip. If the floor is wrong, pass 'floor'. The size is a guess until you pass 'known'. "
                + "Set 'dryRun' to only measure. Takes about as long as the video lasts.",
            inputSchema: S.object(properties: [
                "path": S.string("The video: .mp4, .mov or .m4v, up to \(FootageMovie.mostPictures) pictures."),
                "from": S.number("First second of the video to use. Default its start."), "to": S.number("Last second to use. Default its end."),
                "lens": S.number("Focal length in millimeters for a 36 mm wide picture, when you know it. Otherwise it is found."),
                "floor": place("A place on the ground, which becomes the middle of the scene."),
                "floorFrame": S.integer("Picture in which 'floor' was chosen, from 0. Default the middle one."),
                "known": S.object(properties: ["start": place("One end."), "end": place("The other end."), "meters": S.number("The true length."), "frame": S.integer("Picture in which both were chosen. Default the middle one.")],
                                  required: ["start", "end", "meters"]),
                "dryRun": S.boolean("Only measure and change nothing. Default false.")
            ], required: ["path"]))]
    }()

    func handleMatchVideo(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if let schema = Self.footageSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        func pixel(_ value: JSONValue?, _ name: String) throws -> SIMD2<Double> {
            let both = value?.arrayValue?.compactMap(\.doubleValue) ?? []
            guard both.count == 2, both.allSatisfy(\.isFinite) else { throw MCPToolError(code: "INVALID_SETTING", message: "Give '\(name)' as [x, y]. Nothing was changed.") }
            return SIMD2(both[0], both[1])
        }
        let path = try requireString("path", in: args), url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath), snapshot = await host.readSnapshot()
        do {
            var part: ClosedRange<Double>?
            if args["from"] != nil || args["to"] != nil {
                let from = args["from"]?.doubleValue ?? 0, to = args["to"]?.doubleValue ?? 1e6
                guard from >= 0, from < to else { throw MCPToolError(code: "INVALID_SETTING", message: "'from' has to come before 'to'. Nothing was changed.") }
                part = from...to
            }
            let ground = try args["floor"].map { try pixel($0, "floor") }, known = try args["known"]?.objectValue.map { (try pixel($0["start"], "known.start"), try pixel($0["end"], "known.end"), $0["meters"]?.doubleValue ?? 0, $0["frame"]?.intValue.map { Int(clamping: $0) }) }
            let match = try await FootageMovie.match(url, part: part, lens: args["lens"]?.doubleValue), raw = match.solution, middle = raw.firstFrame + raw.poses.count / 2
            var placed: FootageSolution?, missing: String?
            if let ground {
                placed = try raw.standing(at: (ground, args["floorFrame"]?.intValue.map { Int(clamping: $0) } ?? middle))
            } else {
                do { placed = try raw.standing() } catch let error as TrackingError { missing = error.localizedDescription }
            }
            if let known { placed = try placed?.sized(from: known.0, to: known.1, frame: known.3 ?? middle, meters: known.2) }
            func number(_ value: Double) -> JSONValue { .double((value * 1000).rounded() / 1000) }
            let quality = raw.quality, isDry = args["dryRun"]?.boolValue ?? false
            var reply: [String: JSONValue] = [
                "quality": .string(quality.grade.rawValue), "offByPixels": number(quality.checkError), "points": .int(Int64(quality.points)),
                "width": .int(Int64(match.width)), "height": .int(Int64(match.height)), "fps": number(match.clip.rate.value),
                "firstFrame": .int(Int64(raw.firstFrame)), "frames": .int(Int64(raw.poses.count)), "lens": number(raw.camera.focalLengthMM), "sizeIsGuessed": .bool(known == nil)
            ]
            if !quality.advice.isEmpty { reply["advice"] = .string(quality.advice) }
            guard let placed else {
                reply["changed"] = .bool(false)
                reply["next"] = .string((missing ?? "No floor was found.") + " Look at a picture of the video and call again with 'floor'.")
                return .json(.object(reply))
            }
            let eyes = placed.poses.map(\.translation.y).sorted()
            reply["cameraHeight"] = number(eyes[eyes.count / 2])
            if !isDry {
                let made = try placed.command(for: match.clip, tracks: match.tracks, in: snapshot)
                _ = try await applyRigging(made.command, from: snapshot, label: "Match Video")
                reply["cameraID"] = .string(made.camera.uuidString)
            }
            reply["changed"] = .bool(!isDry)
            reply["next"] = .string(isDry ? "Call again without dryRun to add the camera." : "Put objects on the floor at height 0, near [0, 0, 0]. They stay in their place in the video.")
            return .json(.object(reply))
        } catch let error as TrackingError {
            throw MCPToolError(code: "VIDEO_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "MATCH_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch is CancellationError {
            throw MCPToolError(code: "CANCELLED", message: "The work was cancelled. Nothing was changed.")
        }
    }
}
