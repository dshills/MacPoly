import CryptoKit
import Metal
@testable import PolyCore
@testable import PolyMetal
import XCTest
import simd

/// Graphs from before the compositing canvas come out bit for bit as they did. The digests were made with the program as it was at commit 4fd13e31.
final class CompositeBaselineTests: XCTestCase {
    private static let reference = [
        "over": "309fede84d88df7a", "depth": "521bab6a9e724c4e", "mix": "31cd5571fa166409", "mask": "61a948f84148a6aa", "exposure": "bc53007c36ce001a",
        "grade": "ebcfb482c0a087ec", "key": "534825b4988a162b", "despill": "4c1c43625bd070f5", "blur": "bd17a1b58aee4409", "blurT": "64fed79e5d679e30",
        "glare": "5343963aeadeba5a", "defocus": "c9d728f7898d23cb", "vector": "c89d69c1e08ab43a", "transform": "e6a19c54cfc5e52c", "track": "356dd1c7964ed09e",
        "distortion": "f3415b2ab2c9eab3", "denoise": "337e8224edf6e5f5", "group": "22026fa97b6a03e1", "solid": "14b637f5b0d13a0d", "maskEllipse": "81db280c5af532fd",
        "maskAlpha": "43b542e3b4e70ef6", "straightChain": "3055d7229253fe5a", "classic": "bedf0e5b09b8200f", "wide": "652f344b44215e9e"]
    /// Metal results depend on the graphics processor, so these hold only for the one they were made on.
    private static let metalDevice = "Apple M4 Pro"
    private static let metal = [
        "over": "309fede84d88df7a", "depth": "521bab6a9e724c4e", "mix": "64671aae2f4fcb50", "mask": "61a948f84148a6aa", "exposure": "bc53007c36ce001a",
        "grade": "3d862df4da9428f3", "key": "d2ab3ce44d876a5e", "despill": "d02802b380a7aa74", "blur": "57c03ce0f779f13d", "blurT": "606c737425d145ad",
        "glare": "efde9cfa12f81066", "defocus": "c9d728f7898d23cb", "vector": "1fad83bd243e927b", "transform": "667e5e74461f3b0a", "track": "356dd1c7964ed09e",
        "distortion": "e24577447cb6c320", "denoise": "dff8b9470cda43a9", "group": "22026fa97b6a03e1", "solid": "14b637f5b0d13a0d", "maskEllipse": "3d47f3d1ad4ac227",
        "maskAlpha": "43b542e3b4e70ef6", "straightChain": "c8884925763e1417", "classic": "bedf0e5b09b8200f", "wide": "4233009a31040d9c"]

    func testOlderGraphsComeOutBitForBit() throws {
        let made = try digests(CompositeCPUKernel())
        XCTAssertEqual(made.count, 24)
        for (name, digest) in made { XCTAssertEqual(digest, Self.reference[name], name) }
    }

    func testOlderGraphsComeOutBitForBitOnMetal() throws {
        let device = MTLCreateSystemDefaultDevice()?.name ?? "none"
        try XCTSkipUnless(device == Self.metalDevice, "The digests belong to \(Self.metalDevice), not to \(device).")
        for (name, digest) in try digests(MetalCompositeKernel()) { XCTAssertEqual(digest, Self.metal[name], name) }
    }

    private func digests(_ kernel: any CompositeKernel) throws -> [String: String] {
        let w = 97, h = 61, canvas = CompositeCanvas(width: w, height: h)
        var seed: UInt64 = 88172645463325252
        func random() -> Float { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Float(seed % 65536) / 65536 }
        func film() -> LinearFilm {
            var f = LinearFilm(width: w, height: h, metadata: [:])
            for c in ["Combined.R", "Combined.G", "Combined.B", "Combined.A", "Depth.Z", "Normal.X", "Normal.Y", "Normal.Z", "Albedo.R", "Albedo.G", "Albedo.B", "Vector.X", "Vector.Y", "Vector.Z", "Vector.W"] {
                f.channels["ViewLayer." + c] = .float((0..<(w * h)).map { i in
                    let r = random()
                    if c == "Combined.A" { return i % 7 == 0 ? 0.5 : 1 }
                    if c.hasPrefix("Depth") { return r * 20 }
                    if c.hasPrefix("Vector") { return r * 6 - 3 }
                    if c.hasPrefix("Normal") { return r * 2 - 1 }
                    return i % 41 == 0 ? r * 9 : r
                })
            }
            return f
        }
        let inputs = [CompositeInput("A"): film(), CompositeInput("B"): film()]
        let id = { (n: Int) in NodeID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
        let operations: [(String, CompositeOperation)] = [
            ("over", .over), ("depth", .depthCombine), ("mix", .mix(factor: 0.3)), ("mask", .mask), ("invert", .invert), ("exposure", .exposure(stops: 0.7)), ("grade", .grade(gain: [1.2, 0.9, 1], offset: [0.01, 0, 0.02], saturation: 1.3)),
            ("key", .key(color: [0.1, 0.9, 0.1], tolerance: 0.3, softness: 0.2)), ("despill", .despill(strength: 0.6)), ("blur", .blur(radius: 6, edge: .clamp)), ("blurT", .blur(radius: 12, edge: .transparent)),
            ("glare", .glare(radius: 9, threshold: 0.8, intensity: 0.4)), ("defocus", .defocus(focus: 5, aperture: 3, radius: 6)), ("vector", .vectorBlur(samples: 8, shutter: 0.5, radius: 8)),
            ("transform", .transform(translation: [3.5, -2], rotation: 0.3, scale: 1.2, edge: .transparent)), ("track", .track(origin: [1, 2], velocity: [0.5, 0.25])), ("distortion", .distortion(radial: 0.2)),
            ("unpre", .unpremultiply), ("pre", .premultiply), ("straight", .straightGrade(gain: [1.1, 1, 0.8], offset: .zero)), ("alpha", .alpha), ("denoise", .denoise(radius: 2, strength: 0.8, guidance: .both)),
            ("group", .group(name: "G", operations: [.exposure(stops: 1), .blur(radius: 3, edge: .transparent)])), ("solid", .solid([0.2, 0.4, 0.6, 0.5])), ("ellipse", .ellipse(center: [40, 30], radii: [20, 12], feather: 0.3, velocity: [1, 0]))]
        let ref = { (source: String, pass: String, socket: CompositeSocket) in CompositeOperation.input(.init(source, pass: pass, socket: socket)) }
        let color = ref("A", "Combined", .color)
        /// Operations one after the other. Each reads the results named by number.
        let chains: [(String, [(CompositeOperation, [Int])])] = [
            ("maskEllipse", [(color, []), (.ellipse(center: [40, 30], radii: [20, 12], feather: 0.3, velocity: [1, 0]), []), (.invert, [1]), (.mask, [0, 2])]),
            ("maskAlpha", [(color, []), (.alpha, [0]), (.mask, [0, 1])]),
            ("straightChain", [(color, []), (.unpremultiply, [0]), (.straightGrade(gain: [1.1, 1, 0.8], offset: [0.01, 0, 0]), [1]), (.premultiply, [2])]),
            ("classic", [(color, []), (.toDisplay8, [0]), (.legacyGrade(.studioDefault), [1]), (.fromDisplay8, [2])]),
            ("wide", [(color, []), (.blur(radius: 40, edge: .clamp), [0]), (.glare(radius: 30, threshold: 0.5, intensity: 1), [1])])]
        typealias Case = (String, [(CompositeOperation, [Int])])
        var cases = operations.filter { !["invert", "unpre", "pre", "straight", "alpha", "ellipse"].contains($0.0) }.map { item -> Case in
            let ports = item.1.ports
            let sources = ports.enumerated().map { k, port -> (CompositeOperation, [Int]) in
                let pass: String = switch port.socket { case .depth: "Depth"; case .normal: "Normal"; case .albedo: "Albedo"; case .motion: "Vector"; case .mask: "Depth"; default: "Combined" }
                return (ref(k % 2 == 0 ? "A" : "B", pass, port.socket), [])
            }
            return (item.0, sources + [(item.1, Array(ports.indices))])
        }
        cases += chains
        let processor = CompositeProcessor(kernel: kernel)
        var made = [String: String]()
        for (name, steps) in cases {
            let nodes = steps.enumerated().map { CompositeNode($1.0, id: id($0 + 1)) }
            var links = [NodeLink]()
            for (n, step) in steps.enumerated() {
                for (port, from) in zip(step.0.ports, step.1) { links.append(NodeLink(fromNodeID: id(from + 1), fromSocket: "Result", toNodeID: id(n + 1), toSocket: port.name)) }
            }
            let graph = CompositeGraph(canvas: canvas, nodes: nodes, links: links, outputs: [.init("Image", node: id(steps.count))])
            XCTAssertFalse(graph.needsResolving, name)
            XCTAssertFalse(graph.usesCanvasFeatures, name)
            let out = try XCTUnwrap(processor.render(graph: graph, frame: 3, inputs: inputs, tileSize: 40)["Image"])
            var hash = SHA256()
            for key in out.channels.keys.sorted() { if case .float(let v)? = out.channels[key] { v.withUnsafeBytes { hash.update(bufferPointer: $0) } } }
            made[name] = hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        return made
    }
}
