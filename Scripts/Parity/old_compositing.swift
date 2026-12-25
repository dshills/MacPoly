// Makes Fixtures/Compositing with the program as it was before the compositing canvas (ffb37d91), so that a test can hold today's program against it.
// Each project holds one kind of graph that the old "Linear compositor" window could save. Each picture is what that window showed for it.
// Build it against the products of that older version, never against the present one:
//   swiftc -parse-as-library -I $P -I $P/include -L $P -lPolyStorage -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ Scripts/Parity/old_compositing.swift -o old
//   ./old Fixtures/Compositing
import Foundation
import PolyCore
import PolyMetal
import PolyStorage
import simd

let size = 48, height = 27

func film(_ seed: Int) -> LinearFilm {
    var film = LinearFilm(width: size, height: height, metadata: ["macpoly/workingSpace": "Linear Rec.709", "macpoly/alpha": "premultiplied"])
    func plane(_ name: String, _ value: (Float, Float) -> Float) {
        film.channels["ViewLayer." + name] = .float((0..<size * height).map { value((Float($0 % size) + 0.5) / Float(size), (Float($0 / size) + 0.5) / Float(height)) })
    }
    let turn = Float(seed)
    // A bright ball with a soft edge in front of nothing.
    func cover(_ x: Float, _ y: Float) -> Float { min(1, max(0, (0.42 - hypot(x - 0.4 - turn * 0.15, (y - 0.5) * 0.6)) * 12)) }
    plane("Combined.R") { x, y in cover(x, y) * (0.2 + x * (1 + turn)) }
    plane("Combined.G") { x, y in cover(x, y) * (0.1 + y * 0.7) }
    plane("Combined.B") { x, y in cover(x, y) * (0.9 - x * 0.5 + turn * 0.2) }
    plane("Combined.A") { x, y in cover(x, y) }
    plane("Depth.Z") { x, y in 4 + turn + sin(x * 9) * 1.5 }
    plane("Normal.X") { x, _ in x * 2 - 1 }
    plane("Normal.Y") { _, y in 1 - y * 2 }
    plane("Normal.Z") { x, y in max(0, 1 - hypot(x * 2 - 1, y * 2 - 1)) }
    plane("Albedo.R") { x, _ in x > 0.5 ? 0.8 : 0.3 }
    plane("Albedo.G") { _, y in y > 0.5 ? 0.6 : 0.2 }
    plane("Albedo.B") { _, _ in 0.4 }
    film.channels["ViewLayer.ObjectID.ID"] = .uint((0..<size * height).map { $0 % size < size / 2 ? 7 : 1 })
    return film
}

@main enum Make {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let a = film(0), b = film(1)
        try CompositeIO.write(a, to: folder.appendingPathComponent("SceneA.exr"))
        try CompositeIO.write(b, to: folder.appendingPathComponent("SceneB.exr"))
        var plate = LinearFilm(width: size, height: height)
        for (channel, value) in [("R", 0.12), ("G", 0.25), ("B", 0.5), ("A", 1.0)] {
            plate.channels["ViewLayer.Combined." + channel] = .float((0..<size * height).map { i in channel == "A" ? 1 : Float(value) * (0.4 + Float(i / size) / Float(height)) })
        }
        try CompositeIO.write(plate, to: folder.appendingPathComponent("Plate.png"))

        let canvas = CompositeCanvas(width: size, height: height)
        func own() -> CompositeGraph {
            let source = CompositeNode(.input(.init("SceneA")), name: "Hero"), number = CompositeNode(.input(.init("SceneA", pass: "ObjectID", socket: .id)), name: "Numbers")
            let matte = CompositeNode(.matte(id: 7), name: "Left half"), cut = CompositeNode(.mask, name: "Cut")
            let ellipse = CompositeNode(.ellipse(center: [20, 12], radii: [18, 11], feather: 0.4, velocity: [1.5, 0]), name: "Drifting")
            let cut2 = CompositeNode(.mask, name: "Cut again")
            let group = CompositeNode(.group(name: "Finish", operations: [.exposure(stops: 0.5), .grade(gain: [1.1, 1, 0.8], offset: [0.01, 0, 0], saturation: 1.2), .blur(radius: 1, edge: .clamp)]), name: "Finish")
            let glare = CompositeNode(.glare(radius: 6, threshold: 0.8, intensity: 0.4), name: "Glare")
            let plate = CompositeNode(.input(.init("Plate")), name: "Plate"), mix = CompositeNode(.over, name: "Over the plate")
            return CompositeGraph(canvas: canvas, nodes: [source, number, matte, cut, ellipse, cut2, group, glare, plate, mix],
                links: [source.link(to: cut), number.link(to: matte, port: "ID"), matte.link(to: cut, port: "Mask"), cut.link(to: cut2), ellipse.link(to: cut2, port: "Mask"), cut2.link(to: group),
                        group.link(to: glare), glare.link(to: mix, port: "Front"), plate.link(to: mix, port: "Back")],
                outputs: [.init("Beauty", node: mix.id, format: .exr), .init("Preview", node: glare.id, format: .png)])
        }
        let graphs: [(String, CompositeGraph, [String: String])] = [
            ("TwoScenes", .shot(canvas: canvas), ["SceneA": "SceneA.exr", "SceneB": "SceneB.exr", "Plate": "Plate.png"]),
            ("DenoiseImage", .denoising(canvas: canvas), ["Render": "SceneA.exr"]),
            ("DenoisePasses", .denoising(canvas: canvas, guidance: .both), ["Render": "SceneA.exr"]),
            ("StudioGrade", .legacy(.studioDefault, canvas: canvas), ["Image": "Plate.png"]),
            ("OwnGraph", own(), ["SceneA": "SceneA.exr", "Plate": "Plate.png"])]
        for (name, graph, files) in graphs {
            var project = DocumentSnapshot.makeDefault()
            project.name = name
            project.compositeGraph = graph
            // The scene is brighter than the files, to show that it does not touch them.
            project.environment.exposureStops = 1
            let package = folder.appendingPathComponent(name + ".macpoly")
            try? FileManager.default.removeItem(at: package)
            _ = try PackageWriter().write(snapshot: project, to: package)
            var inputs: [CompositeInput: LinearFilm] = [:]
            for (source, file) in files { inputs[CompositeInput(source)] = try CompositeIO.read(from: folder.appendingPathComponent(file)) }
            // The processor without Metal gives the same bytes on every Mac.
            let made = try CompositeProcessor().render(graph: graph, frame: 2, inputs: inputs)
            for output in graph.outputs where output.name != "Beauty" || graph.outputs[0].node != graph.outputs.last?.node {
                try CompositeIO.png(made[output.name]!).write(to: folder.appendingPathComponent("\(name)-\(output.name).png"))
            }
        }
    }
}
