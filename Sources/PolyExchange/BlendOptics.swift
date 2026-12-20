import Foundation
import PolyCore

/// Blender and MacPoly cameras and lights point along local -Z with +Y up.
/// Their local frame must stay unchanged when rotating the scene axes.
struct BlendOptics {
    let camera: UInt64
    let aspect: Double
    let dimensions: (Int,Int)?

    init(scene: BlendRecord?) throws {
        guard let scene else {
            camera = 0
            aspect = 16.0/9
            dimensions = nil
            return
        }
        camera = try scene.pointer("camera")
        let render = try scene.nested("r")
        let width = try render.int("xsch"), height = try render.int("ysch")
        let x = try render.float("xasp"), y = try render.float("yasp")
        let percent = try render.short("size")
        try BlendLimits.check((1...1_048_576).contains(width) && (1...1_048_576).contains(height) &&
                              x > 0 && y > 0 && (1...32767).contains(percent),"Invalid Blender render dimensions.")
        aspect = Double(width)*x/(Double(height)*y)
        try BlendLimits.check((0.0001...1e4).contains(aspect),"Invalid Blender camera aspect.")
        let h = Double(max(1,height*percent/100))
        let w = x == y ? Double(max(1,width*percent/100)) : h*aspect
        let shrink = min(1,Double(RenderSettings.maxDimension)/max(w,h))
        dimensions = (max(RenderSettings.minDimension,Int((w*shrink).rounded())),
                      max(RenderSettings.minDimension,Int((h*shrink).rounded())))
    }

    func apply(objects: [UInt64:ObjectID], to document: inout DocumentSnapshot) {
        if let (width,height) = dimensions {
            document.renderSettings.width = width
            document.renderSettings.height = height
        }
        if let id = objects[camera], document.objects[id]?.kind.cameraData != nil {
            document.renderSettings.activeCameraID = id
        }
    }

    func kind(object: BlendRecord) throws -> ObjectKind {
        let camera = try object.short("type") == 11
        let archive = object.archive
        let block = try archive.target(object.pointer("data"),scope:-1)
        if block.code == "ID" { return .empty } // direct linked ID remains unresolved
        let data = try archive.record(block)
        try BlendLimits.check(block.count == 1 &&
            (camera ? (block.code == "CA" && data.layout.name == "Camera")
                    : (block.code == "LA" && data.layout.name == "Lamp")),
            "Camera or lamp references the wrong Blender data block.")
        let id = try data.nested("id")
        if try id.pointer("lib") != 0 || id.pointer("override_library") != 0 { return .empty }
        return try camera ? .camera(lens(data)) : .light(lamp(data))
    }

    private func lens(_ data: BlendRecord) throws -> CameraData {
        func byte(_ name:String) throws -> UInt8 {
            try data.archive.value(data.field(name,size:1),UInt8.self)
        }
        let near = try data.float("clipsta"), far = try data.float("clipend")
        try BlendLimits.check(near > 0 && far > near,"Invalid Blender clip planes.")
        // The initial compact schema used Blender's automatic sensor fit.
        let fit = data.layout.fields["sensor_fit"] == nil ? 0 : try byte("sensor_fit")
        try BlendLimits.check(fit <= 2,"Invalid Blender sensor fit.")
        let widthFactor = fit == 2 || (fit == 0 && aspect < 1) ? aspect : 1
        let projection: CameraProjection
        switch try byte("type") {
        case 0:
            let sensor = try data.float(fit == 2 ? "sensor_y" : "sensor_x")
            let focal = try data.float("lens")*36/(sensor*widthFactor)
            try BlendLimits.check(sensor > 0 && focal > 0.1 && focal.isFinite,"Invalid camera focal length or sensor.")
            projection = .perspective(focalLengthMM:focal)
        case 1:
            let width = try data.float("ortho_scale")*widthFactor
            try BlendLimits.check(width > 1e-4,"Invalid orthographic width.")
            projection = .orthographic(width:width)
        default:
            throw ExchangeError.unsupportedFeature("Use perspective or orthographic Blender cameras. Panorama and custom projections require conversion first.")
        }
        return CameraData(projection:projection,nearClip:near,farClip:far)
    }

    static let shadowMask = 1
    static let rangeMask = 1 << 20
    static let normalizeMask = 1 << 21

    private func lamp(_ data: BlendRecord) throws -> LightData {
        let rgb = try SIMD3(data.float("r"),data.float("g"),data.float("b"))
        let exposure = data.layout.fields["exposure"] == nil ? 0 : try data.float("exposure")
        let power = try data.float("energy_new")*exp2(exposure)
        try BlendLimits.check(power.isFinite && power >= 0 && power <= 1e12 && rgb.min() >= 0 && rgb.max() <= 1,
                              "Use nonnegative lamp energy up to 10¹² and linear colors in 0–1.")
        let kind: LightKind
        switch try data.short("type") {
        case 0: kind = .point
        case 1: kind = .directional
        case 2:
            let angle = try data.float("spotsize")*90/Double.pi
            let blend = try data.float("spotblend")
            try BlendLimits.check((0...90.00001).contains(angle) && (0...1).contains(blend),"Invalid spot lamp cone.")
            let outer = min(90,angle)
            kind = .spot(innerConeDegrees:outer*(1-blend),outerConeDegrees:outer)
        case 4:
            let shape = try data.short("area_shape")
            guard shape == 0 || shape == 1 else {
                throw ExchangeError.unsupportedFeature("Convert disk or ellipse lamps to square or rectangular area lights.")
            }
            let width = try data.float("area_size"), height = shape == 0 ? width : try data.float("area_sizey")
            try BlendLimits.check(width > 1e-4 && height > 1e-4,"Invalid Blender area light dimensions.")
            kind = .area(width:width,height:height)
        default: throw ExchangeError.unsupportedFeature("Use point, sun, spot or rectangular area lights.")
        }
        let mode = try data.int("mode")
        var range: Double?
        if mode & Self.rangeMask != 0, data.layout.fields["att_dist"] != nil {
            let distance = try data.float("att_dist")
            try BlendLimits.check(distance > 0,"Invalid Blender light cutoff distance.")
            range = distance
        }
        return LightData(kind:kind,color:rgb,intensity:power,range:range,castsShadows:mode & Self.shadowMask != 0)
    }
}
