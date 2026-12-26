import SwiftUI
import PolyCore

/// Everything that can be placed in the scene, shown as pictures.
struct AddPanel: View {
    let editor: DocumentEditorState
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""

    private struct Entry: Identifiable {
        var id: String
        var title: String
        var symbol: String
        var keywords = ""
        var help: String?
        var picture: (@Sendable () throws -> MeshHandle)? = nil
        var scene: (@Sendable () throws -> DocumentSnapshot)? = nil
        var add: @MainActor (DocumentEditorState) -> Void

        static func mesh(_ title: String, _ symbol: String, name: String, lift: Double, keywords: String = "",
                         make: @escaping @Sendable () throws -> MeshHandle) -> Entry {
            Entry(id: name, title: title, symbol: symbol, keywords: keywords, picture: make) { editor in
                do { editor.addMesh(name: name, mesh: try make(), liftY: lift) } catch {
                    editor.reportTransientError("\(title) could not be made: \(error.localizedDescription)")
                }
            }
        }

        static func shape(_ title: String, _ symbol: String, _ kind: PrimitiveKind, keywords: String) -> Entry {
            Entry(id: title, title: title, symbol: symbol, keywords: keywords, picture: { try kind.makeMesh(id: MeshID()) }) {
                _ = $0.addShape(kind, name: title)
            }
        }

        static func object(_ title: String, _ symbol: String, name: String, keywords: String = "",
                           transform: Transform, kind: ObjectKind) -> Entry {
            Entry(id: name, title: title, symbol: symbol, keywords: keywords) { editor in
                let kind = kind.lightData.map { .light(editor.snapshot.asNewLight($0)) } ?? kind
                _ = editor.commit(.addObject(object: SceneObject(
                    name: editor.uniqueObjectName(name), collectionID: editor.snapshot.rootCollectionID,
                    transform: transform, kind: kind)))
            }
        }
    }

    /// Curve objects and text stay editable, so they are added with their source and not as a mesh.
    private static func source(_ title: String, _ symbol: String, name: String, keywords: String, _ source: GeometrySource) -> Entry {
        Entry(id: "source.\(name)", title: title, symbol: symbol, keywords: keywords, picture: { try source.generateMesh(id: MeshID()) }) { $0.addGeometry(source, name: name) }
    }

    private static func smooth(_ points: [SIMD3<Double>], radius: Double, profile: CurveProfile? = nil) -> CurveSource {
        let curve = CurveSource(points: points.map { CurvePoint($0) }, basis: .bezier, bevelRadius: radius, profileSides: 16, profile: profile)
        return (try? curve.applying(.handles(.smooth), to: .all(of: curve)).0) ?? curve
    }

    private static let curves: [Entry] = [
        Entry(id: "curve.draw", title: "Draw", symbol: "scribble.variable", keywords: "curve freehand pen bezier line path") { $0.executeCommand(id: "curve.draw") },
        Entry(id: "curve.drawPiece", title: "Draw Things", symbol: "paintbrush.pointed", keywords: "rope vine fence ivy cable draw paint surface finished") { $0.executeCommand(id: "curve.drawPiece") },
        source("Curve", "point.topleft.down.to.point.bottomright.curvepath", name: "Curve", keywords: "bezier path line",
               .curve(smooth([[-1.5, 0.3, 0], [-0.5, 1.3, 0], [0.5, 0.3, 0], [1.5, 1.3, 0]], radius: 0.14))),
        source("Circle", "circle", name: "Curve Circle", keywords: "curve ring bezier loop", .curve({
            var ring = CurveSource.circle(radius: 1)
            ring.bevelRadius = 0.12
            ring.points = ring.points.map { point in
                func stand(_ p: SIMD3<Double>) -> SIMD3<Double> { p + [0, 1.12, 0] }
                return CurvePoint(stand(point.position), incoming: point.incoming.map(stand), outgoing: point.outgoing.map(stand))
            }
            return ring
        }())),
        source("Ribbon", "lines.measurement.horizontal", name: "Ribbon", keywords: "curve flat band strip",
               .curve({
                   // Standing on its edge, so that the band shows and not only its rim.
                   var band = smooth([[-1.5, 0.5, 0], [-0.5, 1.1, 0.5], [0.5, 0.6, -0.5], [1.5, 1.2, 0]], radius: 0.3, profile: CurveProfile(.ribbon))
                   for i in band.points.indices { band.points[i].tilt = .pi / 2 }
                   return band
               }())),
        source("Frame", "square", name: "Curve Frame", keywords: "curve molding border beam rectangle",
               .curve(CurveSource(points: [[-1.2, 0.15, 0], [1.2, 0.15, 0], [1.2, 1.75, 0], [-1.2, 1.75, 0]].map { CurvePoint($0) }, cyclic: true,
                                  bevelRadius: 0.12, profile: CurveProfile(.rounded)))),
        source("Text", "textformat", name: "3D Text", keywords: "letters type word title", .text(TextSource(text: "Text")))
    ]

    private static let shapes: [Entry] = [
        .shape("Cube", "cube", .cube(), keywords: "box"),
        .shape("Sphere", "circle", .uvSphere(), keywords: "ball uv round"),
        .shape("Geo Sphere", "hexagon", .geoSphere(), keywords: "ball ico triangles even"),
        .shape("Cylinder", "cylinder", .cylinder(), keywords: "can round closed"),
        .shape("Tube", "cylinder.split.1x2", .cylinder(capEnds: false), keywords: "open cylinder pipe"),
        .shape("Torus", "circle.circle", .torus(), keywords: "ring donut"),
        .shape("Cone", "cone", .cone(), keywords: "closed point"),
        .shape("Open Cone", "cone.fill", .cone(capEnds: false), keywords: "funnel hat"),
        .shape("Circle", "circle.fill", .circle(), keywords: "disc round flat"),
        .shape("Plane", "square", .plane(), keywords: "flat square quad"),
        .shape("Grid", "grid", .plane(segX: 10, segZ: 10), keywords: "plane divided cloth"),
        .shape("Ground", "square.fill", .plane(width: 12, depth: 12), keywords: "plane floor")
    ]

    private static let surfaces: [Entry] = SurfaceSource.Start.allCases.map { start in
        Entry(id: "surface.\(start.rawValue)", title: start.title, symbol: "skew", keywords: "nurbs smooth surface curve control points \(start.rawValue)",
              picture: { try SurfaceSource(start).generateMesh() }) { _ = $0.addSurface(start) }
    }

    private static let lights: [Entry] = [
        .object("Soft Light", "light.panel", name: "AreaLight", keywords: "area studio lamp",
                transform: Transform(translation: SIMD3(3, 5, 3)),
                kind: .light(LightData(kind: .area(width: 2.4, height: 2.4), color: SIMD3(1, 0.96, 0.90), intensity: 8, range: 25))),
        .object("Sun", "sun.max", name: "SunLight", keywords: "directional light",
                transform: Transform(translation: SIMD3(0, 10, 0),
                                     rotation: Quatd(xyzw: SIMD4<Double>(-0.35, 0.24, 0.09, 0.90)).normalized() ?? .identity),
                kind: .light(LightData(kind: .directional, color: SIMD3(1, 0.94, 0.84), intensity: 4.5))),
        .object("Bulb", "lightbulb", name: "PointLight", keywords: "point light warm",
                transform: Transform(translation: SIMD3(0, 3, 2)),
                kind: .light(LightData(kind: .point, color: SIMD3(1, 0.82, 0.55), intensity: 10, range: 16))),
        Entry(id: "Camera", title: "Camera", symbol: "video", keywords: "shot cinema lens focus") { $0.addCameraHere() }
    ]

    private static let particles: [Entry] = ParticleStarter.allCases.map { starter in
        Entry(id: "particles.\(starter.rawValue)", title: starter.title, symbol: starter.symbol, keywords: "particles emitter effect fountain water fire \(starter.line)",
              help: "\(starter.line). Adds a small shape that gives them off.", scene: { try ParticlePictures.scene(starter) }) { $0.addEmitter(starter) }
    }

    private static let forces: [Entry] = ForceField.Kind.allCases.map { kind in
        Entry(id: "force.\(kind.rawValue)", title: kind.title, symbol: kind.symbol, keywords: "force field particles physics \(kind.line)",
              help: "\(kind.line). Moves particles, falling objects, cloth and soft bodies.") { $0.addForce(kind) }
    }

    private static let volumes: [Entry] = SceneVolume.Kind.allCases.map { kind in
        Entry(id: kind.rawValue, title: kind.title, symbol: kind.symbol, keywords: "smoke fire fog flames mist steam clouds volume effect") { $0.addVolume(kind) }
    }

    private static let pictures: [Entry] = [
        Entry(id: "reference", title: "Reference Picture", symbol: "photo.badge.plus", keywords: "image blueprint photo background plan") {
            $0.references.chooseFiles(in: $0)
        }
    ]

    /// Figures with bones and ready moves.
    private static let characters: [Entry] = CharacterBody.Build.allCases.map { build in
        Entry(id: "character.\(build.rawValue)", title: build.title, symbol: "figure.walk", keywords: "character person hero game rig walk run animated figure",
              picture: { try CharacterBody(build).make(name: build.title).mesh }) { $0.addCharacter(build) }
    }

    /// Animals with bones and moves.
    private static let animals: [Entry] = AnimalBody.Kind.allCases.map { kind in
        Entry(id: "animal.\(kind.rawValue)", title: kind.title, symbol: "pawprint", keywords: "animal pet creature four legs game rig walk trot run gallop animated \(kind.rawValue)",
              picture: { try AnimalBody(kind).make(name: kind.title).mesh }) { $0.addAnimal(kind) }
    }

    /// The same figures with a face, clothes and separate fingers.
    private static let detailed: [Entry] = CharacterBody.Build.allCases.map { build in
        Entry(id: "detailed.\(build.rawValue)", title: build.title, symbol: "figure.walk", keywords: "detailed character person hero game rig walk run animated figure face fingers high resolution",
              picture: { try CharacterBody(build, detail: .medium).make(name: build.title).mesh }) { $0.addCharacter(build, detail: .high) }
    } + [
        Entry(id: "detailed.picture", title: "From Picture", symbol: "person.crop.rectangle.badge.plus",
              keywords: "character picture photo illustration image veyra figure reference rig animated",
              help: "Fit an editable character to a standing person in an illustration or photo") { $0.chooseFigureReference() },
        Entry(id: "detailed.veyra", title: "From Veyra", symbol: "person.crop.artframe",
              keywords: "generate image prompt veyra character alice rig animation",
              help: "Describe a character and fit a locally generated Veyra picture") {
            guard $0.personMayEdit() else { return }
            $0.figureReference = FigureReferenceSession(source: .veyra)
        },
        Entry(id: "detailed.anime", title: "Anime", symbol: "figure.walk", keywords: "anime manga cartoon drawn detailed character person hero woman girl game rig walk run face eyes",
              help: "A grown-up figure with a drawn face. Shape the face in the inspector.",
              picture: { try CharacterBody(.hero, detail: .medium, face: .init(.anime)).make(name: "Anime").mesh }) { $0.addAnimeFigure() }
    ].filter { $0.id != "detailed.veyra" || VeyraDraft.available }

    private static let models: [Entry] = [
        .mesh("Palace", "building.columns", name: "OrientalPalace", lift: 0, keywords: "samarkand") { try SilkRoadFantasyGenerators.orientalPalace() },
        .mesh("Stupa", "building", name: "HimalayanStupa", lift: 0, keywords: "himalayan temple") { try HimalayanAlpineGenerators.himalayanStupa() },
        .mesh("Cable Car", "cablecar", name: "AlpineCableCar", lift: 3, keywords: "alpine") { try HimalayanAlpineGenerators.alpineCableCar() },
        .mesh("Conservatory", "building.2", name: "VictorianConservatory", lift: 0, keywords: "victorian glass") { try VictorianAbyssalGenerators.victorianConservatory() },
        .mesh("Jellyfish", "sparkle", name: "BiolumJellyfish", lift: 1.5, keywords: "sea") { try VictorianAbyssalGenerators.deepSeaJellyfish() },
        .mesh("Mushroom", "tree", name: "BiolumMushroomTree", lift: 0, keywords: "tree fantasy") { try SilkRoadFantasyGenerators.fantasyMushroomTree() },
        .mesh("Bungalow", "house.lodge", name: "OverwaterBungalow", lift: 0, keywords: "house tropical") { try TropicalClassicalGenerators.polynesianOverwaterBungalow() },
        .mesh("Citadel", "diamond", name: "FloatingCitadel", lift: 0, keywords: "crystal floating") { try GrandV8WondersGenerators.floatingCrystalCitadel() },
        Entry(id: "terrain", title: "Mountains", symbol: "mountain.2", keywords: "terrain landscape alpine") {
            $0.addProceduralTerrain(style: .alpinePeaks)
        },
        Entry(id: "character", title: "Character", symbol: "figure.wave", keywords: "person rig figure") {
            $0.addArticulatedCharacter(pose: .heroWave)
        }
    ]

    /// The effects that a search finds, by ID.
    static func effects(matching search: String) -> [String] { matching(particles + forces + volumes, search).map(\.id) }

    private func matching(_ entries: [Entry]) -> [Entry] { Self.matching(entries, search) }

    private static func matching(_ entries: [Entry], _ search: String) -> [Entry] {
        entries.filter { "\($0.title) \($0.keywords)".hasWords(of: search) }
    }

    /// The parts of the panel that a button above the pictures leads to.
    private enum Part: String, CaseIterable { case shapes = "Shapes", curves = "Curves", characters = "Characters", lights = "Lights", effects = "Effects" }

    private func parts(_ scroll: ScrollViewProxy) -> some View {
        HStack(spacing: 6) {
            ForEach(Part.allCases, id: \.self) { part in
                Button {
                    // A search hides the other parts. They have to be back before there is something to scroll to.
                    search = ""
                    Task { withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(part, anchor: .top) } }
                } label: {
                    Text(part.rawValue).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Go to \(part.rawValue)")
                .accessibilityLabel("Go to \(part.rawValue)")
                .accessibilityIdentifier("macpoly.add.part.\(part.rawValue.lowercased())")
            }
        }
    }

    var body: some View {
        StudioPanelFrame("Add to Scene", subtitle: "Click a picture to place it at the center of the scene.", width: 432) {
            StudioSearchField(prompt: "Search shapes, characters, lights and effects", text: $search)
            ScrollViewReader { scroll in
                VStack(alignment: .leading, spacing: 10) {
                    parts(scroll)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            group("Shapes", matching(Self.shapes), columns: 6, height: 56).id(Part.shapes)
                            if search.isEmpty {
                                StudioSection("Shape with an Exact Size", systemImage: "ruler") {
                                    ExactShapeForm(editor: editor, close: close)
                                }
                            }
                            group("Smooth Surfaces", matching(Self.surfaces), columns: 6, height: 56)
                            group("Curves and Text", matching(Self.curves), columns: 6, height: 56).id(Part.curves)
                            if findsGameSet {
                                Button { close(); editor.beginGameSet() } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "sparkles.rectangle.stack").font(.system(size: 18)).frame(width: 30)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Game Set…").font(.system(size: 13, weight: .semibold))
                                            Text("Describe a game and get matching pieces in the look you pick").font(.callout).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(10).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityIdentifier("macpoly.add.gameSet")
                            }
                            group("Characters That Move", matching(Self.characters), columns: 5, height: 84).id(Part.characters)
                            group("Animals That Move", matching(Self.animals), columns: 5, height: 84)
                            group("Detailed Characters That Move", matching(Self.detailed), columns: 5, height: 84)
                            group("Lights and Camera", matching(Self.lights), columns: 4, height: 48).id(Part.lights)
                            group("Particles", matching(Self.particles), columns: 6, height: 56).id(Part.effects)
                            group("Forces", matching(Self.forces), columns: 4, height: 48)
                            group("Smoke, Fire and Fog", matching(Self.volumes), columns: 3, height: 48,
                                  hint: "Smoke and fire rise from the selected shape, or from a small source of their own.")
                            group("Pictures to Model From", matching(Self.pictures), columns: 3, height: 48)
                            group("Ready-Made Models", matching(Self.models), columns: 5, height: 68)
                            if [Self.shapes, Self.curves, Self.surfaces, Self.characters, Self.animals, Self.detailed, Self.lights, Self.particles, Self.forces, Self.volumes, Self.pictures, Self.models].allSatisfy({ matching($0).isEmpty }), !findsGameSet {
                                Text("Nothing matches “\(search)”. The Library has more models.")
                                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                            }
                        }
                    }
                    .frame(maxHeight: 436)
                }
            }
        }
    }

    private var findsGameSet: Bool { search.isEmpty || "game set matching assets theme look pirate forest space castle".hasWords(of: search) }

    @ViewBuilder
    private func group(_ title: String, _ entries: [Entry], columns: Int, height: CGFloat, hint: String? = nil) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption(title)
                if let hint { StudioHint(hint) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 10) {
                    ForEach(entries) { entry in
                        if let picture = entry.picture {
                            StudioTile(title: entry.title, key: "mesh.\(entry.id)\(scheme == .light ? ".light" : "")", symbol: entry.symbol, height: height,
                                       help: "Add \(entry.title)") { .mesh(picture, deep: scheme == .light) } action: { place(entry) }
                                .accessibilityIdentifier("macpoly.add.\(entry.id)")
                        } else if let scene = entry.scene {
                            StudioTile(title: entry.title, key: "scene.\(entry.id)", symbol: entry.symbol, height: height,
                                       help: entry.help ?? "Add \(entry.title)") { .scene(scene) } action: { place(entry) }
                                .accessibilityIdentifier("macpoly.add.\(entry.id)")
                        } else {
                            StudioSymbolTile(title: entry.title, symbol: entry.symbol, height: height,
                                             help: entry.help ?? "Add \(entry.title)") { place(entry) }
                                .accessibilityIdentifier("macpoly.add.\(entry.id)")
                        }
                    }
                }
            }
        }
    }

    private func place(_ entry: Entry) {
        entry.add(editor)
        close()
    }
}

/// A tile for things that have no shape to picture, such as a light.
struct StudioSymbolTile: View {
    let title: String
    let symbol: String
    var height: CGFloat = 52
    var chosen = false
    var help = ""
    let action: () -> Void
    @Environment(\.studioColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 18, weight: .regular))
                    .foregroundStyle(chosen ? colors.onAccent : Color.primary.opacity(0.85))
                    .frame(maxWidth: .infinity).frame(height: height)
                    .background(chosen ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.11 : 0.055)),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(title).font(.system(size: 11, weight: chosen ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(chosen || hovering ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help.isEmpty ? title : help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

struct StudioSearchField: View {
    let prompt: String
    /// What VoiceOver calls the field. The prompt goes away with the first letter.
    var label: String?
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13)).accessibilityLabel(label ?? prompt)
            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 9).frame(height: 30)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Makes a basic shape from typed measurements.
private struct ExactShapeForm: View {
    let editor: DocumentEditorState
    let close: () -> Void
    @State private var kind = PrimitiveKind.cube(size: [1, 1, 1])

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Shape", selection: Binding(get: { kind.shapeName }, set: { name in
                kind = PrimitiveKind.basicShapes.first { $0.name == name }?.kind ?? kind
            })) {
                ForEach(PrimitiveKind.basicShapes, id: \.name) { Text($0.kind.defaultName).tag($0.name) }
            }
            ShapeSettingsForm(kind: kind, unit: editor.snapshot.displayUnit) { kind = $0 } refuse: { editor.reportTransientError($0) }
            HStack {
                Spacer()
                Button("Add \(kind.defaultName)") { if editor.addShape(kind) { close() } }
                    .buttonStyle(.studioPrimary)
                    .accessibilityIdentifier("macpoly.inspector.addPrimitiveButton")
            }
        }
        .font(.system(size: 12)).controlSize(.small)
    }
}
