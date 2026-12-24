import Foundation
import PolyCore
import PolyMetal

/// Engine, path tracing, region and shutter, read the same way by every tool that renders.
extension MCPToolRegistry {
    static let tracingProperties: [String: JSONValue] = [
        "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel (1-4096, default 32)."),
        "bounces": MCPSchemaBuilder.integer("Path tracer maximum bounces (1-16, default 6)."),
        "denoise": MCPSchemaBuilder.boolean("Remove path tracer noise (default true)."),
        "apertureFStop": MCPSchemaBuilder.number("Thin-lens depth-of-field aperture f-stop (0 = sharp pinhole, default 0)."),
        "focusDistance": MCPSchemaBuilder.number("Thin-lens focus distance in meters (default 6.0)."),
        "shutter": shutterProperty
    ]
    static let shutterProperty = MCPSchemaBuilder.number("Motion blur of the path tracer: part of a frame that the shutter is open, 0.1 to 1. Default 0 is off.")
    static let regionProperty = MCPSchemaBuilder.array(items: MCPSchemaBuilder.number("From 0 to 1"), description: "Render only a part of the picture: left, top, width and height, each from 0 to 1. Exported passes stay whole.")

    func renderEngineKind(_ args: [String: JSONValue], or standard: RenderEngineKind = .raster) throws -> RenderEngineKind {
        guard let raw = args["engine"]?.stringValue else { return standard }
        switch raw.lowercased() {
        case "raster": return .raster
        case "pathtracer", "path_tracer", "path-tracer": return .pathTracer
        default: throw MCPToolError(code: "INVALID_RENDER_ENGINE", message: "Unknown engine '\(raw)'.", suggestedAction: "Use 'raster' or 'pathtracer'.")
        }
    }

    func tracingSettings(_ args: [String: JSONValue], passes: Bool = false) throws -> PathTracerSettings {
        let spp = args["spp"]?.intValue ?? 32
        guard (1...4096).contains(spp) else { throw MCPToolError(code: "INVALID_SPP", message: "Path tracer spp \(spp) must be between 1 and 4096.") }
        let bounces = args["bounces"]?.intValue ?? 6
        guard (1...16).contains(bounces) else { throw MCPToolError(code: "INVALID_BOUNCES", message: "Path tracer bounces \(bounces) must be between 1 and 16.") }
        let fStop = args["apertureFStop"]?.doubleValue ?? 0
        guard fStop.isFinite && fStop >= 0 else { throw MCPToolError(code: "INVALID_APERTURE_FSTOP", message: "apertureFStop must be finite and >= 0 (0 = sharp pinhole).") }
        let focus = args["focusDistance"]?.doubleValue ?? 6
        guard focus.isFinite && focus > 0 else { throw MCPToolError(code: "INVALID_FOCUS_DISTANCE", message: "focusDistance must be finite and > 0 meters.") }
        return PathTracerSettings(samplesPerPixel: spp, maxBounces: bounces, enableDenoiser: args["denoise"]?.boolValue ?? true, apertureFStop: fStop,
                                  focusDistance: max(0.05, focus), enableAOVExport: passes, motionBlurShutter: try shutter(args))
    }

    func shutter(_ args: [String: JSONValue]) throws -> Double {
        guard let raw = args["shutter"] else { return 0 }
        guard let value = raw.doubleValue, value == 0 || (0.1...1).contains(value) else {
            throw MCPToolError(code: "INVALID_SHUTTER", message: "shutter is 0 for no motion blur, or 0.1 to 1.")
        }
        return value
    }

    func refuseMotionBlur(_ args: [String: JSONValue], on engine: RenderEngineKind) throws {
        guard try shutter(args) > 0, let reason = engine.motionBlurRefusal else { return }
        throw MCPToolError(code: "SHUTTER_NEEDS_PATHTRACER", message: reason, suggestedAction: "Use engine: 'pathtracer' with shutter.")
    }

    func renderRegion(_ args: [String: JSONValue], width: Int, height: Int) throws -> FilmRegion? {
        guard let raw = args["region"] else { return nil }
        do { return try FilmRegion.part(typed: (raw.arrayValue ?? []).map { $0.doubleValue ?? .nan }, width: width, height: height) } catch {
            throw MCPToolError(code: "INVALID_REGION", message: error.localizedDescription, suggestedAction: "Use a list such as [0.25, 0.25, 0.5, 0.5].")
        }
    }
}
