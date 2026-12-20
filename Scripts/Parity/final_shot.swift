// P16 Final shot. Reopen Signal, re-track the plate and revise the finish and mix.
import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import PolyStorage
import simd

private let w = 960, h = 600, count = 96, hero = 78
private typealias Failure = SequenceError

private func graph(_ id: UInt32) -> CompositeGraph {
    let plate = CompositeNode(.input(.init("Orbit")))
    let beauty = CompositeNode(.input(.init("Orbiter")))
    let ids = CompositeNode(.input(.init("Orbiter", pass: "MaterialID", socket: .id)))
    let mask = CompositeNode(.matte(id: id), name: "Optics trim")
    let accent = CompositeNode(.grade(gain: [1.4, 0.95, 0.85], offset: [0.02, 0.04, 0], saturation: 1))
    let isolate = CompositeNode(.mask)
    let finish = CompositeNode(.over)
    let soften = CompositeNode(.blur(radius: 1, edge: .clamp))
    let resolve = CompositeNode(.mix(factor: 0.52), name: "Soften grain")
    let merge = CompositeNode(.over)
    let ink = CompositeNode(.input(.init("Arc", pass: "Drawing")))
    let print = CompositeNode(.over)
    return CompositeGraph(canvas: .init(width: w, height: h),
        nodes: [plate, beauty, ids, mask, accent, isolate, finish, soften, resolve, merge, ink, print],
        links: [ids.link(to: mask, port: "ID"), beauty.link(to: accent), accent.link(to: isolate),
            mask.link(to: isolate, port: "Mask"), isolate.link(to: finish, port: "Front"),
            beauty.link(to: finish, port: "Back"), finish.link(to: soften),
            finish.link(to: resolve, port: "A"), soften.link(to: resolve, port: "B"),
            resolve.link(to: merge, port: "Front"),
            plate.link(to: merge, port: "Back"), ink.link(to: print, port: "Front"),
            merge.link(to: print, port: "Back")],
        outputs: [.init("Print", node: print.id), .init("Insert", node: finish.id)])
}

private func mix(_ rate: RationalRate) -> SequenceTimeline {
    let frames = SequenceAsset("Frames/Print-{frame}.png", kind: .imageSequence, rate: rate)
    let bells = SequenceAsset("Chimes.wav", kind: .sound)
    let picture = SequenceEdit(name: "Contact", duration: count, strips: [
        .init("Printed frames", source: .asset(frames.id), start: 0, duration: count)])
    var score = SequenceStrip("Stereo journey", source: .asset(bells.id), start: 0, duration: count, channel: 2)
    score.fadeOut = 8
    score.curves["pan"] = [.init(0, -0.55), .init(48, 0.65), .init(72, 0), .init(95, 0)]
    score.curves["gain"] = [.init(0, 0.8), .init(48, 0.67), .init(72, 1), .init(95, 1)]
    let root = SequenceEdit(name: "Contact", duration: count, strips: [
        .init("Master", source: .nested(picture.id), start: 0, duration: count), score],
        markers: [.init(72, "Acquisition")])
    var timeline = SequenceTimeline(width: w, height: h, rate: rate, root: root, assets: [frames,bells], nested: [picture])
    timeline.timecodeStart = 86400
    return timeline
}

@main enum FinalShot {
    static func main() async throws {
        let args = CommandLine.arguments
        let source = URL(fileURLWithPath: args[1], isDirectory: true)
        let root = URL(fileURLWithPath: args[2], isDirectory: true)
        let pilot = args.count > 3 && args[3] == "--pilot"
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        func out(_ name: String) -> URL { root.appendingPathComponent(name) }
        try fm.createDirectory(at: out("Frames"), withIntermediateDirectories: false)
        var doc = try PackageReader().read(at: source.appendingPathComponent("Signal.macpoly")).snapshot
        guard var tracking = doc.tracking, let drawing = doc.drawing,
              let thermal = doc.materials.first(where: { $0.value.name == "Thermal cover" })?.key else {
            throw Failure("Use the P13 Signal project, including the original tracking and drawing.")
        }
        func plate(_ frame: Int) throws -> LinearFilm {
            try CompositeIO.read(from: source.appendingPathComponent(String(format: "Orbit-%04d.png", frame)))
        }
        if !pilot {
            for i in tracking.markers.indices { tracking.markers[i].samples.removeAll { $0.frame != 0 } }
            let first = try TrackingImage(film: plate(0))
            for frame in 1..<count {
                try autoreleasepool {
                    let image = try TrackingImage(film: plate(frame))
                    _ = try image.track(&tracking, template: first, reference: 0, frame: frame, radius: 5, search: 6)
                }
            }
            guard tracking == doc.tracking else { throw Failure("Recovered tracks differ from the saved plate solve.") }
        }
        let poses = try TrackingSolver.solve(tracking, frames: 0...(count-1))
        let errors = poses.flatMap(\.heldOutErrors).sorted()
        guard errors.count == 4*count, errors[errors.count/2] <= 0.5, errors[errors.count*95/100] <= 1.5 else {
            throw Failure("Held-out tracking observations exceeded the Q27 reprojection limits.")
        }
        try JSONEncoder().encode(poses).write(to: out("poses.json"))
        try fm.copyItem(at: source.appendingPathComponent("Chimes.wav"), to: out("Chimes.wav"))
        let timeline = mix(tracking.rate)
        guard let trim = doc.materials.keys.sorted().firstIndex(of: thermal) else {
            throw Failure("Missing thermal material.")
        }
        let graphPlan = graph(UInt32(trim + 1))
        doc.compositeGraph = graphPlan
        doc.sequenceTimeline = timeline
        _ = try PackageWriter().write(snapshot: doc, to: out("Contact.macpoly"))
        doc = try PackageReader().read(at: out("Contact.macpoly")).snapshot
        guard let composition = doc.compositeGraph, composition == graphPlan, doc.sequenceTimeline == timeline, doc.tracking == tracking, doc.drawing == drawing else {
            throw Failure("Finishing resources changed on disk.")
        }
        try composition.encoded().write(to: out("Contact.json"))
        try timeline.encoded().write(to: out("Contact.mpsequence"))
        print("Plate reprojection median/p95", errors[errors.count/2], errors[errors.count*95/100])
        let renderer = try MetalPathTracer()
        let evaluator = SceneEvaluator()
        let processor = try CompositeProcessor(kernel: MetalCompositeKernel())
        let settings = PathTracerSettings(samplesPerPixel: 48, maxBounces: 4, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: w, height: h, tileSize: w, transparentBackground: true,
                                     memoryLimitBytes: 512 << 20)
        let start = ProcessInfo.processInfo.systemUptime
        for frame in pilot ? [hero] : Array(0..<count) {
            try autoreleasepool {
                let packet = evaluator.evaluate(snapshot: doc, frame: frame, quality: .full,
                   cameraObjectID: doc.renderSettings.activeCameraID, aspectRatio: Double(w) / Double(h))
                guard simd_distance(packet.activeCamera.position, poses[frame].transform.translation) < 1e-5,
                      packet.materials.keys.sorted().firstIndex(of: thermal) == trim else {
                    throw Failure("Rendered camera or thermal trim no longer matches the solved scene.")
                }
                let sky = try plate(frame)
                let matte = try TrackingFilm.matte(tracking, frame: frame)
                let ink = try DrawingRenderer.render(drawing, frame: frame, matte: matte)
                let metrics = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { tile in
                    guard tile.width == w, tile.height == h else { throw Failure("Expected one full film tile.") }
                    let insert = tile.film()
                    let inputs: [CompositeInput: LinearFilm] = [.init("Orbit"): sky, .init("Orbiter"): insert, .init("Arc"): ink]
                    let films = try processor.render(graph: composition, frame: frame, inputs: inputs, tileSize: 256)
                    guard let image = films["Print"] else { throw Failure("Missing print output.") }
                    try CompositeIO.write(image, to: out(String(format: "Frames/Print-%04d.png", frame)))
                    if frame == hero {
                        let flat = try CompositeProcessor().render(graph: composition, frame: frame, inputs: inputs, tileSize: w)
                        guard let untiled = flat["Print"] else { throw Failure("Missing untiled reference.") }
                        let a = try SequenceMedia.pixels(image), b = try SequenceMedia.pixels(untiled)
                        let error = zip(a,b).reduce(Float.zero) { max($0, simd_abs($1.0 - $1.1).max()) }
                        guard error < 0.0001 else { throw Failure("Tiled and untiled output diverged.") }
                        print("Maximum tiled versus CPU error", error)
                        var proof = insert
                        for (layer, film) in [("Plate", sky), ("Mask", matte), ("Arc", ink), ("Print", image)] {
                            for (key, values) in film.channels where key.hasPrefix("ViewLayer.Combined.") {
                                proof.channels[layer + "." + key.dropFirst("ViewLayer.".count)] = values
                            }
                        }
                        try CompositeIO.write(proof, to: out("Reference.exr"))
                    }
                }
                if frame % 12 == 0 || pilot {
                    print("Frame", frame, "tracing ms", metrics.tracingMilliseconds, "compositor GPU tiles",
                          processor.statistics.gpuTiles, "elapsed", ProcessInfo.processInfo.systemUptime - start)
                }
            }
        }
        if pilot { return }
        let edit = try SequenceTimeline.load(out("Contact.mpsequence"))
        for (name, format) in [("Master", MovieOutputFormat.proRes422), ("Review", .mp4H264)] {
            let result = try await SequenceExporter.export(edit, root: root, directory: out(name), format: format)
            print(name, result.frames, result.samples, result.elapsed)
        }
    }
}
