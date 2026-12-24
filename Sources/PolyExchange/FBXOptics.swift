import Foundation
import PolyCore
import simd

/// Cameras and lights. FBX cameras look along +X and FBX lights shine along -Y, while both
/// use -Z here, so their objects need an extra turn that a node's children must not get.
extension FBXImporter {
    /// What a camera or light sits on, and the turn that points it the right way.
    struct Aim {
        /// The animated object itself, or a child of it that never moves on its own.
        var object: ObjectID
        var turn: Quatd
        var direct: Bool
        var attribute: Int64
    }

    static let animatedSettings: Set = ["FocalLength", "FieldOfView", "FieldOfViewX", "FieldOfViewY", "FilmOffsetX", "FilmOffsetY", "FocusDistance", fStop, "Intensity"]
    /// FBX has no place for an f-stop, so MacPoly adds a property of its own.
    static let fStop = "MacPolyFStop"

    /// The camera or light of a node, if it has one.
    func optics(_ node: Node) -> FBXDocument.Object? {
        guard node.geometry == nil else { return nil }
        return file.linked(to: node.model.id, kind: "NodeAttribute").first { $0.type == "Camera" || $0.type == "Light" }
    }

    func turn(for attribute: FBXDocument.Object) -> Quatd {
        let toDocument = simd_double3x3(columns: (simd_normalize(toLocal.upperLeft3x3.columns.0), simd_normalize(toLocal.upperLeft3x3.columns.1), simd_normalize(toLocal.upperLeft3x3.columns.2)))
        let camera = attribute.type == "Camera"
        let forward = toDocument * (camera ? SIMD3(1, 0, 0) : [0, -1, 0]), up = toDocument * (camera ? SIMD3(0, 1, 0) : [0, 0, -1])
        return Quatd.fromRotationMatrix(simd_double3x3(columns: (simd_cross(forward, up), up, -forward)))
    }

    /// Lens and lamp sizes do not scale, so only a turn is left on the object.
    static func aimed(_ transform: Transform, _ turn: Quatd) -> Transform {
        Transform(translation: transform.translation, rotation: transform.rotation * turn, scale: .one)
    }

    func aimed(_ index: Int, _ transform: Transform) -> Transform {
        guard let aim = aims[index], aim.direct else { return transform }
        return Self.aimed(transform, aim.turn)
    }

    private var unit: Double { simd_length(toWorld.columns.0) }
    private var isBlender: Bool { file.creator.contains("Blender") }

    mutating func camera(_ data: FBXDocument.Object, name: String) -> CameraData {
        var result = CameraData(optics: film(data))
        if data.number("CameraProjectionType") == 1 {
            // Blender writes the width in metres. Autodesk's programs count in steps of thirty units.
            let zoom = data.number("OrthoZoom") ?? 1
            result.projection = .orthographic(width: min(1e6, max(1e-3, zoom * (isBlender ? 1 : 30 * unit))))
        } else {
            result.projection = .perspective(focalLengthMM: focalLength(data, on: result.optics) { data.number($0) })
        }
        let near = (data.number("NearPlane") ?? 10) * unit, far = (data.number("FarPlane") ?? 4000) * unit
        result.nearClip = min(1e6, max(1e-4, near))
        result.farClip = min(1e9, max(result.nearClip * 2, far))
        var optics = result.optics
        (optics.shiftX, optics.shiftY) = (shift(data, optics, data.number("FilmOffsetX")), shift(data, optics, data.number("FilmOffsetY")))
        if (try? optics.validate()) != nil { result.optics = optics } else { lost("Lens shift", name) }
        let own = data.number(Self.fStop)
        if data.number("UseDepthOfField") == 1 || own != nil {
            optics = result.optics
            optics.focus = CameraFocus(isEnabled: data.number("UseDepthOfField") == 1, distance: focusDistance(data, nil), fStop: own ?? 2.8)
            if (try? optics.validate()) != nil {
                result.optics = optics
                if own == nil { unmeasured.append(name) }
            } else { lost("Depth of field", name) }
        }
        return result
    }

    private static let inch = 25.4

    /// Millimetres of film, with the squeeze of the lens in the width. FBX measures film in inches.
    private func gate(_ data: FBXDocument.Object) -> (width: Double, height: Double, squeeze: Double) {
        func size(_ key: String, _ usual: Double) -> Double {
            // Inches are often rounded, so 36 mm would come back as 35.9999999.
            let value = ((data.number(key) ?? usual) * Self.inch * 1e4).rounded() / 1e4
            return value.isFinite && value > 0 ? value : usual * Self.inch
        }
        let squeeze = data.number("FilmSqueezeRatio").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
        return (size("FilmWidth", 0.816) * squeeze, size("FilmHeight", 0.612), squeeze)
    }

    /// The camera's own sensor. An unusual size keeps its field of view on a 36 mm wide frame.
    private func film(_ data: FBXDocument.Object) -> CameraOptics {
        let gate = gate(data), mode = data.number("GateFit") ?? 0
        // Without a rule for the picture, a lens that is measured by its height keeps that height.
        let upright = mode == 1 || mode == 0 && (data.number("ApertureMode") ?? 2) == 2
        let result = CameraOptics(sensorWidthMM: gate.width / gate.squeeze, sensorHeightMM: gate.height, fit: upright ? .vertical : .horizontal, squeeze: gate.squeeze)
        return (try? result.validate()) == nil ? .standard : result
    }

    /// Lens shift as a part of the side that the sensor fits.
    private func shift(_ data: FBXDocument.Object, _ optics: CameraOptics, _ inches: Double?) -> Double {
        let gate = gate(data)
        return (inches ?? 0) * Self.inch / (optics.fit == .vertical ? gate.height : gate.width)
    }

    /// Metres to the plane in focus.
    private func focusDistance(_ data: FBXDocument.Object, _ animated: Double?) -> Double {
        // Blender writes animated distances a thousand times larger than still ones.
        let value = animated.map { isBlender ? $0 / 1000 : $0 } ?? data.number("FocusDistance") ?? 200
        return min(CameraFocus.distanceRange.upperBound, max(CameraFocus.distanceRange.lowerBound, value * unit))
    }

    /// Focal length on the sensor used here.
    func focalLength(_ data: FBXDocument.Object, on optics: CameraOptics, _ value: (String) -> Double?) -> Double {
        let gate = gate(data), width = gate.width, height = gate.height
        func from(_ degrees: Double, size: Double) -> Double { size / 2 / tan(min(179, max(0.01, degrees)) * .pi / 360) }
        let result: Double
        // The mode says which of the settings the others follow from.
        switch Int(data.number("ApertureMode") ?? 2) {
        case 0: result = from(value("FieldOfViewX") ?? value("FieldOfView") ?? 40, size: width)
        case 1: result = from(value("FieldOfView") ?? 40, size: width)
        case 2: result = from(value("FieldOfView") ?? 25.115, size: height)
        default: result = value("FocalLength") ?? 34.89
        }
        let fitted = result * optics.fittedSideMM / (optics.fit == .vertical ? height : width)
        return fitted.isFinite ? min(10_000, max(1, fitted)) : 50
    }

    mutating func light(_ data: FBXDocument.Object, scale: SIMD3<Double>, name: String) -> LightData {
        let kind: LightKind
        switch Int(data.number("LightType") ?? 0) {
        case 1: kind = .directional
        case 2:
            let outer = min(90, max(0.5, (data.number("OuterAngle") ?? data.number("Cone angle") ?? 45) / 2))
            kind = .spot(innerConeDegrees: min(outer, max(0, (data.number("InnerAngle") ?? data.number("HotSpot") ?? 0) / 2)), outerConeDegrees: outer)
        case 3:
            // The file has no size. Its lamps are one metre here, or as large as their object's scale says.
            let size = simd_clamp(abs(scale), .init(repeating: 0.05), .init(repeating: 1e4))
            kind = .area(width: size.x, height: size.z)
            lost("The size of an area light", name)
        case 0: kind = .point
        default:
            kind = .point
            lost("The shape of a volume light", name)
        }
        let color = data.vector("Color") ?? .one
        if !isBlender && !isOwnFile { note("Lights in FBX have no fixed unit. Check how bright they are after import.") }
        return LightData(kind: kind, color: simd_clamp(color, .zero, .one), intensity: data.number("CastLight") == 0 ? 0 : Self.brightness(data.number("Intensity")),
                         castsShadows: data.number("CastShadows") != 0)
    }

    /// A hundred percent is one unit of light, the way Blender reads and writes it.
    static func brightness(_ percent: Double?) -> Double { min(1e12, max(0, (percent ?? 100) / 100)) }

    private var isOwnFile: Bool { file.creator == "MacPoly" }

    /// Remembers a setting that has no place in the document.
    private mutating func lost(_ what: String, _ name: String) { opticsLosses[what, default: []].append(name) }

    mutating func reportOptics() {
        for (what, names) in opticsLosses.sorted(by: { $0.key < $1.key }) { note("\(what) was left out: \(Self.list(names)).") }
        opticsLosses = [:]
        if !unmeasured.isEmpty { note("FBX has no f-stop. Depth of field starts at f/2.8: \(Self.list(unmeasured)).") }
        unmeasured = []
    }

    /// Animated focal lengths and brightness.
    func addSettings(_ motion: Motion, at samples: [Int64], to made: inout MotionClip) {
        for (_, aim) in aims.sorted(by: { $0.key < $1.key }) {
            guard let channels = motion.settings[aim.attribute], let data = file.objects[aim.attribute], let object = snapshot.objects[aim.object] else { continue }
            let holds = samples.map { time in channels.values.allSatisfy { $0.holds(at: time) } }
            switch object.kind {
            case .camera(let camera):
                func values(_ key: String, _ read: (Double) -> Double) -> [Double]? { channels[key].map { curve in samples.map { read(curve.value(at: $0).x) } } }
                for (channel, values) in [(AnimatedChannel.cameraShiftX, values("FilmOffsetX") { shift(data, camera.optics, $0) }),
                                          (.cameraShiftY, values("FilmOffsetY") { shift(data, camera.optics, $0) }),
                                          (.cameraFocusDistance, values("FocusDistance") { focusDistance(data, $0) }), (.cameraFStop, values(Self.fStop) { $0 })] {
                    if let values { made.lens(aim.object, channel, values, holds, of: camera.optics) }
                }
                guard case .perspective(let rest) = camera.projection else { continue }
                let values = samples.map { time in focalLength(data, on: camera.optics) { channels[$0]?.value(at: time).x ?? data.number($0) } }
                made.numbers(.cameraFocalLength(aim.object), values, holds, rest: rest, scale: rest)
            case .light(let light):
                guard let channel = channels["Intensity"], data.number("CastLight") != 0 else { continue }
                made.numbers(.lightIntensity(aim.object), samples.map { Self.brightness(channel.value(at: $0).x) }, holds, rest: light.intensity, scale: light.intensity)
            default: continue
            }
        }
    }
}
