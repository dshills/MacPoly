import Foundation
import simd

public enum CADStudioView: String, Sendable, CaseIterable {
    case hero, square, profile
}

public extension DocumentSnapshot {
    var hasCADStudio: Bool {
        objects.values.contains { $0.name == "Product portrait" && $0.kind.cameraData != nil } &&
        objects.values.contains { $0.name == "Studio table" && $0.kind.meshData != nil }
    }

    func cadStudioCommand(view: CADStudioView = .hero) throws -> DocumentCommand {
        guard !hasCADStudio else {
            throw PolyCoreError.invalidOperation("A studio is already set up. Use Render Preview or undo the setup to change views.")
        }
        var next = self
        try next.smoothLinkedSurfaces()
        try next.productStage(view: view)
        try next.validateLibraryClosure()
        return .applyLibrary(LibraryTransition(before: self, after: next, label: "Set Up Product Studio"))
    }

    private mutating func productStage(view: CADStudioView) throws {
        guard let link = cadLink else { throw PolyCoreError.invalidOperation("Link an assembly first.") }
        typealias V = SIMD3<Double>
        let root = rootCollectionID
        // Keep the same camera and light positions when the lens shade moves.
        // Other assemblies use their assembled bounds, in the MacPoly basis.
        let names = Set(link.parts.map(\.name))
        let argento = names.isSuperset(of: ["Element 1","Magnesium deck","Palm rest","Finder roof"])
        var low = V(repeating: Double.infinity), high = -low
        for part in link.parts {
            for i in stride(from: 0, to: part.positions.count, by: 3) {
                let p = V(part.positions[i], part.positions[i+2], -part.positions[i+1]) / 1000
                low = simd_min(low, p)
                high = simd_max(high, p)
            }
        }
        let midpoint = (low + high) * 0.5
        let span = high - low
        let scale = argento ? 1 : max(0.04, simd_length(span) / (view == .hero ? 0.107 : 0.125))
        guard scale.isFinite, scale < 10000 else {
            throw PolyCoreError.invalidOperation("This assembly is too large for the tabletop studio.")
        }
        let origin = argento ? V.zero : V(midpoint.x, low.y, midpoint.z)
        let reference = view == .profile ? V(0,0.039,0.013) : V(0.002,0.043,0.013)
        let center = argento ? reference : midpoint
        func position(_ point: V) -> V { center + (point - reference) * scale }
        func item(_ name: String, _ kind: ObjectKind, _ t: Transform) -> SceneObject {
            SceneObject(name: name, collectionID: root, transform: t, kind: kind)
        }
        func aim(_ point: V, _ target: V) -> Transform {
            CameraMath.cameraWorldTransform(eye: point, target: target)
        }
        calibratedLighting = true
        environment = EnvironmentSettings()
        environment.ambientIntensity = 0.08
        environment.hdriVisibleInBackground = false
        environment.backgroundColor = [0.012,0.016,0.022]
        let profile = view == .profile
        let square = view == .square
        let eye = profile ? V(0.355,0.0765,0.063) : (square ? V(-0.141,0.149,0.384) : V(-0.218,0.176,0.421))
        if profile { environment.backgroundColor = [0.003,0.003,0.004] }
        let camera = item("Product portrait", .camera(CameraData(projection: .perspective(focalLengthMM: 76), nearClip: 0.003 * scale, farClip: 8 * scale)), aim(position(eye),center))
        renderSettings.activeCameraID = camera.id
        renderSettings.width = 2400
        renderSettings.height = (square || profile) ? 2400 : 1600
        let sweep: MeshHandle
        if square || profile {
            // Bend the far edge upward to keep the horizon out of low shots.
            var points = [V](), indices = [UInt32]()
            func row(_ depth: Double, _ height: Double) {
                let first = UInt32(points.count)
                for side: Double in [-1.8, 1.8] {
                    points.append(profile ? V(depth,height,side) : V(-side,height,depth))
                }
                if first > 0 { indices += [first-2, first, first+1, first-1] }
            }
            row(1.6,0.005)
            for i in 0...48 {
                let t = Double(i) * .pi / 96
                row(-0.28 - 0.36 * sin(t), 0.005 + 0.36 * (1 - cos(t)))
            }
            row(-0.64,1.2)
            sweep = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: indices.count/4),
                                                faceVertexIndices: indices).get().mesh
        } else {
            sweep = MeshHandle.cube(size: [4,0.01,4])
        }
        meshes[sweep.meshID] = sweep
        let slate = MaterialResource(name: "Slate", baseColorFactor: [0.009,0.012,0.017,1], metallicFactor: 0.1, roughnessFactor: 0.48)
        materials[slate.id] = slate
        let floor = item("Studio table", .mesh(.init(meshID: sweep.meshID, materialSlots: [slate.id])),
                         Transform(translation: origin + V(0,-0.0051 * scale,0), rotation: .identity, scale: V(repeating: scale)))
        func panel(_ name: String, _ point: V, _ w: Double, _ h: Double, _ power: Double, _ tint: V) -> SceneObject {
            item(name, .light(.init(kind: .area(width: w * scale, height: h * scale), color: tint, intensity: power * scale * scale)), aim(position(point),center))
        }
        var rig = [camera, floor,
                   panel("Silk", [-0.22,0.31,0.13], 0.20,0.25, 0.74, [1,0.91,0.80]),
                   panel("Silver edge", [0.17,0.23,-0.17], 0.26,0.073, 0.63, [0.76,0.85,1]),
                   panel("Window", [0.25,0.16,0.28], 0.069,0.23, 0.35, [0.88,0.92,1]),
                   panel("Lens glint", [0.065,0.115,0.301], 0.071,0.012, 0.055, [0.64,0.93,1]),
                   panel("Bounce", [-0.084,0.092,0.30], 0.19,0.17, 0.48, [1,0.95,0.92]),
                   panel("Strip", [-0.26,0.10,-0.09], 0.03,0.17, 0.40, [1,0.86,0.73])]
        if square {
            rig.append(panel("Nameplate", [0.13,0.031,0.35],0.18,0.1,0.115,[0.87,0.93,1]))
        }
        if profile {
            rig.append(panel("Side fill", [0.23,0.18,-0.045],0.14,0.15,0.62,[0.78,0.88,1]))
        }
        for var obj in rig {
            obj.childOrder = collections[root]?.objectIDs.count ?? 0
            objects[obj.id] = obj
            objectOrder.append(obj.id)
            collections[root]?.objectIDs.append(obj.id)
        }
        let pebble = argento ? try StudioSurface(leather: true) : nil
        let satin = try StudioSurface(leather: false)
        for part in link.parts {
            let id = MaterialID(part.id)
            guard var m = materials[id], m.realSize == nil, m.baseColorTexture == nil, m.normalTexture == nil,
                  m.shaderGraph == nil, m.metallicRoughnessTexture == nil, m.surfacePattern == .none else { continue }
            let leather = argento && ["Chassis","Grip frame","Palm rest"].contains(part.name)
            if leather || (m.metallicFactor > 0.5 && m.roughnessFactor > 0.18) {
                let tile = leather ? (pebble ?? satin) : satin
                images[tile.albedo.id] = tile.albedo
                images[tile.normal.id] = tile.normal
                m.baseColorTexture = TextureBinding(imageID: tile.albedo.id)
                m.normalTexture = TextureBinding(imageID: tile.normal.id)
                m.realSize = RealSize(meters: tile.size)
                if leather {
                    m.clearcoatFactor = 0.48
                    m.clearcoatRoughness = 0.35
                } else { m.anisotropy = 0.34 }
            }
            if argento && (part.name == "Element 1" || part.name == "Circular polarizer") {
                m.ior = 1.62
                m.iridescenceFactor = 0.37
                m.iridescenceThicknessNM = 290
                m.clearcoatFactor = 0.45
                m.clearcoatRoughness = 0.058
            }
            materials[id] = m
        }
    }
}

// Tile in physical space so that tiny parts and the full body share a grain scale.
private struct StudioSurface {
    let albedo: ImageResource
    let normal: ImageResource
    let size: Double

    init(leather: Bool) throws {
        let n = 384
        size = leather ? 0.021 : 0.032
        var heights = [Float](repeating: 0, count: n*n)
        var color = [UInt8](repeating: 255, count: n*n*4)
        var normals = color
        func hash(_ i: Int, _ j: Int, _ seed: UInt32) -> Float {
            var k = UInt32(truncatingIfNeeded: i) &* 1597334677 ^ UInt32(truncatingIfNeeded: j) &* 3812015801 ^ seed
            k = (k ^ (k >> 16)) &* 2246822519
            k = (k ^ (k >> 13)) &* 3266489917
            return Float(k ^ (k >> 16)) / Float(UInt32.max)
        }
        func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v*255+0.5))) }
        for y in 0..<n {
            for x in 0..<n {
                let at = y*n + x
                let pore = hash(x,y,17) - 0.5
                let shade: Float
                if leather {
                    // Rounded, irregular cells with narrower valleys between them.
                    let cells = 22
                    let u = Float(x) * Float(cells) / Float(n)
                    let v = Float(y) * Float(cells) / Float(n)
                    let px = u + 0.038 * sin(8 * Float.pi * v) + 0.044 * sin(2 * Float.pi * v)
                    let py = v + 0.044 * sin(4 * Float.pi * u) + 0.027 * sin(6 * Float.pi * v + 2 * Float.pi * u)
                    let ix = Int(floor(px)), iy = Int(floor(py))
                    var first: Float = 9, second: Float = 9, grain: Float = 0
                    for j in (iy-1)...(iy+1) {
                        for i in (ix-1)...(ix+1) {
                            let a = (i+cells)%cells, b = (j+cells)%cells
                            let dx = Float(i) + 0.1 + 0.8 * hash(a,b,33) - px
                            let dy = Float(j) + 0.1 + 0.8 * hash(a,b,62) - py
                            let d = dx*dx + dy*dy
                            if d < first {
                                second = first
                                first = d
                                grain = hash(a,b,213)
                            } else { second = min(second,d) }
                        }
                    }
                    let valley = exp(-9 * max(0, sqrt(second) - sqrt(first)))
                    heights[at] = 0.85 - 0.55 * first - 0.54 * valley + 0.095 * pore
                    shade = 0.92 - 0.36 * valley - 0.12 * grain + 0.12 * pore
                } else {
                    let line = hash(0,y,542) - 0.5
                    let fleck = 0.55 * line + 0.45 * pore
                    heights[at] = 0.098 * fleck
                    shade = 0.89 + 0.19 * fleck
                }
                let value = byte(shade)
                for c in 0..<3 { color[4*at+c] = value }
            }
        }
        for y in 0..<n {
            for x in 0..<n {
                let dx = heights[y*n + (x+n-1)%n] - heights[y*n + (x+1)%n]
                let dy = heights[((y+n-1)%n)*n+x] - heights[((y+1)%n)*n+x]
                let slope: Float = leather ? 1.75 : 1.1
                let normal = simd_normalize(SIMD3<Float>(dx*slope,dy*slope,1))
                for c in 0..<3 { normals[4*(y*n+x)+c] = byte(normal[c]*0.5+0.5) }
            }
        }
        func map(_ pixels: [UInt8], _ isColor: Bool) throws -> ImageResource {
            let label = (leather ? "Pebbled leather" : "Satin metal") + (isColor ? " • Color" : " • Normal")
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: n, height: n, isSRGB: isColor).get()
            return ImageResource(name: label, format: .png, width: n, height: n, encodedBytes: png)
        }
        albedo = try map(color,true)
        normal = try map(normals,false)
    }
}
