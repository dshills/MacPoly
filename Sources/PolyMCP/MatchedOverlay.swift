import CoreImage
import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Optional foreground and floor layers for a matched movie. No camera, lamp, or geometry is added to the scene.
struct MatchedOverlay: Sendable {
    private let tracking: TrackingProject?
    private let mask: TrackingMask?
    let catchesShadows: Bool
    private let direction: SIMD3<Double>?
    private let strength: Double

    static let schema: [String: JSONValue] = {
        typealias S = MCPSchemaBuilder
        let mask = S.object(properties: [
            "frame": S.integer("Absolute source frame, starting at 0."),
            "vertices": S.array(items: S.number("Pixel"), description: "Flat [x,y,...] in original video pixels, from top left. At least 3 points. Use the same point order in every key."),
            "feather": S.number("Edge softness in source pixels (0–128, default 1)."),
            "opacity": S.number("How much original footage to bring forward (0–1, default 1).")
        ], required: ["frame", "vertices"])
        return [
            "shadowCatcher": S.boolean("Cast soft shadows from visible meshes onto the matched video's floor (Y = 0). Requires backgroundVideo."),
            "shadowDirection": S.vec3("Optional world direction of the light rays [x, negative y, z]. Otherwise uses the brightest downward sun or a studio angle. Requires shadowCatcher."),
            "shadowStrength": S.number("Shadow darkness in linear light, 0–1 (default 0.6). Requires shadowCatcher."),
            "foregroundMask": S.array(items: mask, description: "A polygon in the original video that stays in front of objects and shadows. Ordered keys blend between frames and hold at each end. Requires backgroundVideo.")
        ]
    }()

    init(_ args: [String: JSONValue], tracking: TrackingProject?) throws {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "VIDEO_LAYER", message: message) }
        guard Self.schema.keys.allSatisfy({ args[$0] == nil }) || args["backgroundVideo"] != nil else {
            throw invalid("To catch shadows or keep a foreground object in front, supply backgroundVideo.")
        }
        guard let enabled = (args["shadowCatcher"] ?? .bool(false)).boolValue,
              enabled || (args["shadowDirection"] == nil && args["shadowStrength"] == nil) else {
            throw invalid("Set shadowCatcher to true to adjust the shadow.")
        }
        catchesShadows = enabled
        if let value = args["shadowDirection"] {
            guard let ray = value.vec3Value, let unit = finiteUnit(ray), unit.y < -0.01 else {
                throw invalid("Aim the light down toward the floor, for example [0.7, -1, -0.4].")
            }
            direction = unit
        } else { direction = nil }
        guard let amount = (args["shadowStrength"] ?? .double(0.6)).doubleValue, (0...1).contains(amount) else {
            throw invalid("Choose a shadow strength from 0 to 1.")
        }
        strength = amount
        self.tracking = tracking
        guard let keys = args["foregroundMask"] else { mask = nil; return }
        guard var project = tracking, let entries = keys.arrayValue, (1...4096).contains(entries.count) else {
            throw invalid("Supply at least one foreground polygon after matching the video.")
        }
        var shapes = [MaskShape](), total = 0
        for entry in entries {
            guard let frame = entry["frame"]?.intValue, let values = entry["vertices"]?.arrayValue,
                  (6...8192).contains(values.count), values.count.isMultiple(of: 2),
                  let feather = (entry["feather"] ?? .double(1)).doubleValue, (0...128).contains(feather),
                  let opacity = (entry["opacity"] ?? .double(1)).doubleValue else {
                throw invalid("Give each foreground key a frame and at least three x,y pairs. Use 0–128 pixels of feathering.")
            }
            total += values.count / 2
            guard total <= 1_000_000 else { throw invalid("Reduce the number of foreground points.") }
            let points: [SIMD2<Double>] = try stride(from: 0, to: values.count, by: 2).map { index in
                guard let x = values[index].doubleValue, let y = values[index+1].doubleValue else {
                    throw invalid("Use numeric pixel coordinates for the foreground polygon.")
                }
                return [x, y]
            }
            shapes.append(.init(frame: frame, vertices: points, feather: feather, opacity: opacity))
        }
        let polygon = TrackingMask(name: "Foreground", reference: shapes[0].frame, markerIDs: [], shapes: shapes)
        project.masks = [polygon]
        project.markers = []
        do { try project.validate() } catch { throw invalid(error.localizedDescription) }
        mask = polygon
    }

    /// Plate → ground shadow → rendered object → the original pixels in front.
    func composite(background: CIImage, subject: CIImage, frame: Int, packet: RenderPacket?) throws -> CIImage {
        let extent = subject.extent
        var floor = background
        if catchesShadows, strength > 0 {
            guard let packet else { throw MCPToolError(code: "VIDEO_LAYER", message: "No evaluated camera for the shadow catcher.") }
            let sun = packet.lights.filter { $0.kind == .directional && $0.castsShadows && $0.renderVisible && $0.worldDirection.y < -0.01 && $0.intensity > 0 }
                .max(by: { $0.intensity < $1.intensity })
            let ray = direction ?? sun?.worldDirection ?? [0.75, -1, -0.45]
            let shadows = try FloorShadows(extent: extent)
            try shadows.draw(packet, ray: ray)
            floor = try shadows.shade(background, strength: strength)
        }
        let merged = subject.composited(over: floor).cropped(to: extent)
        guard let mask, let tracking else { return merged }
        let shape = try mask.evaluated(in: tracking, frame: frame)
        guard shape.opacity > 0 else { return merged }
        let sx = extent.width / Double(tracking.camera.width), sy = extent.height / Double(tracking.camera.height)
        let matte = try Matte(width: Int(extent.width), height: Int(extent.height))
        matte.context.addLines(between: shape.vertices.map { CGPoint(x: $0.x * sx, y: $0.y * sy) })
        matte.context.closePath()
        matte.context.fillPath(using: .evenOdd)
        let image = try matte.image(blur: min(256, shape.feather * sx))
        let restored = background.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: shape.opacity)])
            .composited(over: merged)
        return restored.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: merged, kCIInputMaskImageKey: image]).cropped(to: extent)
    }
}

private func finiteUnit(_ direction: SIMD3<Double>) -> SIMD3<Double>? {
    let length = simd_length(direction)
    return length.isFinite && length > 0 ? direction / length : nil
}

/// The transform changes the Quartz origin. Both tracking pixels and projected vertices count down from the top.
private struct Matte {
    let context: CGContext
    init(width: Int, height: Int) throws {
        guard let image = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            throw MCPToolError(code: "VIDEO_LAYER", message: "Unable to allocate the video mask.")
        }
        image.setFillColor(gray: 0, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: width, height: height))
        image.setFillColor(gray: 1, alpha: 1)
        image.translateBy(x: 0, y: CGFloat(height))
        image.scaleBy(x: 1, y: -1)
        context = image
    }
    func image(blur: Double) throws -> CIImage {
        guard let cg = context.makeImage() else { throw MCPToolError(code: "VIDEO_LAYER", message: "Unable to read the video mask.") }
        let matte = CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
        guard blur > 0 else { return matte }
        return matte.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: matte.extent)
    }
}

/// Project triangles down the light ray onto the solved Y=0 plane. A separate mask for
/// the lowest 10 cm keeps the attached edge sharp as the cast shadow softens.
private struct FloorShadows {
    private let extent: CGRect
    private let cast: Matte
    private let contact: Matte
    private let width: Double
    private let height: Double

    init(extent: CGRect) throws {
        self.extent = extent
        let scale = min(1, 1536 / max(extent.width, extent.height))
        width = max(1, (extent.width * scale).rounded())
        height = max(1, (extent.height * scale).rounded())
        cast = try Matte(width: Int(width), height: Int(height))
        contact = try Matte(width: Int(width), height: Int(height))
        cast.context.setShouldAntialias(false)
        contact.context.setShouldAntialias(false)
    }

    func draw(_ packet: RenderPacket, ray: SIMD3<Double>) throws {
        let projection = packet.activeCamera.viewProjMatrix
        let shift = ray / -ray.y
        func projected(_ p: SIMD3<Double>) -> SIMD4<Double> { projection * SIMD4(p + shift * p.y, 1) }
        func drawMesh(_ mesh: DisplayMeshHandle, world: simd_double4x4) throws {
            defer { withExtendedLifetime(mesh) {} }
            let vertices = mesh.vertices, indices = mesh.indices
            func point(_ index: Int) -> SIMD3<Double> {
                let p = vertices[Int(indices[index])].position
                return world.transformPoint([Double(p.x), Double(p.y), Double(p.z)])
            }
            for index in stride(from: 0, to: indices.count, by: 3) {
                if index.isMultiple(of: 3072) { try Task.checkCancellation() }
                let a = point(index), b = point(index+1), c = point(index+2)
                let high = max(a.y, b.y, c.y), low = min(a.y, b.y, c.y)
                guard high > 1e-7 else { continue }
                // Almost all triangles are above the receiver. Avoid allocating
                // polygons unless a triangle actually crosses a clipping plane.
                if low >= 0 {
                    let u = projected(a), v = projected(b), w = projected(c)
                    if min(u.w, v.w, w.w) > 1e-6 {
                        triangle(u, v, w, on: cast.context)
                        if high <= 0.1 { triangle(u, v, w, on: contact.context) }
                        if low >= 0.1 || high <= 0.1 { continue }
                        fill(clipped([a,b,c]) { 0.1 - $0.y }.map(projected), on: contact.context)
                        continue
                    }
                }
                let polygon = clipped([a,b,c]) { $0.y }
                fill(polygon.map(projected), on: cast.context)
                if low <= 0.1 { fill(clipped(polygon) { 0.1 - $0.y }.map(projected), on: contact.context) }
            }
        }
        for instance in packet.instances where instance.renderVisible {
            guard let mesh = packet.meshes[instance.contentKey]?.displayMesh else { continue }
            try drawMesh(mesh, world: instance.worldMatrix)
        }
        for batch in packet.instanceBatches where batch.prototype.renderVisible {
            guard let mesh = packet.meshes[batch.prototype.contentKey]?.displayMesh else { continue }
            for placement in batch.placements {
                try drawMesh(mesh, world: batch.prototype.worldMatrix * placement.localMatrix.placementMatrix)
            }
        }
    }

    private func clipped<V: SIMD>(_ polygon: [V], distance: (V) -> Double) -> [V] where V.Scalar == Double {
        guard var start = polygon.last else { return [] }
        var result: [V] = []
        var a = distance(start)
        for end in polygon {
            let b = distance(end)
            if (a >= 0) != (b >= 0) { result.append(start + (end - start) * (a / (a - b))) }
            if b >= 0 { result.append(end) }
            start = end
            a = b
        }
        return result
    }

    private func pixel(_ v: SIMD4<Double>) -> CGPoint {
        CGPoint(x: (1 + v.x / v.w) * width * 0.5, y: (1 - v.y / v.w) * height * 0.5)
    }

    private func triangle(_ u: SIMD4<Double>, _ v: SIMD4<Double>, _ w: SIMD4<Double>, on image: CGContext) {
        let a = pixel(u), b = pixel(v), c = pixel(w)
        guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite, c.x.isFinite, c.y.isFinite,
              max(a.x,b.x,c.x) >= 0, min(a.x,b.x,c.x) <= width,
              max(a.y,b.y,c.y) >= 0, min(a.y,b.y,c.y) <= height else { return }
        image.move(to: a)
        image.addLine(to: b)
        image.addLine(to: c)
        image.fillPath()
    }

    private func fill(_ points: [SIMD4<Double>], on image: CGContext) {
        let visible = points.contains { $0.w <= 1e-6 } ? clipped(points) { $0.w - 1e-6 } : points
        guard visible.count >= 3 else { return }
        var pixels: [CGPoint] = []
        for v in visible {
            let p = pixel(v)
            guard p.x.isFinite, p.y.isFinite else { return }
            pixels.append(p)
        }
        image.addLines(between: pixels)
        image.closePath()
        image.fillPath()
    }

    func shade(_ plate: CIImage, strength: Double) throws -> CIImage {
        let radius = max(width, height)
        let soft = try cast.image(blur: max(1, radius * 0.008))
        let sharp = try contact.image(blur: max(0.65, radius * 0.0018))
        let coverage = soft.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: sharp])
            .transformed(by: CGAffineTransform(scaleX: extent.width / width, y: extent.height / height))
        let dark = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: strength)).cropped(to: extent).composited(over: plate)
        return dark.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: plate, kCIInputMaskImageKey: coverage]).cropped(to: extent)
    }
}
