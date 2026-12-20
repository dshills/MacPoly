import Foundation
import PolyCore
import PolyMetal

private struct Failure: Error { let reason: String }

@main struct FilmProbe {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { throw Failure(reason: "Expected write/read and output directory") }
        let folder = URL(fileURLWithPath: args[2], isDirectory: true)
        func url(_ name: String) -> URL { folder.appendingPathComponent(name) }
        let scene = url("layers.exr")
        let width = 61, height = 37
        let config = try FilmColorConfiguration.load(from: url("display.json"))
        let mattes = FilmMatteManifest(objects: [0xfedcba98: "Cube", 0xffffffff: "Plane"], materials: [21: "Rust"])
        if args[1] == "read" {
            let native = try EXRFilmReader.read(from: scene)
            for file in ["foreign-zip.exr", "foreign-zips.exr", "foreign-none.exr"] {
                let film = try EXRFilmReader.read(from: url(file))
                guard film.channels == native.channels, film.width == width, film.height == height,
                      film.metadata["macpoly/ocioConfigSHA256"] == config.configDigest else {
                    throw Failure(reason: "Mismatch in \(file)")
                }
                let crop = try EXRFilmReader.read(from: url(file), channels: ["Front.ObjectID.ID"],
                    region: .init(x: 46, y: 27, width: 15, height: 10))
                guard case .uint(let ids) = crop.channels["Front.ObjectID.ID"],
                      case .uint(let allIDs) = native.channels["Front.ObjectID.ID"], crop.channels.count == 1 else {
                    throw Failure(reason: "Expected exactly one integer ID channel")
                }
                for y in 0..<10 {
                    for x in 0..<15 where ids[x+y*15] != allIDs[46+x+(27+y)*width] {
                        throw Failure(reason: "Incorrect crop")
                    }
                }
            }
            print("Native crop and full-frame reads agree with all three independent files")
            return
        }
        let writer = try EXRFilmWriter(url: scene, width: width, height: height, metadata: config.metadata)
        for y in stride(from: 0, to: height, by: 13) {
            for x in stride(from: 0, to: width, by: 17) {
                let w = min(17, width-x), h = min(13, height-y)
                var beauty = [SIMD4<Float>](), albedo = beauty, normal = beauty, object = beauty, material = beauty
                var direct = beauty, indirect = beauty, position = beauty, motion = beauty
                var depth = [Float]()
                for row in y..<(y+h) {
                    for col in x..<(x+w) {
                        let i = row*width + col
                        let u = Float(col) / 64, v = Float(row) / 64
                        let alpha = Float(i % 5) / 4
                        let d = SIMD4<Float>(u-0.5, v, 8*u, 0) * alpha
                        let b = SIMD4<Float>(v * 0.25, 0.125, -0.5, 1) * alpha
                        beauty.append(d + b)
                        direct.append(d)
                        indirect.append(b)
                        position.append(SIMD4(u, v, 12-u, 1))
                        motion.append(SIMD4(2*u, -v, -u, 2*v))
                        normal.append(SIMD4(-0.5, 0, 0.8660254, 1))
                        albedo.append(SIMD4(0.18,u,v,1))
                        let id: UInt32 = i % 3 == 0 ? 0 : i % 3 == 1 ? 0xfedcba98 : 0xffffffff
                        object.append(SIMD4(Float(bitPattern: id), 0, 0, 0))
                        material.append(SIMD4(Float(bitPattern: 21), 0, 0, 0))
                        depth.append(1000+Float(i)/128)
                    }
                }
                let tile = PathTraceTile(x: x, y: y, width: w, height: h, beauty: beauty, albedo: albedo,
                    normal: normal, depth: depth, rgba8: [], passes: [
                        "Direct": direct, "Indirect": indirect, "ObjectID": object,
                        "MaterialID": material, "Position": position, "Vector": motion])
                var film = tile.film(layer: "Front", mattes: mattes)
                for (j, component) in "RGBA".enumerated() {
                    film.channels["Back.Combined." + String(component)] = .half(beauty.map { Float16($0[j]) })
                }
                try writer.append(x: x, y: y, tile: film)
            }
        }
        try writer.finish()
        let data = try Data(contentsOf: url("patches.json"))
        let rgb = try JSONDecoder().decode([[Float]].self, from: data)
        let values = rgb.map { patch in
            let result = config.displayRGB(SIMD3(patch[0],patch[1],patch[2]))
            return [result.x,result.y,result.z]
        }
        try JSONEncoder().encode(values).write(to: url("display-values.json"))
    }
}
