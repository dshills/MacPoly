import CoreGraphics
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import UniformTypeIdentifiers
import XCTest

/// Compare the same scene with each of twelve effects disabled in turn, always at fixed exposure.
/// Set MACPOLY_TWELVE_PICTURES to a folder to keep pictures: off on the left, on on the right.
/// MACPOLY_TWELVE_SIZE sets the width of one half, 640 if left out. MACPOLY_TWELVE_TRACE=1 also draws them in Realistic.
/// MACPOLY_TWELVE_NAMES selects comma-separated pairs. "all" is the combined off/on pair. Omit for all 13 pairs.
final class TwelvePointsTests: XCTestCase {
    enum Point: String, CaseIterable {
        case noise, bumps, roughness, corners, softShadows, lightInside, reflection, waterLight, edges, fog, glow, film

        /// Ambient occlusion is raster-specific. Skip the post-process comparisons in the optional trace set.
        var isLiveOnly: Bool { self == .corners || self == .glow }
    }

    private var plainColors: [MaterialID: SIMD4<Double>] = [:]

    private func made(_ id: String) throws -> (material: MaterialResource, images: [PolyCore.ImageResource]) {
        try XCTUnwrap(RealMaterial.all.first { $0.id == id }, id).make(pixels: 512)
    }

    private func diorama() throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Twelve points")
        scene.realisticSurfaces = true
        func add(_ object: SceneObject) {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        func put(_ name: String, _ mesh: MeshHandle, _ material: MaterialResource, _ place: SIMD3<Double>, turn: SIMD3<Double> = .zero, scale: SIMD3<Double> = .one) {
            scene.meshes[mesh.meshID] = mesh
            scene.materials[material.id] = material
            add(SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place, rotation: .fromEulerXYZDegrees(turn), scale: scale),
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        func paint(_ name: String, _ color: SIMD3<Double>, rough: Double = 0.6, metal: Double = 0, pattern: ProceduralSurfacePattern = .none, size: Double = 2,
                   _ change: (inout MaterialResource) -> Void = { _ in }) -> MaterialResource {
            var material = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1), metallicFactor: metal, roughnessFactor: rough,
                                            surfacePattern: pattern, patternScale: size)
            change(&material)
            return material
        }
        /// The bumps and the uneven shine of a ready-made material under one plain color. `tint` also takes its picture, as the natural
        /// texture of the color. `row` is how high one row of bricks or one board is, in meters.
        func relief(_ id: String, _ material: MaterialResource, tint: SIMD3<Double>? = nil, row: Double? = nil, depth: Double = 1) throws -> MaterialResource {
            let made = try made(id)
            var material = material
            material.realSize = made.material.realSize
            if let row, let size = material.realSize { material.realSize?.meters = row * Double(size.count) }
            var used = Set<ImageID>()
            if let normal = made.material.normalTexture {
                material.normalTexture = normal
                material.normalScale = made.material.normalScale * depth
                used.insert(normal.imageID)
            }
            if let packed = made.material.metallicRoughnessTexture {
                material.metallicRoughnessTexture = packed
                material.roughnessFactor = made.material.roughnessFactor
                used.insert(packed.imageID)
            }
            if let tint, let color = made.material.baseColorTexture {
                plainColors[material.id] = material.baseColorFactor
                material.baseColorTexture = color
                material.baseColorFactor = SIMD4(tint, 1)
                used.insert(color.imageID)
            }
            if used.isEmpty { material.realSize = nil }
            for image in made.images where used.contains(image.id) { scene.images[image.id] = image }
            return material
        }

        // A meadow with hills and pines far behind, so that the haze has a distance to lie in.
        let meadow = paint("Meadow", [0.13, 0.20, 0.07], rough: 0.95, pattern: .emeraldMoss, size: 0.6)
        put("Meadow", .cylinder(radius: 90, height: 0.2, segments: 48), meadow, [0, -0.95, -30])
        let hill = MeshHandle.uvSphere(radius: 1, segments: 11, rings: 7)
        let hills: [SIMD4<Double>] = [[-34, -52, 24, 8], [-6, -66, 30, 12], [28, -58, 26, 9], [52, -44, 22, 7]]
        for (n, h) in hills.enumerated() {
            put("Hill \(n)", hill, meadow, [h.x, -1.5, h.y], turn: [0, Double(n * 40), 0], scale: [h.z, h.w, h.z * 0.7])
        }
        let bark = paint("Bark", [0.16, 0.09, 0.05], rough: 0.9, pattern: .woodGrain, size: 5)
        let needles = paint("Needles", [0.06, 0.15, 0.07], rough: 0.8, pattern: .emeraldMoss, size: 3)
        let trunk = MeshHandle.cylinder(radius: 0.14, height: 1, segments: 7), crown = MeshHandle.cone(radiusBottom: 1, radiusTop: 0, height: 1.7, segments: 7)
        for (n, spot) in ([[-5.4, -4.6], [-7.6, -7.5], [-3.6, -8.2], [-0.8, -10.5], [2.4, -8.8], [5.2, -6.2], [7.4, -9.4], [4.4, -13], [-10.5, -12], [-4.8, -15], [10.5, -14], [0.8, -18]] as [SIMD2<Double>]).enumerated() {
            let size = 1 + Double((n * 5) % 4) * 0.22, place = SIMD3(spot.x, -0.85, spot.y)
            put("Pine Trunk \(n)", trunk, bark, place + SIMD3(0, 0.5 * size, 0), scale: SIMD3(repeating: size))
            for ring in 0..<3 {
                put("Pine \(n) \(ring)", crown, needles, place + SIMD3(0, (1.35 + Double(ring) * 0.85) * size, 0), turn: [0, Double(n * 37 + ring * 25), 0],
                    scale: SIMD3(repeating: size * (1 - Double(ring) * 0.24)))
            }
        }

        // Ground around a pond.
        let moss = try relief("moss", paint("Moss", [0.16, 0.26, 0.08], rough: 0.9), tint: [0.85, 1, 0.6], depth: 1.5), earth = try relief("soil", paint("Earth", [0.20, 0.12, 0.07], rough: 0.95), tint: [1, 0.85, 0.7], depth: 1.5)
        put("Left Bank", .cube(size: [2.3, 0.5, 4.4]), moss, [-1.75, -0.25, 0])
        put("Right Bank", .cube(size: [0.6, 0.5, 4.4]), moss, [2.6, -0.25, 0])
        put("Far Bank", .cube(size: [2.9, 0.5, 2.0]), moss, [0.85, -0.25, -1.2])
        put("Near Bank", .cube(size: [2.9, 0.5, 0.4]), moss, [0.85, -0.25, 2.0])
        put("Pond Floor", .cube(size: [5.8, 0.35, 4.4]), earth, [0, -0.67, 0])
        // Rocks and lumps of earth break up the straight edge.
        let boulder = MeshHandle.uvSphere(radius: 0.5, segments: 7, rings: 5)
        let rock = try relief("granite-rough", paint("Rock", [0.30, 0.28, 0.25], rough: 0.85), tint: [0.62, 0.58, 0.52], depth: 1.4)
        var edge = [SIMD2<Double>]()
        for n in 0..<12 { edge.append([-2.8 + Double(n) * 0.51, 2.22]) }
        for n in 0..<8 { edge.append([-2.92, 1.7 - Double(n) * 0.55]); edge.append([2.92, 1.7 - Double(n) * 0.55]) }
        for (n, at) in edge.enumerated() {
            let wide = 0.62 + Double((n * 7) % 5) * 0.11, high = 0.55 + Double((n * 3) % 4) * 0.13
            put("Edge \(n)", boulder, n % 3 == 1 ? earth : rock, [at.x, -0.52 + Double((n * 5) % 3) * 0.06, at.y], turn: [Double(n * 13), Double(n * 61), Double(n * 29)], scale: [wide, high, wide * 0.85])
        }
        // Stones to walk on from the door to the water.
        let step = MeshHandle.cylinder(radius: 0.17, height: 0.06, segments: 7)
        for (n, at) in ([[-1.72, -0.08], [-1.55, 0.3], [-1.28, 0.66], [-1.1, 1.06], [-0.86, 1.42]] as [SIMD2<Double>]).enumerated() {
            put("Step \(n)", step, rock, [at.x, 0.02, at.y], turn: [0, Double(n * 50), 0], scale: [1 + Double(n % 2) * 0.2, 1, 0.9])
        }
        // Grass and two bushes, thin enough for the sun to shine through.
        let blade = MeshHandle.cone(radiusBottom: 0.022, radiusTop: 0.002, height: 0.3, segments: 4)
        let leaf = paint("Leaf", [0.17, 0.34, 0.08], rough: 0.6) {
            ($0.subsurfaceFactor, $0.subsurfaceColor) = (0.7, SIMD3(0.55, 0.85, 0.2))
        }
        for (n, at) in ([[-0.5, 2.0], [0.45, 2.05], [1.75, 2.0], [2.5, 1.35], [2.62, -0.5], [-2.65, 0.35], [-0.55, -0.6], [0.1, -1.0], [2.2, -1.0], [-2.7, 2.0]] as [SIMD2<Double>]).enumerated() {
            for b in 0..<7 {
                let a = Double(b) * 0.9 + Double(n), lean = 10 + Double((b * 7) % 5) * 5
                put("Grass \(n) \(b)", blade, leaf, [at.x + cos(a) * 0.05, 0.12, at.y + sin(a) * 0.05], turn: [sin(a) * lean, 0, -cos(a) * lean], scale: [1, 0.7 + Double((n + b) % 4) * 0.16, 1])
            }
        }
        for (n, at) in ([[-2.65, -0.55, 0.34], [-0.72, -1.55, 0.4], [-0.4, -1.75, 0.3]] as [SIMD3<Double>]).enumerated() {
            put("Bush \(n)", .uvSphere(radius: 1, segments: 9, rings: 6), leaf, [at.x, at.z * 0.7, at.y], turn: [0, Double(n * 33), 0], scale: SIMD3(1, 0.85, 1) * at.z)
        }
        let pebble = MeshHandle.uvSphere(radius: 0.1, segments: 7, rings: 5), pebbles = paint("Pebbles", [0.50, 0.46, 0.40], rough: 0.7, pattern: .terrazzo, size: 6)
        for n in 0..<26 {
            let a = Double(n) * 2.399963, r = 0.22 * Double(n).squareRoot()
            put("Pebble \(n)", pebble, pebbles, [0.85 + cos(a) * r * 1.12, -0.46, 0.8 + sin(a) * r * 0.72], turn: [0, Double(n * 47), 0], scale: [1 + Double(n % 3) * 0.3, 0.55, 1])
        }
        var water = paint("Water", [0.72, 0.90, 0.90], rough: 0.01) {
            $0.transmissionFactor = 0.95
            $0.ior = 1.33
        }
        let ripples = try made("water-calm")
        (water.normalTexture, water.normalScale, water.realSize) = (ripples.material.normalTexture, 0.35, ripples.material.realSize)
        for image in ripples.images where image.id == water.normalTexture?.imageID { scene.images[image.id] = image }
        // A little larger than its hole. Sides in the same place as the banks would flicker with them.
        put("Water", .cube(size: [2.94, 0.34, 2.04]), water, [0.85, -0.26, 0.8])

        // A brick wall and a hut.
        let brick = try relief("brick-old", paint("Brick", [0.42, 0.17, 0.10], rough: 0.75), tint: [1, 0.86, 0.80], row: 0.115, depth: 1.6)
        put("Wall", .cube(size: [2.7, 1.15, 0.22]), brick, [0.95, 0.575, -1.35])
        put("Wall Cap", .cube(size: [2.8, 0.1, 0.34]), paint("Stone", [0.45, 0.43, 0.39], rough: 0.85, pattern: .sandstoneCarving, size: 2), [0.95, 1.2, -1.35])
        let wood = try relief("oak-planks-worn", paint("Wood", [0.34, 0.19, 0.09], rough: 0.7), tint: [0.85, 0.66, 0.48], row: 0.15, depth: 1.3)
        put("Hut", .cube(size: [1.35, 1.2, 1.2]), wood, [-1.75, 0.6, -0.95])
        try put("Door", .cube(size: [0.42, 0.75, 0.05]), relief("paint-peeling", paint("Door", [0.10, 0.22, 0.24], rough: 0.5), tint: [0.45, 0.85, 0.9], depth: 1.4), [-1.75, 0.375, -0.33])
        put("Roof", .cone(radiusBottom: 1.25, radiusTop: 0, height: 1.0, segments: 4), paint("Roof", [0.38, 0.12, 0.07], rough: 0.65, pattern: .terracottaRoofTile, size: 3),
            [-1.75, 1.7, -0.95], turn: [0, 45, 0])

        // A copper pot, mushrooms that let light through, and a lantern.
        put("Pot", .uvSphere(radius: 0.36, segments: 28, rings: 14), try relief("copper-verdigris", paint("Copper", [0.78, 0.36, 0.20], rough: 0.32, metal: 1), tint: [1, 1, 1], depth: 1.4), [-0.75, 0.31, 0.35])
        put("Rim", .torus(majorRadius: 0.2, minorRadius: 0.04, majorSegments: 28, minorSegments: 8), paint("Copper Rim", [0.78, 0.36, 0.20], rough: 0.3, metal: 1), [-0.75, 0.63, 0.35])
        // Fine fibers, and caps that glow where the sun stands behind their rim.
        let cap = try relief("suede", paint("Mushroom Cap", [0.75, 0.20, 0.14], rough: 0.45) {
            ($0.subsurfaceFactor, $0.subsurfaceColor) = (1, SIMD3(1, 0.30, 0.10))
        }, depth: 0.8)
        let spot = paint("Mushroom Spot", [0.82, 0.76, 0.66], rough: 0.8, pattern: .venetianPlaster, size: 12)
        let stem = paint("Mushroom Stem", [0.80, 0.70, 0.56], rough: 0.6) {
            ($0.subsurfaceFactor, $0.subsurfaceColor) = (0.8, SIMD3(1, 0.62, 0.36))
        }
        let dot = MeshHandle.uvSphere(radius: 0.04, segments: 8, rings: 5)
        for (n, foot) in [SIMD3(-1.95, 0.0, 1.15), SIMD3(-1.45, 0.0, 1.5), SIMD3(-2.35, 0.0, 1.65)].enumerated() {
            let size = [1.0, 0.62, 0.72][n]
            put("Stem \(n)", .cylinder(radius: 0.1, height: 0.6, segments: 10), stem, foot + SIMD3(0, 0.3 * size, 0), scale: SIMD3(repeating: size))
            put("Cap \(n)", .uvSphere(radius: 0.38, segments: 12, rings: 8), cap, foot + SIMD3(0, 0.62 * size, 0), scale: SIMD3(1, 0.55, 1) * size)
            for k in 0..<9 {
                let turn = Double(k) * 2.4 + Double(n), up = 0.95 - Double(k) * 0.085, wide = (1 - up * up).squareRoot(), r = 0.38 * size
                let at = SIMD3(cos(turn) * wide * r, 0.62 * size + up * r * 0.55, sin(turn) * wide * r)
                put("Spot \(n) \(k)", dot, spot, foot + at, scale: SIMD3(1, 0.5, 1) * size * (1 + Double(k % 3) * 0.35))
            }
        }
        let iron = paint("Iron", [0.10, 0.10, 0.11], rough: 0.45, metal: 1, pattern: .hammeredMetal, size: 5)
        put("Post", .cylinder(radius: 0.045, height: 1.5, segments: 8), iron, [2.55, 0.75, 0.35])
        put("Lantern Top", .cone(radiusBottom: 0.2, radiusTop: 0.03, height: 0.16, segments: 6), iron, [2.55, 1.86, 0.35])
        put("Lantern", .cylinder(radius: 0.13, height: 0.28, segments: 6), paint("Lantern Light", [1, 0.75, 0.42]) { $0.emissiveFactor = [7, 3.6, 1.2] }, [2.55, 1.64, 0.35])
        add(SceneObject(name: "Lantern Glow", collectionID: scene.rootCollectionID, transform: Transform(translation: [2.55, 1.64, 0.35]),
                        kind: .light(LightData(kind: .point, color: [1, 0.55, 0.22], intensity: 5, range: 6, castsShadows: false))))

        // Haze only lies behind the pond. Closer, it would take the contrast that all the other points are there for.
        // A low sun from the left and a little from the front. It grazes the wall and the hut, so relief throws small shadows, and lights the
        // mushrooms from the side, where light inside them shows.
        let sun = SceneObject(name: "Sun", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 6, 0]),
                              kind: .light(LightData(kind: .directional, color: [1, 0.80, 0.58], intensity: 6, shaping: .init(sunAngleDegrees: 5))))
        add(sun)
        scene.environment.sunSky = SunSky(placement: .angles(elevation: 35, azimuth: 240), haze: 0.12, sunLightID: sun.id)
        scene.environment.hdriVisibleInBackground = true
        scene.environment.hdriBackgroundBlur = 0
        scene.environment.ambientIntensity = 0.35
        scene.environment.exposureStops = -0.5
        scene.environment.waterLight = 1
        scene.environment.postProcess = PostProcessSettings(ssaoEnabled: true, ssaoIntensity: 2, ssaoRadius: 0.7,
            bloomEnabled: true, bloomThreshold: 1.6, bloomIntensity: 0.35, bloomSpread: 0.06, toneMapper: .aces)
        scene.environment.atmosphere = AtmosphereSettings(fogDensity: 0.03, fogColor: [0.50, 0.53, 0.58],
            fogHeightFalloff: 0.12, fogBaseHeight: -0.85, fogStartDistance: 9, fogMaxOpacity: 0.75)
        return scene
    }

    /// Hold the metal and occlusion channels fixed while replacing only the roughness with its mean.
    private func evenShine(_ image: PolyCore.ImageResource) throws -> PolyCore.ImageResource {
        var bytes = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false)).bytes
        let green = stride(from: 1, to: bytes.count, by: 4)
        let average = UInt8(green.reduce(0) { $0 + Int(bytes[$1]) } / (bytes.count / 4))
        for i in green { bytes[i] = average }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: image.width, height: image.height, isSRGB: false).get()
        return PolyCore.ImageResource(id: image.id, name: image.name, format: .png, width: image.width, height: image.height, encodedBytes: png)
    }

    /// Copy the original scene, preserving every object, placement, image binding and light identity.
    private func removing(_ effects: Set<Point>, from original: DocumentSnapshot) throws -> DocumentSnapshot {
        var scene = original
        for (id, source) in original.materials {
            var m = source
            if effects.contains(.noise) {
                m.surfacePattern = .none
                if m.baseColorTexture != nil {
                    m.baseColorTexture = nil
                    m.baseColorFactor = try XCTUnwrap(plainColors[id])
                }
            }
            if effects.contains(.bumps) { m.normalTexture = nil }
            if effects.contains(.roughness), let id = m.metallicRoughnessTexture?.imageID {
                scene.images[id] = try evenShine(XCTUnwrap(original.images[id]))
            }
            if m.normalTexture == nil && m.baseColorTexture == nil && m.metallicRoughnessTexture == nil { m.realSize = nil }
            if effects.contains(.lightInside) { m.subsurfaceFactor = 0 }
            if effects.contains(.reflection) && m.isWater { m.roughnessFactor = 0.65 }
            if effects.contains(.edges) && !m.isWater { m.ior = 1 }
            scene.materials[id] = m
        }
        if effects.contains(.softShadows) {
            let id = try XCTUnwrap(original.objectOrder.first { original.objects[$0]?.name == "Sun" })
            var sun = try XCTUnwrap(original.objects[id]?.kind.lightData)
            sun.shaping.sunAngleDegrees = 0
            scene.objects[id]?.kind = .light(sun)
        }
        if effects.contains(.waterLight) { scene.environment.waterLight = 0 }
        if effects.contains(.corners) { scene.environment.postProcess.ssaoEnabled = false }
        if effects.contains(.glow) { scene.environment.postProcess.bloomEnabled = false }
        if effects.contains(.film) { scene.environment.postProcess.toneMapper = .neutral }
        if effects.contains(.fog) { scene.environment.atmosphere = .clear }
        return scene
    }

    private func packet(_ scene: DocumentSnapshot, aspect: Double) -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, cameraOverride: .lookAt(eye: [2.7, 2.4, 6.1], target: [0, 0.6, -0.3], aspectRatio: aspect), aspectRatio: aspect)
    }

    private func image(_ rgba: [UInt8], _ width: Int, _ height: Int) throws -> CGImage {
        try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData)),
                              decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// Both halves next to each other, with a thin light line between them.
    private func pair(_ left: [UInt8], _ right: [UInt8], _ width: Int, _ height: Int, to url: URL) throws {
        let gap = max(2, width / 160), context = try XCTUnwrap(CGContext(data: nil, width: width * 2 + gap, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.96, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width * 2 + gap, height: height))
        context.draw(try image(left, width, height), in: CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(try image(right, width, height), in: CGRect(x: width + gap, y: 0, width: width, height: height))
        let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
    }

    /// A global exposure change maps each input level to essentially one output level. Compare against
    /// that median response, counting RGB pixels with a visible local change beyond rounding and dither.
    /// Read from the full ACES picture and omit its clipped extremes, which can hide different inputs.
    private func visiblePixels(full: [UInt8], off: [UInt8]) -> Int {
        var histogram = [Int](repeating: 0, count: 256 * 256)
        for i in full.indices where i % 4 != 3 { histogram[Int(full[i]) * 256 + Int(off[i])] += 1 }
        var response = [Int](repeating: 0, count: 256)
        for level in 0..<256 {
            let row = level * 256
            var half = histogram[row..<(row + 256)].reduce(0, +) / 2
            for value in 0..<256 {
                half -= histogram[row + value]
                if half < 0 { response[level] = value; break }
            }
        }
        var changed = 0
        for pixel in stride(from: 0, to: full.count, by: 4) {
            for i in pixel..<(pixel + 3) {
                let a = Int(full[i]), b = Int(off[i])
                if (12...243).contains(a), abs(a - b) >= 4, abs(response[a] - b) >= 4 {
                    changed += 1
                    break
                }
            }
        }
        return changed
    }

    func testUniformExposureAndAlphaCannotPass() {
        let ramp = (0..<256).flatMap { [UInt8($0), UInt8($0), UInt8($0), UInt8.max] }
        let exposed = ramp.map { ColorService.linearToSRGB8(2 * ColorService.sRGBToLinear(Float($0) / 255)) }
        var off = exposed + exposed + exposed
        for i in stride(from: 3, to: off.count, by: 4) { off[i] = 0 }
        let full = ramp + ramp + ramp
        XCTAssertEqual(visiblePixels(full: full, off: off), 0)
        for pixel in 32..<96 { off[pixel * 4] = 0 }
        XCTAssertEqual(visiblePixels(full: full, off: off), 64)
    }

    private func selected(_ filter: String?) throws -> [(String, Set<Point>)] {
        let options: [(String, Set<Point>)] = [("all", Set(Point.allCases))] + Point.allCases.map { ($0.rawValue, Set([$0])) }
        guard let filter else { return options }
        let names = Set(filter.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let missing = names.subtracting(options.map { $0.0.lowercased() })
        guard missing.isEmpty else {
            throw PolyCoreError.invalidOperation("Unknown or empty MACPOLY_TWELVE_NAMES entry in ‘\(filter)’. Choose from \(options.map { $0.0 }.joined(separator: ", ")).")
        }
        return options.filter { names.contains($0.0.lowercased()) }
    }

    func testSelectionRejectsEmptyAndUnknownNames() throws {
        XCTAssertEqual(try selected(nil).count, 13)
        XCTAssertEqual(try selected(" waterLight, GLOW, glow ").map { $0.0 }, ["waterLight", "glow"])
        XCTAssertThrowsError(try selected(""))
        XCTAssertThrowsError(try selected("glow,typo"))
    }

    func testEachPointCanBeSeen() throws {
        let environment = ProcessInfo.processInfo.environment
        let cases = try selected(environment["MACPOLY_TWELVE_NAMES"])
        let folder = environment["MACPOLY_TWELVE_PICTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let width = try environment["MACPOLY_TWELVE_SIZE"].map { try XCTUnwrap(Int($0), "Invalid MACPOLY_TWELVE_SIZE") } ?? (folder == nil ? 320 : 640)
        guard (256...RenderSettings.maxDimension).contains(width) else {
            throw PolyCoreError.invalidOperation("Use a width of 256 through \(RenderSettings.maxDimension) pixels.")
        }
        let height = width * 3 / 4, aspect = Double(width) / Double(height)
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let raster = try OffscreenRenderer(device: device)
        let tracer = folder != nil && environment["MACPOLY_TWELVE_TRACE"] == "1" && device.supportsRaytracing ? try MetalPathTracer(device: device) : nil
        func live(_ packet: RenderPacket) throws -> [UInt8] {
            let result = try raster.renderFrame(packet: packet, settings: RenderSettings(width: width, height: height), rejectBlockingErrors: true)
            XCTAssertEqual(raster.cache.surfaceDiagnostics, [])
            return result.rgba8SRGBBytes
        }
        func traced(_ tracer: MetalPathTracer, _ packet: RenderPacket) throws -> [UInt8] {
            try tracer.renderFrame(packet: packet, width: width, height: height,
                                   settings: PathTracerSettings(samplesPerPixel: 128, maxBounces: 6, enableDenoiser: true)).rgba8SRGBBytes
        }
        let scene = try diorama(), reference = packet(scene, aspect: aspect)
        let full = try live(reference)
        var finished: [UInt8]?
        for (name, effects) in cases {
            try autoreleasepool {
                let variant = try packet(removing(effects, from: scene), aspect: aspect)
                XCTAssertEqual(variant.environment.exposureStops, reference.environment.exposureStops, name)
                let off = try live(variant)
                let changed = visiblePixels(full: full, off: off)
                // Local effects such as caustics only occupy a small part of this wide shot.
                let minimum = max(32, width * height / (effects.count == 1 ? 2_000 : 20))
                print("TWELVE \(name) visiblePixels=\(changed) required=\(minimum) total=\(width * height)")
                XCTAssertGreaterThanOrEqual(changed, minimum, "\(name) did not produce a visible change at fixed exposure")
                if let folder { try pair(off, full, width, height, to: folder.appendingPathComponent("\(name)-live.png")) }
                if let tracer, let folder, effects.contains(where: { !$0.isLiveOnly }) {
                    let right = try finished ?? traced(tracer, reference)
                    finished = right
                    try pair(traced(tracer, variant), right, width, height, to: folder.appendingPathComponent("\(name)-realistic.png"))
                }
            }
        }
    }
}
