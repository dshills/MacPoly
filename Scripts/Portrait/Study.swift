import Darwin
import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

typealias V = SIMD3<Double>

func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw ExchangeError.invalidInput(message) }
}

func image(_ name: String, _ size: Int, _ rgba: [UInt8], color: Bool) throws -> ImageResource {
    let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: size, height: size, isSRGB: color).get()
    return ImageResource(name: name, format: .png, width: size, height: size, encodedBytes: bytes)
}

func checker() throws -> ImageResource {
    let size = 512
    var pixels = [UInt8]()
    for y in 0..<size {
        for x in 0..<size {
            let c: UInt8 = (x / 16 + y / 16).isMultiple(of: 2) ? 205 : 72
            pixels += [x % 128 < 2 ? 255 : c, y % 128 < 2 ? 255 : c, c, 255]
        }
    }
    return try image("UV grid", size, pixels, color: true)
}

func sourceImage(_ url: URL, side: Int, bits: Int) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
          cg.width == side, cg.height == side, cg.bitsPerComponent == bits else {
        throw ExchangeError.invalidInput("Unexpected image at \(url.lastPathComponent)")
    }
    return cg
}

func albedo(_ dir: URL, size: Int) throws -> ImageResource {
    let url = dir.appending(path: "lambertian.jpg")
    let cg = try sourceImage(url, side: 4096, bits: 8)
    if size == 4096 {
        return try ImageResource(name: "Lambertian", format: .jpeg, width: size, height: size, encodedBytes: Data(contentsOf: url))
    }
    var rgba = [UInt8](repeating: 0, count: size * size * 4)
    try rgba.withUnsafeMutableBytes { buffer in
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ExchangeError.invalidInput("Cannot resize color") }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
    }
    for i in stride(from: 3, to: rgba.count, by: 4) { rgba[i] = 255 }
    return try image("Lambertian", size, rgba, color: true)
}

// Native OBJ import flips V. The tracer constructs its bitangent along increasing
// native V (down the image), so both channels use negative height derivatives.
func normals(_ heights: [UInt16], size: Int) -> [UInt8] {
    var map = [UInt8](repeating: 255, count: size * size * 4)
    let gain = Float(size) * 0.008 / (2 * 65535)
    for y in 0..<size {
        for x in 0..<size {
            let i = y * size + x
            let dx = Int(heights[x == 0 ? i : i-1]) - Int(heights[x+1 == size ? i : i+1])
            let dy = Int(heights[y == 0 ? i : i-size]) - Int(heights[y+1 == size ? i : i+size])
            let n = simd_normalize(SIMD3<Float>(Float(dx) * gain, Float(dy) * gain, 1))
            for k in 0..<3 { map[4*i+k] = UInt8(clamping: Int(((1 + n[k]) * 127.5).rounded())) }
        }
    }
    return map
}

func normalMap(_ dir: URL, size: Int) throws -> ImageResource {
    let cg = try sourceImage(dir.appending(path: "bump.png"), side: 6000, bits: 16)
    var heights = [UInt16](repeating: 0, count: size * size)
    try heights.withUnsafeMutableBytes { buffer in
        guard let ctx = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 16,
                                  bytesPerRow: size * 2, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo.byteOrder16Little.rawValue)
        else { throw ExchangeError.invalidInput("Cannot decode height") }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
    }
    return try image("Normal from height", size, normals(heights, size: size), color: false)
}

func stage(_ mesh: MeshHandle, slots: Int, scan: Bool) -> DocumentSnapshot {
    var doc = DocumentSnapshot.makeEmpty(name: "Head study")
    func add(_ name: String, _ kind: ObjectKind, _ transform: Transform) -> ObjectID {
        let obj = SceneObject(name: name, collectionID: doc.rootCollectionID, childOrder: doc.objectOrder.count,
                              transform: transform, kind: kind)
        doc.objects[obj.id] = obj
        doc.objectOrder.append(obj.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        return obj.id
    }
    let label = scan ? "Infinite • Lee Perry-Smith • CC BY 3.0 • via McGuire and Cardenas" : "Generated control"
    doc.meshes[mesh.meshID] = mesh
    doc.meshNames[mesh.meshID] = label
    let mat = MaterialResource(name: "Clay", baseColorFactor: [0.42, 0.42, 0.42, 1], metallicFactor: 0, roughnessFactor: 0.58)
    doc.materials[mat.id] = mat
    let smooth = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
    let head = MeshObjectData(meshID: mesh.meshID, materialSlots: Array(repeating: mat.id, count: slots),
                              modifiers: scan ? [smooth] : [])
    _ = add(label, .mesh(head), .identity)
    let aim = scan ? V(0.002, -0.030, -0.061) : V(0, mesh.bounds.max.y - 0.145, 0)
    func look(_ offset: V) -> Transform { CameraMath.cameraWorldTransform(eye: aim + offset, target: aim) }
    for (name, offset, width, height, power) in [
        ("Key", V(-0.47, 0.40, 0.55), 0.57, 0.69, 8.0),
        ("Fill", V(0.50, 0.12, 0.62), 0.60, 0.56, 2.0),
        ("Rim", V(0.25, 0.32, -0.52), 0.18, 0.54, 9.5)
    ] {
        let light = LightData(kind: .area(width: width, height: height), color: .one, intensity: power, castsShadows: true)
        _ = add(name, .light(light), look(offset))
    }
    doc.environment = .init(backgroundColor: [0.045, 0.052, 0.063], exposureStops: -0.85, ambientIntensity: 0.10)
    doc.realisticSurfaces = true
    doc.calibratedLighting = true
    let settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: false)
    doc.renderSettings = .init(width: 800, height: 1000, realistic: settings)
    for (name, angle) in [("Front", 0.0), ("ThreeQuarter", -37.0), ("Profile", -90.0)] {
        let rad = angle * .pi / 180
        let cam = CameraData(projection: .perspective(focalLengthMM: 85), nearClip: 0.01, farClip: 20)
        let id = add(name, .camera(cam), look([0.685 * sin(rad), 0.012, 0.685 * cos(rad)]))
        if name == "ThreeQuarter" { doc.renderSettings.activeCameraID = id }
    }
    return doc
}

func save(_ original: DocumentSnapshot, _ dir: URL, name: String, color: ImageResource? = nil,
          normal: ImageResource? = nil) throws {
    var doc = original
    guard var mat = doc.materials.values.first else { throw ExchangeError.invalidInput("Missing surface") }
    if let color {
        doc.images[color.id] = color
        mat.baseColorFactor = .one
        mat.baseColorTexture = .init(imageID: color.id)
        mat.name = name
    }
    if let normal {
        doc.images[normal.id] = normal
        mat.normalTexture = .init(imageID: normal.id)
        mat.roughnessFactor = 0.48
    }
    doc.materials[mat.id] = mat
    let url = dir.appending(path: name + ".macpoly")
    _ = try PackageWriter().write(snapshot: doc, to: url)
    let after = try PackageReader().read(at: url).snapshot
    try check(!after.isReadOnly, "Read only")
    try check(doc.objects == after.objects, "Changed objects")
    try check(doc.materials == after.materials, "Changed material")
    try check(doc.renderSettings == after.renderSettings, "Changed render settings")
    try check(doc.environment == after.environment, "Changed environment")
    try check(doc.images.mapValues(\.encodedBytes) == after.images.mapValues(\.encodedBytes), "Changed images")
    try check(doc.meshes.values.first?.contentHashHex == after.meshes.values.first?.contentHashHex, "Changed mesh")
}

@main enum Study {
    static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("Portrait: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let args = CommandLine.arguments
        guard args.count >= 3, ["verify", "scan", "synthetic"].contains(args[1]),
              args[1] != "scan" || args.count == 4 else {
            throw ExchangeError.invalidInput("Expected verify, synthetic or scan with output directory")
        }
        let dir = URL(fileURLWithPath: args[2], isDirectory: true)
        if args[1] == "verify" {
            try verify(dir)
            return
        }
        if args[1] == "synthetic" {
            let made = try CharacterBody(detail: .medium).make(name: "Control")
            let doc = stage(made.mesh, slots: made.slots.count, scan: false)
            try save(doc, dir, name: "Clay")
            try save(doc, dir, name: "Checker", color: checker())
        } else {
            let source = URL(fileURLWithPath: args[3], isDirectory: true)
            // The archive uses ZBrush polygroup switches on a single skin.
            // Three folded quads cross in dominant-axis projection. Split
            // only those along the shorter diagonal with their original UVs.
            let raw = try String(contentsOf: source.appending(path: "head.OBJ"), encoding: .utf8)
            var obj = ""
            var splits = 0
            for line in raw.split(whereSeparator: { $0.isNewline }) {
                if line.hasPrefix("v ") || line.hasPrefix("vt ") {
                    obj += line + "\n"
                } else if line.hasPrefix("f ") {
                    let a = line.split(separator: " ")
                    try check(a.count == 5, "Expected a quad")
                    // Identified by first texture corner in the pinned archive.
                    switch a[1].split(separator: "/").last {
                    case "8249", "8253":
                        obj += "f \(a[1]) \(a[2]) \(a[4])\nf \(a[2]) \(a[3]) \(a[4])\n"
                        splits += 1
                    case "19377":
                        obj += "f \(a[1]) \(a[2]) \(a[3])\nf \(a[1]) \(a[3]) \(a[4])\n"
                        splits += 1
                    default: obj += line + "\n"
                    }
                }
            }
            try check(splits == 3, "Scan topology changed")
            let imported = try importOBJ(data: Data(obj.utf8)).snapshot
            guard imported.meshes.count == 1, let mesh = imported.meshes.values.first,
                  mesh.vertexCount == 8844, mesh.faceCount == 8845, !mesh.isReadOnlyPreview
            else { throw ExchangeError.invalidInput("Expected the editable LPS head") }
            let smooth = try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh
            let doc = stage(smooth, slots: 1, scan: true)
            try save(doc, dir, name: "Clay")
            try save(doc, dir, name: "Checker", color: checker())
            for size in [2048, 4096] {
                try autoreleasepool {
                    try save(doc, dir, name: "Head-\(size)", color: albedo(source, size: size),
                             normal: normalMap(source, size: size))
                }
            }
        }
    }
}

func verify(_ dir: URL) throws {
    let fm = FileManager.default
    let test = try PackageReader().read(at: dir.appending(path: "Clay.macpoly")).snapshot
    let scan = test.objects.values.contains { $0.name.hasPrefix("Infinite •") }
    if scan {
        for file in ["CREDIT.md", "Infinite-Scan_License.txt"] {
            try check(fm.fileExists(atPath: dir.appending(path: file).path), "Missing attribution file \(file)")
        }
    }
    let names = ["Clay", "Checker"] + (scan ? ["Head-2048", "Head-4096"] : [])
    let rig: Set<String> = ["Key", "Fill", "Rim", "Front", "ThreeQuarter", "Profile"]
    try check(rig.isSubset(of: Set(test.objects.values.map(\.name))) &&
              test.renderSettings.activeCameraID.flatMap { test.objects[$0]?.name } == "ThreeQuarter", "Incomplete rig")
    let flat = normals([UInt16](repeating: 128, count: 9), size: 3)
    try check(Array(flat[16..<20]) == [128, 128, 255, 255], "Flat normal must point out")
    let ramp = normals([0,0,0,0,0,65535,0,65535,0], size: 3)
    try check(ramp[16] < 127 && ramp[17] < 127, "Normal axes disagree with native UV")
    for name in names {
        let doc = try PackageReader().read(at: dir.appending(path: name + ".macpoly")).snapshot
        guard !doc.isReadOnly, let mesh = doc.meshes.values.first, let mat = doc.materials.values.first,
              doc.objects.count == 7, doc.calibratedLighting, doc.realisticSurfaces,
              doc.images.values.allSatisfy({ !$0.isMissingOrCorrupt && !$0.encodedBytes.isEmpty })
        else { throw ExchangeError.invalidInput("Incomplete package \(name)") }
        try check(test.objects == doc.objects && test.environment == doc.environment &&
                  test.renderSettings == doc.renderSettings && test.meshes[mesh.meshID]?.contentHashHex == mesh.contentHashHex,
                  "Geometry or rig drift in \(name)")
        if scan {
            try check(mesh.vertexCount == 8844 && mesh.faceCount == 8845 && mesh.cornerCount == 35374 &&
                      abs(mesh.bounds.max.y - 0.11604) < 0.00001, "Unexpected scale or topology")
        }
        if name == "Clay" { try check(doc.images.isEmpty && mat.baseColorTexture == nil, "Clay needs no images") }
        if name == "Checker" {
            try check(mat.baseColorTexture.flatMap { doc.images[$0.imageID]?.width } == 512, "Missing grid")
        }
        let bytes = doc.images.values.reduce(0) { $0 + $1.width * $1.height * 4 }
        print(name, mesh.vertexCount, "vertices", mesh.faceCount, "faces", bytes, "texture bytes")
        if name.hasPrefix("Head") {
            let side = name == "Head-2048" ? 2048 : 4096
            try check(mat.normalTexture.flatMap { doc.images[$0.imageID]?.name } == "Normal from height" &&
                      mat.baseColorTexture.flatMap { doc.images[$0.imageID]?.name } == "Lambertian" &&
                      doc.images.count == 2 && doc.images.values.allSatisfy { $0.width == side && $0.height == side },
                      "Map binding or size changed")
        }
    }
}
