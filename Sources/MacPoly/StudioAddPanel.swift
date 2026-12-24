import SwiftUI
import PolyCore

/// Everything that can be placed in the scene, shown as pictures.
struct AddPanel: View {
    let editor: DocumentEditorState
    let close: () -> Void
    @State private var search = ""

    private struct Entry: Identifiable {
        var id: String
        var title: String
        var symbol: String
        var keywords = ""
        var picture: (@Sendable () throws -> MeshHandle)? = nil
        var add: @MainActor (DocumentEditorState) -> Void

        static func mesh(_ title: String, _ symbol: String, name: String, lift: Double, keywords: String = "",
                         make: @escaping @Sendable () throws -> MeshHandle) -> Entry {
            Entry(id: name, title: title, symbol: symbol, keywords: keywords, picture: make) { editor in
                do { editor.addMesh(name: name, mesh: try make(), liftY: lift) } catch {
                    editor.reportTransientError("\(title) could not be made: \(error.localizedDescription)")
                }
            }
        }

        static func object(_ title: String, _ symbol: String, name: String, keywords: String = "",
                           transform: Transform, kind: ObjectKind) -> Entry {
            Entry(id: name, title: title, symbol: symbol, keywords: keywords) { editor in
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
        .mesh("Cube", "cube", name: "Cube", lift: 1, keywords: "box") { .cube() },
        .mesh("Sphere", "circle", name: "Sphere", lift: 1, keywords: "ball uv") { .uvSphere() },
        .mesh("Cylinder", "cylinder", name: "Cylinder", lift: 1, keywords: "tube") { .cylinder() },
        .mesh("Cone", "cone", name: "Cone", lift: 1) { .cone() },
        .mesh("Torus", "circle.circle", name: "Torus", lift: 0.25, keywords: "ring donut") { .torus() },
        .mesh("Ground", "square", name: "Plane", lift: 0, keywords: "plane floor") { .plane(width: 12, depth: 12) }
    ]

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
        .object("Camera", "video", name: "Camera", keywords: "shot cinema",
                transform: Transform(translation: SIMD3(6, 4, 8),
                                     // Looks at the center of the scene.
                                     rotation: Quatd(xyzw: SIMD4<Double>(-0.1794, 0.3105, 0.0598, 0.9316)).normalized() ?? .identity),
                kind: .camera(CameraData()))
    ]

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

    private func matching(_ entries: [Entry]) -> [Entry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? entries : entries.filter { "\($0.title) \($0.keywords)".localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        StudioPanelFrame("Add to Scene", subtitle: "Click a picture to place it at the center of the scene.", width: 432) {
            StudioSearchField(prompt: "Search shapes, characters and lights", text: $search)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    group("Shapes", matching(Self.shapes), columns: 6, height: 56)
                    if search.isEmpty {
                        StudioSection("Shape with an Exact Size", systemImage: "ruler") {
                            ExactShapeForm(editor: editor, close: close)
                        }
                    }
                    group("Curves and Text", matching(Self.curves), columns: 6, height: 56)
                    group("Characters That Move", matching(Self.characters), columns: 5, height: 84)
                    group("Lights and Camera", matching(Self.lights), columns: 4, height: 48)
                    group("Smoke, Fire and Fog", matching(Self.volumes), columns: 3, height: 48,
                          hint: "Smoke and fire rise from the selected shape, or from a small source of their own.")
                    group("Pictures to Model From", matching(Self.pictures), columns: 3, height: 48)
                    group("Ready-Made Models", matching(Self.models), columns: 5, height: 68)
                    if [Self.shapes, Self.curves, Self.characters, Self.lights, Self.volumes, Self.pictures, Self.models].allSatisfy({ matching($0).isEmpty }) {
                        Text("Nothing matches “\(search)”. The Library has more models.")
                            .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                }
            }
            .frame(maxHeight: 470)
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ entries: [Entry], columns: Int, height: CGFloat, hint: String? = nil) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption(title)
                if let hint { StudioHint(hint) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 10) {
                    ForEach(entries) { entry in
                        if let picture = entry.picture {
                            StudioTile(title: entry.title, key: "mesh.\(entry.id)", symbol: entry.symbol, height: height,
                                       help: "Add \(entry.title)") { .mesh(picture) } action: { place(entry) }
                        } else {
                            StudioSymbolTile(title: entry.title, symbol: entry.symbol, height: height,
                                             help: "Add \(entry.title)") { place(entry) }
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
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13))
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
    private enum Shape: String, CaseIterable { case cube = "Cube", plane = "Plane", sphere = "Sphere", cylinder = "Cylinder", cone = "Cone", torus = "Torus" }
    let editor: DocumentEditorState
    let close: () -> Void
    @State private var shape = Shape.cube
    @State private var size = SIMD3<Double>(1, 1, 1)
    @State private var radius = 0.5
    @State private var minorRadius = 0.15
    @State private var height = 1.0
    @State private var segments = 32
    @State private var rings = 16
    @State private var capped = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Shape", selection: $shape) {
                ForEach(Shape.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 10) {
                switch shape {
                case .cube:
                    field("Width", $size.x); field("Height", $size.y); field("Depth", $size.z)
                case .plane:
                    field("Width", $size.x); field("Depth", $size.z)
                case .sphere:
                    field("Radius", $radius)
                case .cylinder, .cone:
                    field("Radius", $radius); field("Height", $height)
                case .torus:
                    field("Radius", $radius); field("Thickness", $minorRadius)
                }
            }
            if shape != .cube && shape != .plane {
                HStack(spacing: 16) {
                    Stepper("Segments: \(segments)", value: $segments, in: 3...128)
                    if shape == .sphere || shape == .torus { Stepper("Rings: \(rings)", value: $rings, in: 3...64) }
                    if shape == .cylinder || shape == .cone { Toggle("Closed ends", isOn: $capped) }
                }
            }
            HStack {
                Text("Measurements are in metres.").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Add \(shape.rawValue)") {
                    if editor.commit(.addPrimitive(kind: kind, materialID: editor.snapshot.materials.keys.sorted().first)) { close() }
                }
                .buttonStyle(.studioPrimary)
                .accessibilityIdentifier("macpoly.inspector.addPrimitiveButton")
            }
        }
        .font(.system(size: 12)).controlSize(.small)
    }

    private var kind: PrimitiveKind {
        switch shape {
        case .cube: .cube(size: size)
        case .plane: .plane(width: size.x, depth: size.z)
        case .sphere: .uvSphere(radius: radius, segments: UInt32(segments), rings: UInt32(rings))
        case .cylinder: .cylinder(radius: radius, height: height, segments: UInt32(segments), capEnds: capped)
        case .cone: .cone(radiusBottom: radius, radiusTop: 0, height: height, segments: UInt32(segments), capEnds: capped)
        case .torus: .torus(majorRadius: radius, minorRadius: minorRadius, majorSegments: UInt32(segments), minorSegments: UInt32(rings))
        }
    }

    private func field(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(title, value: value, format: .number).textFieldStyle(.roundedBorder).labelsHidden()
        }
    }
}
