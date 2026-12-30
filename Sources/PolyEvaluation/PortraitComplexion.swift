import Foundation
import PolyCore

/// Relative to the fitted portrait. Zero is the artist's original skin.
public struct PortraitComplexion: Equatable, Sendable {
    public var age: Double
    public var skinTone: Double

    private static let prefix = "Studio.Complexion."
    private static let range = -1.0...1.0

    /// The fitted study owns just this corrective. Its sculpt and performance keys stay independent.
    public static func isManaged(_ key: ShapeKeyID, on owner: ObjectID) -> Bool {
        key == StudioPortraitAppearance.reliefID(owner)
    }

    public init?(in scene: DocumentSnapshot, portrait: ObjectID) {
        guard let object = scene.objects[portrait], let head = object.kind.meshData,
              let rig = head.skinBinding?.skeletonID, let body = object.parentID,
              let actor = scene.objects[body], actor.figure != nil,
              actor.kind.meshData?.skinBinding?.skeletonID == rig,
              !StudioPortraitFoundation.studyControls(in: head.shapeKeys).isEmpty,
              !head.shapeKeys.contains(where: { $0.name == "Portrait age" && !Self.isManaged($0.id, on: portrait) }),
              let slot = head.materialSlots.first, let id = slot, let skin = scene.materials[id],
              skin.skinProfile != nil, skin.baseColorTexture != nil, skin.normalTexture != nil else { return nil }
        func read(_ key: String) -> Double {
            let path = AnimatedPath(portrait.rawValue, .custom, key: Self.prefix + key)
            return scene.propertyAnimation?.custom.first { $0.path == path }?.value ?? 0
        }
        age = read("Age")
        skinTone = read("Tone")
        guard Self.range.contains(age), Self.range.contains(skinTone) else { return nil }
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID) throws -> DocumentCommand {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard let old = Self(in: scene, portrait: portrait), let object = scene.objects[portrait],
              let head = object.kind.meshData, let body = object.parentID,
              Self.range.contains(age), Self.range.contains(skinTone) else {
            throw PolyCoreError.invalidOperation("Choose a mapped study portrait and use Age and Skin Tone from −1 to 1.")
        }
        var animation = scene.propertyAnimation ?? .init()
        var edits = [DocumentCommand]()
        let relief = StudioPortraitAppearance.reliefID(portrait)
        func usesControl(_ path: AnimatedPath) -> Bool {
            guard path.owner == portrait.rawValue else { return false }
            if path.channel == .custom { return path.key?.hasPrefix(Self.prefix) == true }
            return path.channel == .shapeWeight && path.element == relief.rawValue
        }
        guard !animation.curves.contains(where: { usesControl($0.target) }),
              !animation.drivers.contains(where: { usesControl($0.target) || $0.variables.values.contains(where: usesControl) }) else {
            throw PolyCoreError.invalidOperation("Disconnect the keyed or driven complexion before adjusting it.")
        }
        func store(_ name: String, _ value: Double?) {
            let property = CustomProperty(objectID: portrait, key: Self.prefix + name, value: value ?? 0)
            animation.custom.removeAll { $0.path == property.path }
            if value != nil { animation.custom.append(property) }
        }
        // Recompute from the original factors to avoid cumulative rounding. If a
        // factor was painted over, treat the current value as the new starting
        // point at the old slider position. Never replace a texture or artist map.
        func scaled(_ name: String, _ current: Double, from prior: Double, to next: Double, cap: Double = .infinity) -> Double {
            let path = AnimatedPath(portrait.rawValue, .custom, key: Self.prefix + name)
            let saved = animation.custom.first { $0.path == path }?.value
            let base = saved.flatMap { min(cap, $0 * prior) == current ? $0 : nil } ?? (current / prior)
            store(name, next == 1 ? nil : base)
            return min(cap, base * next)
        }
        for owner in [portrait, body] {
            if scene.effectiveLocked(objectID: owner) { throw PolyCoreError.objectLocked(owner) }
            guard let mesh = scene.objects[owner]?.kind.meshData, scene.objectsUsingMesh(mesh.meshID) == [owner],
                  let slot = mesh.materialSlots.first, let id = slot, var skin = scene.materials[id],
                  mesh.materialSlots.filter({ $0 == id }).count == 1, scene.objectsUsingMaterial(id) == [owner],
                  skin.shaderGraph == nil, skin.colorLink == nil,
                  !scene.materials.values.contains(where: { $0.colorLink?.material == id }) else {
                throw PolyCoreError.invalidOperation("Use an independent skin mesh and material without shared or linked colors.")
            }
            let face = owner == portrait
            func driven(_ path: AnimatedPath) -> Bool {
                guard path.owner == id.rawValue else { return false }
                return [.baseRed, .baseGreen, .baseBlue].contains(path.channel) && skinTone != old.skinTone
                    || !face && path.channel == .roughness && age != old.age
            }
            guard !animation.curves.contains(where: { driven($0.target) }),
                  !animation.drivers.contains(where: { driven($0.target) }) else {
                throw PolyCoreError.invalidOperation("Disconnect animated skin values before changing the complexion.")
            }
            if skinTone != old.skinTone {
                // Same linear-light gain on the head atlas and sampled neck.
                // Darkening absorbs a little more blue than red.
                for c in 0..<3 {
                    func gain(_ tone: Double) -> Double {
                        1 + tone * (tone < 0 ? [0.55, 0.63, 0.67] : [0.29, 0.39, 0.44])[c]
                    }
                    let start = skin.baseColorFactor[c]
                    let end = scaled((face ? "Head" : "Body") + String(c), start, from: gain(old.skinTone), to: gain(skinTone))
                    skin.baseColorFactor[c] = end
                    if !face && skin.subsurfaceColor[c] == start { skin.subsurfaceColor[c] = end }
                }
            }
            if age != old.age {
                if face {
                    skin.normalScale = scaled("Detail", skin.normalScale, from: 1 + 0.57 * old.age, to: 1 + 0.57 * age)
                } else {
                    skin.roughnessFactor = scaled("BodyFinish", skin.roughnessFactor,
                                                  from: 1 + 0.14 * old.age, to: 1 + 0.14 * age, cap: 1)
                }
            }
            guard skin.baseColorFactor.isFinite, skin.normalScale.isFinite, skin.subsurfaceColor.isFinite else {
                throw PolyCoreError.invalidOperation("The edited skin factors must be finite.")
            }
            if skin != scene.materials[id] { edits.append(.updateMaterial(material: skin)) }
        }
        if age != old.age {
            let existing = head.shapeKeys.first { $0.id == relief }
            guard !head.shapeKeys.contains(where: { $0.isSolo || $0.basis == relief }),
                  head.blinking?.keys.contains(relief) != true,
                  !scene.skeletons.values.contains(where: { $0.rigAuthoring?.correctives.contains { $0.shapeKeyID == relief } == true }),
                  !head.faceControls.contains(where: { $0.links.contains { $0.shapeKeyID == relief } }),
                  !scene.clips.values.contains(where: { $0.tracks.contains { $0.target == .shapeKeyWeight(portrait, relief) } }) else {
                throw PolyCoreError.invalidOperation("Disconnect animated portrait age and turn off shape Solo before adjusting Age.")
            }
            let deltas = Self.creases(head)
            let shape = ShapeKey(id: relief, name: "Portrait age", weight: old.age, vertexDeltas: deltas, range: Self.range)
            guard !deltas.isEmpty, existing == (old.age == 0 ? nil : shape) else {
                throw PolyCoreError.invalidOperation("Restore the portrait's original skin detail and age shape before changing Age.")
            }
            if age == 0 {
                edits.append(.removeShapeKey(objectID: portrait, shapeKeyID: relief))
            } else if existing != nil {
                edits.append(.setShapeKeyWeight(objectID: portrait, shapeKeyID: relief, weight: age))
            } else {
                guard head.shapeKeys.count < 1024, !head.shapeKeys.contains(where: { $0.name == shape.name }) else {
                    throw PolyCoreError.invalidOperation("Make room for an additional shape and reserve the name Portrait age for this control.")
                }
                var added = shape
                added.weight = age
                edits.append(.addShapeKey(objectID: portrait, shapeKey: added))
            }
            store("Age", age == 0 ? nil : age)
        }
        if skinTone != old.skinTone { store("Tone", skinTone == 0 ? nil : skinTone) }
        if animation != (scene.propertyAnimation ?? .init()) {
            // The same two edits in either order should produce the same saved take.
            let owned = animation.custom.filter { usesControl($0.path) }
            animation.custom.removeAll { usesControl($0.path) }
            animation.custom += owned.sorted { ($0.path.key ?? "") < ($1.path.key ?? "") }
            try animation.validate(in: scene)
            edits.append(.setPropertyAnimation(animation.isEmpty ? nil : animation))
        }
        return .batch(commands: edits, label: "Edit portrait complexion")
    }

    /// The studies encode the actual fold pattern as local depth. Feather
    /// weaker displacements to zero at the cutoff and keep the fine texture
    /// in the normal map. At most 4,000 vertices need extra deltas.
    private static func creases(_ mesh: MeshObjectData) -> [UInt64: SIMD3<Double>] {
        var result = [UInt64: SIMD3<Double>]()
        for (name, count, scale) in [("Cheek compression lines", 3_000, 0.62), ("Skin relief", 1_000, 0.80)] {
            guard let source = mesh.shapeKeys.first(where: { $0.name == name }) else { continue }
            let depths = source.vertexDeltas.values.map { abs($0.z) }.sorted(by: >)
            let floor = depths.count > count ? depths[count] : 0
            for (id, delta) in source.vertexDeltas where abs(delta.z) > floor {
                let t = min(1, (abs(delta.z) - floor) / max(0.00002, floor * 0.6))
                let z = delta.z * scale * t * t * (3 - 2 * t)
                result[id, default: .zero].z += z
            }
        }
        return result
    }
}

public extension DocumentSnapshot {
    /// These values are only one component of a coordinated edit. Changing the
    /// shirt alone, for example, would invalidate its relationship to the body.
    func portraitWeightRestriction(_ id: ShapeKeyID, on owner: ObjectID) -> String? {
        if PortraitCut.breathID(on: owner) == id {
            return "Use Scene portrait → Acting to animate the figure and its clothing together."
        }
        if PortraitProportions.isManaged(id, on: owner) {
            return "Use Scene portrait → Body to adjust the figure and its clothing together."
        }
        if PortraitComplexion.isManaged(id, on: owner),
           let data = objects[owner]?.kind.meshData,
           !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty {
            return "Use Scene portrait → Skin → Age to adjust the relief and complexion together."
        }
        return nil
    }
}

/// Quick portrait review on a disposable scene. Keep the artist's lights,
/// exposure and grade, including when the same command is used for Apply.
public enum StudioPortraitFilm {
    // Keep the editor and render_frame on the same camera grid and transport.
    // One ray through the cornea and a return path need more than a direct hit.
    public static let width = 512
    public static let height = 640
    public static let traceSettings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 4, enableDenoiser: true)

    public enum Preview: Sendable {
        case scene, film, traced
    }

    public static func initialPreview(in scene: DocumentSnapshot, supportsTracing: Bool) -> Preview {
        guard scene.environment.postProcess == PostProcessSettings(),
              scene.filmColor == nil, scene.compositeGraph?.isActive != true else { return .scene }
        return supportsTracing ? .traced : .film
    }

    public static func preview(in scene: DocumentSnapshot, portrait: ObjectID) throws -> DocumentSnapshot {
        // The grade belongs to the preview image. A complete Head II study
        // can use it before a body, rig or clothing has been fitted.
        guard let mesh = scene.objects[portrait]?.kind.meshData,
              !StudioPortraitFoundation.studyControls(in: mesh.shapeKeys).isEmpty else {
            throw PolyCoreError.invalidOperation("Choose a Head II portrait for Film preview.")
        }
        var copy = scene
        copy.environment.postProcess.toneMapper = .agx
        copy.environment.postProcess.fxaaEnabled = true
        return copy
    }
}

/// A reversible lighting compensation for the fitted Head II face chart.
/// Keep the original colour and artist edits intact. Only swap the diffuse binding.
/// Each generated image stays available after turning the effect off. It is never
/// overwritten. Painted, renamed or shared alternates disable the control.
public struct PortraitSkinLight: Equatable, Sendable {
    public enum Mode: String, Sendable, CaseIterable {
        case source, even, detail, softLids
    }
    public let mode: Mode
    public var enabled: Bool { mode != .source }
    private let source: ImageID
    private let digest: String
    private let material: MaterialID
    private let owner: ObjectID
    private static let width = 2304, height = 2048
    private static let prefix = "Studio skin light • "

    private static let detailPrefix = prefix + "Detail • "
    private static let softPrefix = prefix + "Soft lids • "

    // Reversible IDs. Keep the original even-light ID and title so existing
    // documents use their exact saved pixels, including when switching back.
    private static func mapID(_ image: ImageID, _ mode: Mode) -> ImageID {
        var bytes = image.rawValue.uuid
        bytes.0 ^= 0x4d
        bytes.1 ^= 0xe3
        switch mode {
        case .source: return image
        case .even: bytes.2 ^= 0x1a
        case .detail: bytes.2 ^= 0x1b
        case .softLids: bytes.2 ^= 0x1c
        }
        return ImageID(rawValue: UUID(uuid: bytes))
    }

    private static func title(_ input: String, _ output: String, _ mode: Mode) -> String {
        let label = mode == .softLids ? softPrefix : (mode == .detail ? detailPrefix : prefix)
        return label + input.prefix(24) + " • " + output.prefix(24)
    }

    public init?(in scene: DocumentSnapshot, portrait: ObjectID) {
        guard let mesh = scene.objects[portrait]?.kind.meshData,
              !StudioPortraitFoundation.studyControls(in: mesh.shapeKeys).isEmpty,
              let geometry = scene.meshes[mesh.meshID], geometry.vertexCount == 199795,
              let slot = mesh.materialSlots.first, let id = slot,
              let skin = scene.materials[id], skin.skinProfile != nil,
              skin.shaderGraph == nil, skin.colorLink == nil, skin.normalTexture != nil,
              skin.metallicRoughnessTexture != nil, scene.objectsUsingMaterial(id) == [portrait],
              let binding = skin.baseColorTexture, binding.uvLayerID == 1,
              binding.udimTiles == nil, let current = scene.images[binding.imageID],
              !current.isMissingOrCorrupt else { return nil }
        let active: Mode = current.name.hasPrefix(Self.softPrefix) ? .softLids
            : current.name.hasPrefix(Self.detailPrefix) ? .detail
            : current.name.hasPrefix(Self.prefix) ? .even : .source
        let original = Self.mapID(current.id, active)
        guard let image = scene.images[original], !image.isMissingOrCorrupt,
              image.width == Self.width, image.height == Self.height,
              !image.name.hasPrefix(Self.prefix) else { return nil }
        for choice in Mode.allCases {
            let map = Self.mapID(original, choice)
            if choice != .source, let other = scene.images[map] {
                guard other.width == image.width, other.height == image.height,
                      !other.isMissingOrCorrupt,
                      other.name == Self.title(image.sha256, other.sha256, choice) else { return nil }
            }
            guard Set(scene.materialsUsingImage(map)).isSubset(of: [id]),
                  skin.allTextureBindings.filter({ $0.imageID == map }).count == (current.id == map ? 1 : 0),
                  !skin.allTextureBindings.contains(where: { $0.udimTiles?.values.contains(map) == true }),
                  !scene.referencePictures.contains(where: { $0.imageID == map }),
                  scene.environment.hdriImageID != map else { return nil }
        }
        mode = active
        source = original
        digest = image.sha256
        material = id
        owner = portrait
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID, enabled: Bool) throws -> DocumentCommand {
        // A legacy request for true must not change an already relit detail map.
        try command(in: scene, portrait: portrait, mode: enabled ? (self.enabled ? mode : .even) : .source)
    }

    public func command(in scene: DocumentSnapshot, portrait: ObjectID, mode: Mode) throws -> DocumentCommand {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard !scene.effectiveLocked(objectID: portrait) else { throw PolyCoreError.objectLocked(portrait) }
        guard self == Self(in: scene, portrait: portrait), var skin = scene.materials[material],
              let input = scene.images[source] else {
            throw PolyCoreError.invalidOperation("Restore the independent Head II skin maps before changing the lighting.")
        }
        guard mode != self.mode else {
            throw PolyCoreError.invalidOperation("The selected skin lighting is already active.")
        }
        let target = Self.mapID(source, mode)
        var commands: [DocumentCommand] = []
        if scene.images[target] == nil {
            guard let map = ColorService.decodeRGBA8(data: input.encodedBytes, isSRGB: true),
                  map.width == Self.width, map.height == Self.height else {
                throw PolyCoreError.invalidOperation("Could not decode the fitted skin atlas.")
            }
            let bytes = try Self.correct(map.bytes, mode: mode)
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: map.width,
                                                      height: map.height, isSRGB: true).get()
            let sha = ImageResource.computeSHA256Hex(png)
            let image = ImageResource(id: target, name: Self.title(digest, sha, mode), sha256: sha, format: .png,
                                      width: map.width, height: map.height, encodedBytes: png)
            commands.append(.addImage(image: image))
        }
        skin.baseColorTexture?.imageID = target
        commands.append(.updateMaterial(material: skin))
        return .batch(commands: commands, label: mode == .source ? "Restore source skin" : "Relight skin")
    }

    // Work on the low frequencies of the chart, never on a camera projection.
    // A coarse gain field retains individual freckles, pores and brow strands.
    static func correct(_ rgba: [UInt8], mode: Mode = .even) throws -> [UInt8] {
        precondition(rgba.count == width * height * 4)
        if mode == .source { return rgba }
        if mode == .softLids {
            return try softenLids(correct(rgba, mode: .detail))
        }
        let step = 8, cols = width / step, rows = height / step
        var pigment = [SIMD3<Double>](repeating: .zero, count: cols * rows)
        for y in 0..<height {
            if y % 64 == 0 { try Task.checkCancellation() }
            for x in 0..<width {
                let i = (y * width + x) * 4
                let rgb = SIMD3(Double(rgba[i]), Double(rgba[i+1]), Double(rgba[i+2]))
                pigment[(y / step) * cols + x / step] += rgb / Double(step * step)
            }
        }
        func ease(_ x: Double) -> Double {
            let t = min(1, max(0, x))
            return t * t * (3 - 2 * t)
        }
        func blur(_ src: [Double], _ radius: Int) -> [Double] {
            var tmp = src, result = src
            let k = 1.0 / Double(2 * radius + 1)
            for y in 0..<rows {
                let i = y * cols
                var sum = 0.0
                for x in -radius...radius { sum += src[i + max(x, 0)] }
                for x in 0..<cols {
                    tmp[i+x] = sum * k
                    sum += src[i+min(cols-1,x+radius+1)] - src[i+max(0,x-radius)]
                }
            }
            for x in 0..<cols {
                var sum = 0.0
                for y in -radius...radius { sum += tmp[max(y, 0)*cols+x] }
                for y in 0..<rows {
                    result[y*cols+x] = sum * k
                    sum += tmp[min(rows-1,y+radius+1)*cols+x] - tmp[max(0,y-radius)*cols+x]
                }
            }
            return result
        }
        var gains = [SIMD3<Double>](repeating: SIMD3(repeating: 1), count: pigment.count)
        func field(channel: Int?) -> [Double] {
                let level = pigment.map { rgb in
                    if let channel { return rgb[channel] }
                    return rgb.x * 0.26 + rgb.y * 0.64 + rgb.z * 0.10
                }
            // Paired jaw patches provide a pigment anchor for the individual.
            var anchor = [Double]()
            for y in 150..<178 {
                for x in 48..<76 {
                    anchor.append(level[y*cols+x])
                    anchor.append(level[y*cols+cols-x-1])
                }
            }
            let base = max(16, anchor.sorted()[anchor.count/2])
            let smooth = blur(level, 1)
            let broad = blur(blur(level, 4), 4)
            let wide = mode == .detail ? blur(blur(level, 10), 10) : []
            var correction = [Double](repeating: 0, count: level.count)
            for y in 0..<rows {
                let v = (Double(y)+0.5)/Double(rows)
                for x in 0..<cols {
                    let u = abs((Double(x)+0.5)/Double(cols) - 0.5)
                    let i = y*cols+x
                    let face = ease((v-0.15)/0.08) * ease((0.715-v)/0.1) * ease((0.325-u)/0.07)
                    guard face > 0 else { continue }
                    func ellipse(_ cx:Double, _ cy:Double, _ w:Double, _ h:Double) -> Double {
                        let dx = (u-cx)/w, dy = (v-cy)/h
                        return ease((1-dx*dx-dy*dy)/0.62)
                    }
                    let lip = ellipse(0,0.522,0.158,0.057)
                    let brow = ellipse(0.142,0.213,0.145,0.041)
                    let nostril = ellipse(0.046,0.422,0.040,0.023)
                    let low = log(base/max(8,broad[i]))
                    let mid = log(max(8,broad[i])/max(8,smooth[i]))
                    let cheek = ease((u-0.105)/0.08) * ease((v-0.29)/0.13) * ease((0.6-v)/0.06)
                    if mode == .detail {
                        // Estimate illumination over a wider area near the orbit and mouth.
                        // The narrow band includes lids, lip edges and freckles. Do not
                        // treat those as patches of shadow to be flattened to jaw colour.
                        let orbital = ellipse(0.145, 0.292, 0.150, 0.111)
                        let mouth = ellipse(0, 0.514, 0.20, 0.118)
                        let preserve = max(orbital, 0.78 * mouth)
                        let neutral = (0.64 + 0.34 * cheek) * low + (0.08 + 0.10 * cheek) * mid
                        let slow = log(base / max(8, wide[i]))
                        let folded = 0.36 * slow - 0.20 * mid
                        let blend = neutral + (folded - neutral) * preserve
                        let protected = (1 - 0.76 * nostril) * (1 - 0.68 * brow) * (1 - 0.73 * lip)

                        // Attenuate existing highlights on the nose and lips. Keep
                        // the response zero on uniform skin, even below the eye.
                        let nose = ellipse(0, 0.398, 0.098, 0.084)
                        let bridge = ellipse(0, 0.33, 0.061, 0.22)
                        let bright = max(0, -mid) * 0.55 + max(0, -low) * 0.36
                        let glare = max(nose, max(lip, bridge)) * min(0.145, bright)
                        let lid = ellipse(0.14, 0.291, 0.13, 0.073)
                        let shade = lid * min(0.16, max(0, 0.55 * low + 0.45 * mid))
                        let amount = blend * protected - glare - shade
                        let weight = channel == nil ? 1 - 0.34 * cheek : 0.34 * cheek
                        correction[i] = face * weight * min(0.30, max(-0.20, amount))
                        continue
                    }
                    let eye = ellipse(0.136,0.282,0.104,0.038)
                    let mask = face * (1-lip) * (1-brow) * (1-0.78*nostril) * (1-0.65*eye)
                    let delta = (0.59 + 0.37 * cheek) * low + (0.28 + 0.66 * cheek) * mid
                    let cast = 0.23 + 0.72 * cheek
                    let weight = channel == nil ? 1-cast : cast
                    correction[i] = mask * weight * min(0.30,max(-0.20,delta))
                }
            }
            return correction
        }
        // Mix the common exposure field with smaller channel-specific
        // corrections. Interpolate a single gain per channel at full size.
        let common = field(channel: nil)
        for c in 0..<3 {
            let extra = field(channel: c)
            for i in gains.indices { gains[i][c] = exp(common[i] + extra[i]) }
        }
        var result = rgba
        for y in step..<(height-step) {
            if y % 32 == 0 { try Task.checkCancellation() }
            let py = (Double(y)+0.5)/Double(step)-0.5, iy = Int(py)
            let fy = py-Double(iy)
            for x in step..<(width-step) {
                let px = (Double(x)+0.5)/Double(step)-0.5, ix = Int(px)
                let fx = px - Double(ix), j = iy*cols+ix
                let top = gains[j] + (gains[j+1]-gains[j])*fx
                let bottom = gains[j+cols] + (gains[j+cols+1]-gains[j+cols])*fx
                let gain = top + (bottom-top)*fy
                if gain == SIMD3(repeating: 1) { continue }
                let i = (y*width+x)*4
                for channel in i...i+2 {
                    result[channel] = UInt8(clamping: Int((Double(rgba[channel]) * gain[channel-i]).rounded()))
                }
            }
        }
        return result
    }

    // On this fixed Head II chart, a dark stripe in the colour map can
    // duplicate the modeled lower fold. Subtract part of that band, keeping
    // pore-scale variation and the broader colour of each side of the face.
    // Use one integral table per channel, restricted to the eye and cheek rows.
    private static func softenLids(_ pixels: [UInt8]) throws -> [UInt8] {
        let row = 400, rows = 480, stride = width + 1
        var table = [Int](repeating: 0, count: stride * (rows + 1))
        var result = pixels
        func ramp(_ t: Double) -> Double {
            let u = min(1, max(0, t))
            return u * u * (3 - 2 * u)
        }
        for c in 0..<3 {
            for j in 0..<rows {
                if j % 64 == 0 { try Task.checkCancellation() }
                var total = 0
                for x in 0..<width {
                    total += Int(pixels[4 * ((j + row) * width + x) + c])
                    table[(j+1)*stride+x+1] = table[j*stride+x+1] + total
                }
            }
            for y in 498..<755 {
                if y % 32 == 0 { try Task.checkCancellation() }
                for x in 580..<1724 {
                    let u = abs(Double(x) + 0.5 - 1152)
                    let edge = ramp((u-65)/125) * ramp((552-u)/140)
                    if edge == 0 { continue }
                    // The two lower arcs rise towards their corners. Taper
                    // across the upper lid too, stopping before the brow.
                    let t = (u - 296)/192
                    let v = Double(y) + 0.5 + min(38, 26*t*t)
                    let lower = ramp((v-577)/50) * ramp((750-v)/71)
                    let upper = ramp((Double(y)-498)/45) * ramp((610-Double(y))/57)
                    let mask = edge * (lower + upper * 0.52)
                    if mask == 0 { continue }
                    func average(_ j: Int, _ rx: Int, _ ry: Int) -> Double {
                        let a = (j-row-ry)*stride, b = (j-row+ry+1)*stride
                        let l = x-rx, r = x+rx+1
                        let sum = (table[b+r]-table[b+l]) - (table[a+r]-table[a+l])
                        return Double(sum)/Double((rx*2+1)*(ry*2+1))
                    }
                    let local = average(y, 5, 4)
                    let wide = 0.5 * (average(y, 41, 48) + average(y, 62, 71))
                    let cheek = average(752, 76, 36)
                    let correction = 0.74 * mask * (0.78*(wide-local) + 0.32*(cheek-wide))
                    let index = 4*(y*width+x) + c
                    let value = Double(pixels[index]) + min(54, max(-44, correction))
                    result[index] = UInt8(clamping: Int(value.rounded()))
                }
            }
        }
        return result
    }
}
