import CoreGraphics
import ImageIO
import PolyCore
import PolyMetal
import XCTest

@MainActor private final class OldHost: CompositeHost {
    var scene: DocumentSnapshot
    private(set) var stored = 0
    private(set) var errors: [String] = []
    var engine = RenderEngineKind.pathTracer
    init(_ graph: CompositeGraph?) {
        scene = .makeDefault()
        // Bright on purpose. Files must not get brighter with it.
        scene.environment.exposureStops = 1
        scene.compositeGraph = graph
    }
    var compositeGraph: CompositeGraph? { scene.compositeGraph }
    /// The old pictures are of frame 2, where the drifting ellipse has moved.
    var compositeShot: CompositeShot? { CompositeShot(snapshot: scene, tick: TimeClock.frameToTicks(frame: 2, fps: 24), width: 48, height: 27, engine: engine) }
    func store(_ graph: CompositeGraph?) -> Bool { stored += 1; scene.compositeGraph = graph; return true }
    func reportTransientError(_ message: String) { errors.append(message) }
    func personMayEdit() -> Bool { true }
}

/// Everything that the two older compositing windows could do, on the canvas. Fixtures/Compositing holds projects and pictures
/// that the older program made, see Scripts/Parity/old_compositing.swift.
@MainActor final class CompositeOldWindowTests: XCTestCase {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Compositing")
    private var sessions: [CompositeSession] = []

    override func tearDown() async throws { for session in sessions { session.close() }; sessions = [] }

    private func open(_ graph: CompositeGraph?, usesMetal: Bool = true) -> (CompositeSession, OldHost, FixtureFilms) {
        let host = OldHost(graph), films = FixtureFilms(), session = CompositeSession(films: films, usesMetal: usesMetal)
        session.host = host
        session.rest = .milliseconds(20)
        sessions.append(session)
        hosts.append(host)
        session.open()
        return (session, host, films)
    }
    private var hosts: [OldHost] = []

    private func oldGraph(_ name: String) throws -> CompositeGraph {
        let scene = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.fixtures.appendingPathComponent("\(name).macpoly/scene.json"))) as? [String: Any])
        func search(_ value: Any) -> Any? {
            guard let object = value as? [String: Any] else { return nil }
            return object["compositeGraph"] ?? object.values.lazy.compactMap(search).first
        }
        return try JSONDecoder().decode(CompositeGraph.self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(search(scene))))
    }

    private func file(_ name: String) throws -> CompositeFile { try .load(from: Self.fixtures.appendingPathComponent(name)) }

    private func wait(_ session: CompositeSession, _ what: String, _ isReady: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(90)
        while !isReady() {
            guard ContinuousClock.now < limit else { throw CompositeError("Waited too long for \(what). Problem: \(session.problem?.message ?? "none")") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    private func settled(_ session: CompositeSession) async throws { try await wait(session, "the full picture") { !session.isWorking } }

    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }
    private func expect(_ picture: CompositeMade?, looksLike name: String) throws {
        let old = try XCTUnwrap(CGImageSourceCreateWithURL(Self.fixtures.appendingPathComponent(name) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let now = try XCTUnwrap(picture).image
        XCTAssertEqual([now.width, now.height], [old.width, old.height], name)
        // Finished pictures now hide the steps of 8 bits, which moves a value by one step at most.
        XCTAssertLessThanOrEqual(zip(try rgba(now), try rgba(old)).map { abs(Int($0) - Int($1)) }.max() ?? .max, 1, "\(name) looks different on the canvas.")
    }

    // MARK: - Old projects

    func testEveryKindOfOldProjectShowsTheSamePictureOnTheCanvas() async throws {
        for (name, files, picture) in [("TwoScenes", ["SceneA": "SceneA.exr", "SceneB": "SceneB.exr", "Plate": "Plate.png"], "TwoScenes-Preview.png"),
                                       ("StudioGrade", ["Image": "Plate.png"], "StudioGrade-Result.png")] {
            let graph = try oldGraph(name), (session, host, films) = open(graph)
            try await settled(session)
            // It says what is missing, on every card that needs it.
            let missing = graph.nodes.compactMap { session.missingFile(of: $0, in: graph)?.source }
            XCTAssertEqual(Set(missing), Set(files.keys), name)
            XCTAssertTrue(session.problem?.message.contains("missing") == true, name)
            for (source, path) in files.sorted(by: { $0.key < $1.key }) {
                let card = try XCTUnwrap(session.graph?.nodes.first { $0.operation.sourceName == source })
                XCTAssertTrue(session.use(try file(path), on: card.id))
            }
            try await settled(session)
            XCTAssertNil(session.problem, name)
            XCTAssertEqual(session.graph?.displayTone, .file, name)
            try expect(session.picture, looksLike: picture)
            XCTAssertEqual(host.scene.compositeGraph, graph, "Choosing files does not change \(name).")
            XCTAssertTrue(films.requests.isEmpty, "\(name) needs no render.")
            XCTAssertEqual(host.errors, [])
        }
    }

    func testOldDenoisingReadsTheShotUntilAFileIsChosenForAllItsCards() async throws {
        for (name, picture) in [("DenoiseImage", "DenoiseImage-Preview.png"), ("DenoisePasses", "DenoisePasses-Preview.png")] {
            let graph = try oldGraph(name), (session, host, films) = open(graph)
            XCTAssertEqual(graph.displayTone, .scene)
            try await settled(session)
            XCTAssertFalse(films.requests.isEmpty)
            XCTAssertTrue(session.use(try file("SceneA.exr"), on: graph.nodes[0].id, everywhere: true))
            try await settled(session)
            XCTAssertNil(session.problem, name)
            XCTAssertEqual(Set(session.graph?.nodes.compactMap(\.operation.sourceName) ?? []), ["SceneA"])
            XCTAssertEqual(session.graph?.displayTone, .file)
            try expect(session.picture, looksLike: picture)
            // One step takes it back.
            XCTAssertEqual(host.stored, 1)
        }
    }

    func testAnOldGraphOfItsOwnShowsEveryOutput() async throws {
        let graph = try oldGraph("OwnGraph"), (session, _, _) = open(graph)
        for (source, path) in ["SceneA": "SceneA.exr", "Plate": "Plate.png"] {
            session.use(try file(path), on: try XCTUnwrap(graph.nodes.first { $0.operation.sourceName == source }).id)
        }
        try await settled(session)
        XCTAssertNil(session.problem)
        try expect(session.picture, looksLike: "OwnGraph-Beauty.png")
        session.show(graph.outputs[1].node)
        try await settled(session)
        XCTAssertNil(session.problem)
        try expect(session.picture, looksLike: "OwnGraph-Preview.png")
    }

    func testCardsThatDoNotNeedTheMissingFileGoOnWorking() async throws {
        let graph = try oldGraph("TwoScenes"), (session, _, _) = open(graph, usesMetal: false)
        let plate = try XCTUnwrap(graph.nodes.first { $0.name == "Plate" }), hero = try XCTUnwrap(graph.nodes.first { $0.name == "Scene A" })
        session.use(try file("Plate.png"), on: plate.id)
        try await wait(session, "the plate's card") { session.pictures[plate.id] != nil }
        XCTAssertNil(session.pictures[hero.id])
        XCTAssertNotNil(session.problem)
        session.show(plate.id)
        try await settled(session)
        XCTAssertNil(session.problem, "The plate can be shown.")
    }

    // MARK: - Color

    func testTheColorChoiceFollowsWhatTheGraphReadsAndCanBeChanged() async throws {
        let (session, host, _) = open(nil)
        session.start(.denoise)
        XCTAssertEqual(session.graph?.displayTone, .scene)
        session.use(try file("SceneA.exr"), on: try XCTUnwrap(session.graph).nodes[0].id, everywhere: true)
        XCTAssertEqual(session.graph?.displayTone, .file)
        try await settled(session)
        let plain = try rgba(XCTUnwrap(session.picture).image)
        // A render that the picture does not use has no say.
        XCTAssertTrue(session.edit { graph in
            try graph.add(.input(.init("Spare")))
            graph.sources = (graph.sources ?? [:]).merging(["Spare": .shot]) { $1 }
        })
        XCTAssertEqual(session.graph?.displayTone, .file)
        XCTAssertTrue(session.edit { $0.tone = .scene })
        try await settled(session)
        XCTAssertNotEqual(try rgba(XCTUnwrap(session.picture).image), plain)
        XCTAssertEqual(try JSONDecoder().decode(CompositeGraph.self, from: XCTUnwrap(host.scene.compositeGraph).encoded()).tone, .scene)
        let layout = CompositeCardLayout(outputs: ["Render"], picture: true)
        XCTAssertTrue(layout.rows.contains { if case .tone = $0.content { true } else { false } }, "The rule is on the card.")
    }

    // MARK: - Files with parts

    func testAFileOffersItsParts() async throws {
        let scene = try file("SceneA.exr")
        XCTAssertEqual(Set(scene.parts.map(\.socket)), [.color, .albedo, .normal, .depth, .id])
        XCTAssertEqual(scene.parts.first?.title, "Picture")
        XCTAssertEqual(scene.parts.first { $0.socket == .depth }?.title, "Distance")
        XCTAssertEqual(try file("Plate.png").parts.map(\.pass), ["Combined"])

        let (session, _, _) = open(nil, usesMetal: false)
        session.begin()
        let card = try XCTUnwrap(session.graph).nodes[0].id
        session.use(scene, on: card)
        for part in scene.parts {
            session.read(part, on: card)
            try await settled(session)
            XCTAssertNil(session.problem, part.title)
        }
        XCTAssertThrowsError(try CompositeFile(name: "Empty.exr", film: LinearFilm(width: 4, height: 4)))
        XCTAssertThrowsError(try CompositeFile.load(from: Self.fixtures.appendingPathComponent("Nothing.exr")))
    }

    func testFilesFromElsewhereAreReadUnderTheirOwnNames() throws {
        var film = LinearFilm(width: 2, height: 1)
        for name in ["R", "G", "B", "Z", "fg.crypto00.R", "fg.crypto00.G", "fg.crypto00.B", "fg.crypto00.A", "fg.speed.X", "fg.speed.Y", "fg.matte.R"] { film.channels[name] = .float([1, 2]) }
        let file = try CompositeFile(name: "Other.exr", film: film)
        XCTAssertEqual(file.parts.first.map { [$0.layer, $0.pass, $0.socket.rawValue] }, ["", "", "color"])
        XCTAssertEqual(Set(file.parts.map(\.socket)), [.color, .depth, .crypto, .motion, .mask])
        XCTAssertEqual(file.adapted(.init("Other")), .init("Other", layer: "", pass: ""))
        XCTAssertEqual(file.adapted(.init("Other", pass: "Depth", socket: .depth)), .init("Other", layer: "", pass: "", socket: .depth))
        guard case .float(let depth)? = file.film(for: .init(width: 2, height: 3)).channels["Z"] else { return XCTFail("The distance is gone.") }
        XCTAssertEqual(depth[2...3], [1, 2])
        XCTAssertGreaterThan(depth[0], 1e9)
    }

    func testAFileOfAnotherSizeFitsInTheMiddle() throws {
        var film = LinearFilm(width: 4, height: 4)
        for name in ["R", "G", "B", "A"] { film.channels["ViewLayer.Combined.\(name)"] = .float([Float](repeating: 1, count: 16)) }
        film.channels["ViewLayer.Depth.Z"] = .float([Float](repeating: 3, count: 16))
        film.channels["ViewLayer.ObjectID.ID"] = .uint([UInt32](repeating: 9, count: 16))
        film.channels["ViewLayer.Vector.X"] = .float([Float](repeating: 4, count: 16))
        film.channels["ViewLayer.Vector.Y"] = .float([Float](repeating: 4, count: 16))
        let file = try CompositeFile(name: "Square.exr", film: film), wide = file.film(for: .init(width: 8, height: 2))
        XCTAssertEqual([wide.width, wide.height], [8, 2])
        let row: [Float] = [0, 0, 0, 1, 1, 0, 0, 0]
        guard case .float(let alpha)? = wide.channels["ViewLayer.Combined.A"], case .float(let depth)? = wide.channels["ViewLayer.Depth.Z"],
              case .uint(let ids)? = wide.channels["ViewLayer.ObjectID.ID"], case .float(let speed)? = wide.channels["ViewLayer.Vector.X"] else { return XCTFail("Channels are gone.") }
        XCTAssertEqual(alpha, row + row)
        XCTAssertEqual(ids, (row + row).map { $0 == 1 ? 9 : 0 })
        XCTAssertEqual(depth[3], 3)
        XCTAssertGreaterThan(depth[0], 1e9, "Around the picture is nothing, which must not be close.")
        XCTAssertEqual(speed[3], 2, "Half the size, half the pixels moved.")
        XCTAssertEqual(file.film(for: .init(width: 4, height: 4)).channels.keys.sorted(), film.channels.keys.sorted())
    }

    // MARK: - Looking, saving, starting

    func testPartsOfThePlainShotShowWithoutTouchingTheCards() async throws {
        let (session, host, _) = open(nil, usesMetal: false)
        session.use(.cinema, objects: [])
        try await settled(session)
        let graph = session.graph, stored = host.stored
        var seen = Set<[UInt8]>([try rgba(XCTUnwrap(session.picture).image)])
        for part in CompositePeek.allCases {
            session.show(part)
            XCTAssertEqual(session.peek, part)
            try await settled(session)
            XCTAssertNil(session.problem, part.title)
            seen.insert(try rgba(XCTUnwrap(session.picture).image))
        }
        XCTAssertEqual(seen.count, 4, "Every choice shows something else.")
        XCTAssertEqual(session.graph, graph)
        XCTAssertEqual(host.stored, stored)
        session.show(nil)
        XCTAssertNil(session.peek)
        XCTAssertEqual(CompositePeek.allCases.map(\.title), ["Colors Only", "Surface Direction", "Depth"])
    }

    func testTheShownPictureIsSavedAsPNGAndEXR() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (session, _, _) = open(nil)
        session.use(.studio, objects: [])
        try await settled(session)
        let png = folder.appendingPathComponent("Shown.png"), exr = folder.appendingPathComponent("Shown.exr"), far = folder.appendingPathComponent("Depth.exr")
        try await session.save(to: png)
        let saved = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(try rgba(saved), try rgba(XCTUnwrap(session.picture).image))
        try await session.save(to: exr)
        let film = try CompositeIO.read(from: exr)
        XCTAssertEqual([film.width, film.height], [48, 27])
        XCTAssertEqual(Set(film.channels.keys), Set(["R", "G", "B", "A"].map { "ViewLayer.Combined.\($0)" }))
        session.show(.depth)
        try await settled(session)
        try await session.save(to: far)
        XCTAssertEqual(try CompositeIO.read(from: far).channels.keys.sorted(), ["ViewLayer.Depth.Z"])
        XCTAssertFalse(session.isSaving)
    }

    func testEveryStartIsAnOrdinaryGraph() async throws {
        let (session, host, _) = open(nil, usesMetal: false)
        for start in CompositeStart.allCases {
            session.start(start)
            let graph = try XCTUnwrap(host.scene.compositeGraph, start.title)
            try graph.validateStructure()
            XCTAssertEqual(graph.isActive, start == .twoScenes ? nil : true)
            XCTAssertEqual(graph.layout?.count, graph.nodes.count)
            try await settled(session)
            XCTAssertEqual(session.problem == nil, start != .twoScenes, start.title)
        }
        XCTAssertEqual(host.stored, 3)
    }

    func testGraphsGoOutAndComeBack() throws {
        let (session, host, _) = open(nil, usesMetal: false)
        session.use(.noir, objects: [])
        let graph = try XCTUnwrap(session.graph), data = try graph.encoded()
        session.remove()
        try session.load(graph: data)
        XCTAssertEqual(host.scene.compositeGraph?.nodes, graph.nodes)
        XCTAssertEqual(host.scene.compositeGraph?.layout, graph.layout)
        // A graph of the older window has no places for its cards.
        try session.load(graph: try oldGraph("OwnGraph").encoded())
        XCTAssertEqual(host.scene.compositeGraph?.layout?.count, 10)

        // A picture that only the other project had is not claimed to be here.
        var foreign = graph
        foreign.sources = ["Render": .picture(ImageID())]
        try session.load(graph: foreign.encoded())
        XCTAssertEqual(host.scene.compositeGraph?.sources, [:])

        let before = host.scene.compositeGraph, stored = host.stored
        for bad in [Data(), Data("{}".utf8), Data("[1,2]".utf8), Data(data.dropLast(20)), Data(count: 17 << 20)] { XCTAssertThrowsError(try session.load(graph: bad)) }
        var loop = graph
        loop.links.append(loop.links[0])
        if let broken = try? JSONEncoder().encode(loop) { XCTAssertThrowsError(try session.load(graph: broken)) }
        XCTAssertEqual(host.scene.compositeGraph, before)
        XCTAssertEqual(host.stored, stored)
    }
}
