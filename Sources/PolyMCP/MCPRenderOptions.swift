import Foundation
import PolyCore
import PolyMetal

/// Engine, path tracing, region and shutter, read the same way by every tool that renders.
extension MCPToolRegistry {
    static let tameDotsProperty = MCPSchemaBuilder.number("Path tracer, 0 to 1000. Cap each bounce in multiples of white to reduce stray bright dots without denoising. Try 2, or 0 for no limit. Defaults to the project setting.")
    static let tracingProperties: [String: JSONValue] = [
        "quality": MCPSchemaBuilder.string("Path tracer quality. spp, bounces and denoise still win.", enumValues: ["draft", "good", "final"]),
        "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel (1-4096). Defaults to the project's Realistic settings, or 32."),
        "bounces": MCPSchemaBuilder.integer("Path tracer maximum bounces (1-16, default 6)."),
        "denoise": MCPSchemaBuilder.boolean("Remove path tracer noise (default true)."),
        "tameDots": tameDotsProperty,
        "sceneGlow": MCPSchemaBuilder.boolean("Path tracer: the scene's glow, as in the live view. Default from the project, or true."),
        "apertureFStop": MCPSchemaBuilder.number("Depth-of-field f-stop (0 = sharp). Defaults to the camera's own, then the project's."),
        "focusDistance": MCPSchemaBuilder.number("Focus distance in meters. Defaults to the camera's own, then the project's."),
        "shutter": shutterProperty
    ]
    static let shutterProperty = MCPSchemaBuilder.number("Path tracer motion blur: open part of a frame, 0.1 to 1. 0 is off. Default from the project.")
    static let regionProperty = MCPSchemaBuilder.array(items: MCPSchemaBuilder.number("From 0 to 1"), description: "Only a part of the picture: left, top, width, height, each 0 to 1. Exported passes stay whole.")

    func renderEngineKind(_ args: [String: JSONValue], or standard: RenderEngineKind = .raster) throws -> RenderEngineKind {
        guard let raw = args["engine"]?.stringValue else { return standard }
        switch raw.lowercased() {
        case "raster": return .raster
        case "pathtracer", "path_tracer", "path-tracer": return .pathTracer
        default: throw MCPToolError(code: "INVALID_RENDER_ENGINE", message: "Unknown engine '\(raw)'.", suggestedAction: "Use 'raster' or 'pathtracer'.")
        }
    }

    /// What the call leaves out comes from the Realistic settings of the project. A chosen f-stop or focus also wins over the camera's own.
    func tracingSettings(_ args: [String: JSONValue], in settings: RenderSettings, passes: Bool = false) throws -> PathTracerSettings {
        var saved = settings.pathTracing()
        if let raw = args["quality"] {
            guard let preset = RealisticPreset.builtIn.first(where: { $0.name.lowercased() == raw.stringValue }) else {
                throw MCPToolError(code: "INVALID_QUALITY", message: "Unknown quality.", suggestedAction: "Use draft, good or final.")
            }
            saved = preset.applied(to: saved)
        }
        let spp = args["spp"]?.intValue ?? saved.samplesPerPixel
        guard (1...4096).contains(spp) else { throw MCPToolError(code: "INVALID_SPP", message: "Path tracer spp \(spp) must be between 1 and 4096.") }
        let bounces = args["bounces"]?.intValue ?? saved.maxBounces
        guard (1...16).contains(bounces) else { throw MCPToolError(code: "INVALID_BOUNCES", message: "Path tracer bounces \(bounces) must be between 1 and 16.") }
        let fStop = args["apertureFStop"]?.doubleValue
        guard fStop.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw MCPToolError(code: "INVALID_APERTURE_FSTOP", message: "apertureFStop must be finite and >= 0 (0 = sharp pinhole).") }
        let focus = args["focusDistance"]?.doubleValue
        guard focus.map({ $0.isFinite && $0 > 0 }) ?? true else { throw MCPToolError(code: "INVALID_FOCUS_DISTANCE", message: "focusDistance must be finite and > 0 meters.") }
        let limit = args["tameDots"]?.doubleValue
        if args["tameDots"] != nil, limit.map({ (0...PathTracerSettings.maxBounceLimit).contains($0) }) != true {
            throw MCPToolError(code: "INVALID_TAME_DOTS", message: "tameDots must be between 0 and 1000 (0 = no limit).")
        }
        var result = settings.pathTracing(samples: spp, bounces: bounces, denoise: args["denoise"]?.boolValue ?? saved.enableDenoiser, fStop: fStop, focusDistance: focus.map { max(0.05, $0) },
                                          glow: args["sceneGlow"]?.boolValue, bounceLimit: limit)
        result.enableAOVExport = passes
        if let shutter = try shutter(args) { result.motionBlurShutter = shutter }
        return result
    }

    /// Why a region takes longer in a scene with glow. Nil when it does not.
    func glowRegionNote(_ snapshot: DocumentSnapshot, _ tracing: PathTracerSettings) -> String? {
        guard tracing.sceneGlow, snapshot.environment.postProcess.bloomEnabled, snapshot.environment.postProcess.bloomIntensity > 0 else { return nil }
        return "The region took longer because the glow of the scene reaches in from around it. Set sceneGlow to false for a quick look."
    }

    func shutter(_ args: [String: JSONValue]) throws -> Double? {
        guard let raw = args["shutter"], !raw.isNull else { return nil }
        guard let value = raw.doubleValue, value == 0 || (0.1...1).contains(value) else {
            throw MCPToolError(code: "INVALID_SHUTTER", message: "shutter is 0 for no motion blur, or 0.1 to 1.")
        }
        return value
    }

    func refuseMotionBlur(_ args: [String: JSONValue], on engine: RenderEngineKind) throws {
        guard let shutter = try shutter(args), shutter > 0, let reason = engine.motionBlurRefusal else { return }
        throw MCPToolError(code: "SHUTTER_NEEDS_PATHTRACER", message: reason, suggestedAction: "Use engine: 'pathtracer' with shutter.")
    }

    func renderRegion(_ args: [String: JSONValue], width: Int, height: Int) throws -> FilmRegion? {
        guard let raw = args["region"] else { return nil }
        do { return try FilmRegion.part(typed: (raw.arrayValue ?? []).map { $0.doubleValue ?? .nan }, width: width, height: height) } catch {
            throw MCPToolError(code: "INVALID_REGION", message: error.localizedDescription, suggestedAction: "Use a list such as [0.25, 0.25, 0.5, 0.5].")
        }
    }
}
