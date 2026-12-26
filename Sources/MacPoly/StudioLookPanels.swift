import SwiftUI
import PolyCore
import PolyEvaluation

// MARK: - Lighting

struct LightingPanel: View {
    let editor: DocumentEditorState

    static let skies: [(title: String, preset: EnvironmentPreset)] = [
        ("Studio", .studio), ("Key & Rim", .keyFillRim), ("Daylight", .daylight), ("Sunset", .sunset),
        ("Courtyard", .courtyard), ("Alpine Dawn", .alpineDawn), ("Snowy Peak", .snowyMountainPeak), ("Lagoon", .tropicalLagoon),
        ("Coral Atoll", .sunlitCoralAtoll), ("Forest", .emeraldForest), ("Dunes", .goldenSaharaDunes), ("Cloud Sea", .andeanCloudSea),
        ("Dusk", .imperialTwilight), ("Mars", .marsDustSky), ("Aurora", .auroraNight), ("Nebula", .cosmicNebula),
        ("Storm", .cyberRainStorm), ("Twilight", .bioluminescentTwilight), ("Enchanted", .enchantedBiolumForest)
    ]

    var body: some View {
        let env = editor.snapshot.environment
        let lights = editor.snapshot.objects.values.count { if case .light = $0.kind { true } else { false } }
        StudioPanelFrame("Lighting", subtitle: "The sky lights the whole scene. Lights add to it.", width: 432) {
            SunSkyControls(editor: editor)
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption("Painted Skies")
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
                        ForEach(Self.skies.indices, id: \.self) { index in
                            let sky = Self.skies[index]
                            StudioTile(title: sky.title, key: "sky.\(sky.preset.rawValue)", symbol: "sun.horizon", height: 54,
                                       fills: true, chosen: env.sunSky == nil && env.preset == sky.preset) { .sky(sky.preset) } action: {
                                update { $0.choose(sky.preset) }
                            }
                        }
                        StudioSymbolTile(title: "No Sky", symbol: "square.dashed", height: 54, chosen: env.sunSky == nil && env.preset == .transparent) {
                            update { $0.choose(.transparent) }
                        }
                    }
                    .padding(2)
                }
                .frame(height: env.sunSky == nil ? 236 : 96)
            }
            VStack(spacing: 7) {
                StudioSlider(title: "Brightness", value: env.exposureStops, range: -3...3) { String(format: "%+.1f", $0) }
                    change: { value in update { $0.exposureStops = value } }
                if env.sunSky == nil {
                    StudioSlider(title: "Rotate sky", value: env.hdriRotationDegrees, range: 0...360) { "\(Int($0.rounded()))°" }
                        change: { value in update { $0.hdriRotationDegrees = value } }
                }
                Toggle("Show the sky behind the scene", isOn: Binding(
                    get: { env.hdriVisibleInBackground }, set: { on in update { $0.hdriVisibleInBackground = on } }))
                    .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                Toggle("Full sunlight from the sky", isOn: Binding(
                    get: { env.fullSkyLight }, set: { on in update { $0.fullSkyLight = on } }))
                    .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                    .help("Realistic pictures get all the light of a sun in the sky, with less grain. Off keeps the darker look of older projects.")
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    StudioCaption("Lights")
                    Spacer()
                    Text(lights == 1 ? "1 light in the scene" : "\(lights) lights in the scene")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Menu("Light It for Me") {
                        ForEach(CinemaLightingMood.allCases, id: \.self) { mood in
                            Button(mood.displayName) { light(mood) }
                        }
                    }
                    .help("Replaces the lights in the scene with a finished set. You can undo it.")
                    Button("Dimmer", systemImage: "light.min") { editor.scaleLights(multiplier: 0.75) }.disabled(lights == 0)
                        .help("Turn every light down by a quarter")
                    Button("Brighter", systemImage: "light.max") { editor.scaleLights(multiplier: 1.25) }.disabled(lights == 0)
                        .help("Turn every light up by a quarter")
                }
                HStack(spacing: 6) {
                    Button("Add Curved Backdrop") { editor.addCycloramaBackdrop() }
                        .help("Adds a seamless photo-studio backdrop that fits the scene")
                    Button("Set Objects on Ground") { editor.dropMeshesToGround() }
                        .help("Moves every object so that it rests on the ground")
                }
            }
            .controlSize(.regular)
        }
        .accessibilityIdentifier("macpoly.panel.lighting")
    }

    private func update(_ change: (inout EnvironmentSettings) -> Void) {
        var next = editor.snapshot.environment
        change(&next)
        _ = editor.commit(editor.snapshot.settingEnvironment(next))
    }

    private func light(_ mood: CinemaLightingMood) {
        let rig = CinemaAutoLightRig.buildRigCommands(for: editor.snapshot, mood: mood, replaceExistingLights: true)
        _ = editor.commit(.batch(commands: rig.commands, label: "Light Scene: \(mood.displayName)"))
    }
}

// MARK: - Materials

struct QuickMaterialsPanel: View {
    let editor: DocumentEditorState
    let chrome: StudioChrome
    private static let picks: [StudioMaterialPreset] = [
        .roseGold, .brushedAluminum, .diamondFire, .carraraMarble, .imperialJade, .twillCarbon, .verdigrisPatinaCopper, .edoSeigaihaBrocade,
        .cyberNeonMatrix, .bioluminescentMycelium, .persianSilkCarpet, .lagoonCausticWater,
        .petraCarvedSandstone, .kintsugiGoldPorcelain, .celestialLapisVault, .volcanicMagmaBasalt
    ]

    var body: some View {
        let target = editor.activeObject.flatMap { $0.kind.meshData == nil ? nil : $0.name }
        StudioPanelFrame("Materials", subtitle: target.map { "Click a material to put it on \($0)." }
                         ?? "Select an object first, then click a material to put it on.", width: 432) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
                ForEach(Self.picks) { preset in
                    StudioMaterialTile(preset: preset) {
                        editor.applyMaterialPreset(preset)
                        chrome.panel = nil
                    }
                }
            }
            .disabled(target == nil).opacity(target == nil ? 0.5 : 1)
            HStack {
                Button("All Materials…") { chrome.openLibrary(.materials) }
                Spacer()
                Button("Remove Unused") { editor.removeUnusedMaterials() }
                    .help("Deletes materials that no object uses. You can undo it.")
            }
        }
    }
}

struct StudioMaterialTile: View {
    let preset: StudioMaterialPreset
    var height: CGFloat = 76
    var lines = 1
    let action: () -> Void

    var body: some View {
        StudioTile(title: preset.rawValue, key: "material.\(preset.rawValue)", symbol: "circle.fill", height: height, lines: lines) {
            .material(preset.apply(to: MaterialResource(name: preset.rawValue)))
        } action: { action() }
    }
}

// MARK: - Effects

struct EffectsPanel: View {
    let editor: DocumentEditorState
    private static let looks = [("Sunset", "mediterraneanSunset"), ("Cyber Noir", "cyberNoir"), ("Nordic", "nordicForest"),
                                ("Mars", "marsFrontier"), ("Candlelight", "palaceCandlelight"), ("Clean", "studioClean")]

    var body: some View {
        let env = editor.snapshot.environment
        let post = env.postProcess
        let air = env.atmosphere
        StudioPanelFrame("Effects", subtitle: "Finish the picture, as a camera or color lab would.", width: 372) {
            Button("Reset") {
                change { $0.postProcess = PostProcessSettings(); $0.atmosphere = .clear }
            }
            .disabled(!post.isActive && !air.isActive)
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        StudioCaption("Complete Looks")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(Self.looks.indices, id: \.self) { index in
                                let look = Self.looks[index]
                                Button { editor.applyLook(look.1) } label: { Text(look.0).frame(maxWidth: .infinity) }
                            }
                        }
                        Button { change { $0.postProcess = .studioCinema } } label: { Text("Cinema Finish").frame(maxWidth: .infinity) }
                            .help("Film-like contrast, glow and soft shadows, without changing the sky")
                    }
                    Divider()
                    WeatherControls(editor: editor)
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        StudioCaption("Color")
                        row("Contrast style") {
                            Picker("Contrast style", selection: Binding(get: { post.toneMapper }, set: { value in edit { $0.toneMapper = value } })) {
                                Text("ACES").tag(ToneMapperMode.aces)
                                Text("AgX").tag(ToneMapperMode.agx)
                                Text("Neutral").tag(ToneMapperMode.neutral)
                            }
                            .pickerStyle(.segmented)
                        }
                        row("Film look") {
                            Picker("Film look", selection: Binding(get: { post.colorLook }, set: { value in edit { $0.colorLook = value } })) {
                                ForEach(ColorGradeLook.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                        }
                        StudioSlider(title: "Brightness", value: env.exposureStops, range: -3...3) { String(format: "%+.1f", $0) }
                            change: { value in change { $0.exposureStops = value } }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        StudioCaption("Light and Lens")
                        toggle("Soft contact shadows", post.ssaoEnabled) { value in edit { $0.ssaoEnabled = value } }
                        if post.ssaoEnabled {
                            slider("Strength", post.ssaoIntensity, 0...1.8) { value in edit { $0.ssaoIntensity = value } }
                            slider("Reach (m)", post.ssaoRadius, 0.1...2) { value in edit { $0.ssaoRadius = value } }
                            toggle("Keep sunlit places bright", post.ssaoSurroundingsOnly) { value in edit { $0.ssaoSurroundingsOnly = value } }
                                .help("Darkens only the soft light of the surroundings. Off darkens sun and lamps too, as in projects saved earlier.")
                        }
                        toggle("Glow around bright areas", post.bloomEnabled) { value in edit { $0.bloomEnabled = value } }
                        if post.bloomEnabled {
                            slider("Strength", post.bloomIntensity, 0...1.5) { value in edit { $0.bloomIntensity = value } }
                            slider("Reach", post.bloomSpread, 0...0.3) { value in edit { $0.bloomSpread = value } }
                            slider("Starts at", post.bloomThreshold, 0.2...4) { value in edit { $0.bloomThreshold = value } }
                        }
                        slider("Lens streaks", post.anamorphicGlare, 0...1) { value in edit { $0.anamorphicGlare = value } }
                        slider("Dark corners", post.vignetteIntensity, 0...0.8) { value in edit { $0.vignetteIntensity = value } }
                        slider("Color fringe", post.chromaticAberration, 0...1) { value in edit { $0.chromaticAberration = value } }
                        slider("Film grain", post.filmGrain, 0...1) { value in edit { $0.filmGrain = value } }
                        toggle("Smooth jagged edges", post.fxaaEnabled) { value in edit { $0.fxaaEnabled = value } }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        StudioCaption("Fog")
                        HStack(spacing: 6) {
                            fog("None", .clear); fog("Golden", .goldenMist); fog("Blue", .blueHourHaze); fog("Alpine", .alpineFog)
                        }
                        StudioSlider(title: "Thickness", value: air.fogDensity, range: 0...0.25) { String(format: "%.3f", $0) }
                            change: { value in change { $0.atmosphere.fogDensity = value } }
                        if air.isActive {
                            slider("Thins with height", air.fogHeightFalloff, 0...1.5) { value in change { $0.atmosphere.fogHeightFalloff = value } }
                            slider("Starts at (m)", air.fogStartDistance, 0...10) { value in change { $0.atmosphere.fogStartDistance = value } }
                            slider("Sunbeams", env.sunShafts, 0...1) { value in change { $0.sunShafts = value } }
                                .help("The sun draws beams in the fog, and things throw shadows into it. Needs a sun that casts shadows.")
                                .accessibilityIdentifier("macpoly.look.fog.sunbeams")
                        }
                    }
                }
                .font(.system(size: 12))
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 520)
        }
    }

    private func change(_ mutate: (inout EnvironmentSettings) -> Void) {
        var next = editor.snapshot.environment
        mutate(&next)
        _ = editor.commit(.updateEnvironment(next))
    }

    private func edit(_ mutate: (inout PostProcessSettings) -> Void) { change { mutate(&$0.postProcess) } }

    private func fog(_ title: String, _ preset: AtmosphereSettings) -> some View {
        Button { change { $0.atmosphere = preset } } label: { Text(title).frame(maxWidth: .infinity) }
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 104, alignment: .leading)
            content().labelsHidden()
        }
    }

    private func toggle(_ title: String, _ value: Bool, set: @escaping @MainActor (Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { value }, set: { set($0) }))
    }

    private func slider(_ title: String, _ value: Double, _ range: ClosedRange<Double>, set: @escaping @MainActor (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, labelWidth: 104, format: { String(format: "%.2f", $0) }, change: set)
    }
}

// MARK: - Lens

struct LensPanel: View {
    private static let lenses = [(24.0, "Wide"), (35, "Natural"), (50, "Normal"), (85, "Portrait"), (135, "Close")]
    let editor: DocumentEditorState
    @State private var problem: String?

    var body: some View {
        let camera = editor.editorCamera
        StudioPanelFrame("Lens and Angle", subtitle: "How the scene is framed in this window.", width: 372) {
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption("Lens")
                HStack(spacing: 6) {
                    ForEach(Self.lenses.indices, id: \.self) { index in
                        let lens = Self.lenses[index]
                        let chosen = !camera.isOrthographic && abs(camera.focalLengthMM - lens.0) < 1
                        LensButton(length: Int(lens.0), name: lens.1, chosen: chosen) {
                            editor.editorCamera.isOrthographic = false
                            editor.editorCamera.focalLengthMM = lens.0
                            leaveShot()
                        }
                    }
                }
                Toggle("No perspective (parallel lines stay parallel)", isOn: Binding(
                    get: { camera.isOrthographic },
                    set: { editor.editorCamera.isOrthographic = $0; leaveShot() }))
                    .font(.system(size: 12))
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption("Angle")
                HStack(spacing: 6) {
                    wide("Three-Quarter") { angle(yaw: 0.62, pitch: 0.36) }
                    wide("Low") { angle(yaw: 0.42, pitch: 0.10) }
                    wide("Front") { editor.alignCamera(to: .front) }
                    wide("Top") { editor.alignCamera(to: .top) }
                }
                wide("Frame a Hero Shot for Me") { editor.applyHeroShot() }
                    .help("Picks a three-quarter angle and a film-like finish. You can undo the finish.")
                wide(editor.isTurntableActive ? "Stop Turning" : "Turn Around the Scene") { editor.toggleTurntable() }
            }
            Divider()
            quickViews
            Divider()
            Button("Save a List of All Cameras…") { editor.exportCameraList() }
                .help("Writes every scene camera, with its position and lens, to a JSON file")
        }
    }

    private func leaveShot() {
        editor.editorCamera.activeSceneCameraID = nil
        editor.persistEditorCamera()
        editor.reevaluateScene()
    }

    private func angle(yaw: Double, pitch: Double) {
        editor.editorCamera.activeSceneCameraID = nil
        editor.editorCamera.isOrthographic = false
        editor.editorCamera.yaw = yaw
        editor.editorCamera.pitch = pitch
        editor.frameVisibleScene()
    }

    private func wide(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).lineLimit(1).frame(maxWidth: .infinity) }
    }

    private var quickViews: some View {
        let views = editor.savedViews
        let canSave = editor.editorCamera.activeSceneCameraID == nil
        return VStack(alignment: .leading, spacing: 8) {
            StudioCaption("Quick Views")
            HStack(alignment: .top, spacing: 6) {
                ForEach(SavedEditorViews.slots, id: \.self) { slot in
                    let saved = views.entries.first { $0.slot == slot }
                    VStack(spacing: 3) {
                        wide(saved == nil ? "Save \(slot)" : "View \(slot)") {
                            attempt {
                                if let saved { try editor.recallSavedView(saved.id) }
                                else { try views.save(editor.editorCamera, named: views.suggestedName(for: slot), slot: slot) }
                            }
                        }
                        .disabled(saved == nil && !canSave)
                        .help(saved.map { "Go to \($0.name)" } ?? "Keep the current view in place \(slot)")
                        .accessibilityIdentifier("macpoly.savedViews.slot.\(slot)")
                        if let saved {
                            Button("Replace") { attempt { try views.update(saved.id, from: editor.editorCamera) } }
                                .buttonStyle(.link).font(.system(size: 11)).disabled(!canSave)
                                .accessibilityLabel("Replace \(saved.name) with the current view")
                        }
                    }
                }
            }
            if let text = problem ?? (canSave ? nil : "Leave the shot camera to save a view.") {
                Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        problem = nil
        do { try work() } catch { problem = error.localizedDescription }
    }
}

struct LensButton: View {
    let length: Int
    let name: String
    let chosen: Bool
    let action: () -> Void
    @Environment(\.studioColors) private var colors

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text("\(length)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                Text(name).font(.system(size: 10.5)).opacity(0.75)
            }
            .foregroundStyle(chosen ? colors.onAccent : .primary)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(chosen ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.07)),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(length) millimetres, \(name)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - Photo

struct PhotoPanel: View {
    @Bindable var desk: StudioPhotoDesk

    var body: some View {
        StudioPanelFrame("Take a Picture", subtitle: "Renders what you see now with real light and shadow.", width: 372) {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Size") {
                    Picker("Size", selection: $desk.resolution) {
                        Text("720p").tag(0); Text("1080p").tag(1); Text("4K").tag(2)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
                LabeledContent("Quality") {
                    Picker("Quality", selection: $desk.samples) {
                        Text("Draft").tag(32); Text("Good").tag(64); Text("High").tag(128); Text("Best").tag(256)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                }
                HStack(spacing: 8) {
                    Button { desk.takePhoto(copyToClipboard: false) } label: { Text("Save Picture…").frame(maxWidth: .infinity) }
                        .buttonStyle(.studioPrimary).controlSize(.large)
                    Button { desk.takePhoto(copyToClipboard: true) } label: { Text("Copy").frame(width: 70) }.controlSize(.large)
                }
                if let status = desk.status {
                    HStack(spacing: 6) {
                        if desk.isBusy { ProgressView().controlSize(.small) }
                        // All of it, because the end of a failure says what to do.
                        Text(status).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("macpoly.photo.status")
                    GraphicsResetLine(notice: desk.resetNotice)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                StudioCaption("More to Share").padding(.bottom, 2)
                StudioActionRow(title: "Turntable Movie", detail: "One full turn around the scene, as MP4", symbol: "rotate.3d") { desk.exportTurntableMovie() }
                StudioActionRow(title: "Four Views", detail: "Front, three-quarter, side and raised in one picture", symbol: "square.grid.2x2") { desk.exportContactSheet() }
                StudioActionRow(title: "Web Page", detail: "A page with the picture and scene details", symbol: "safari") { desk.exportWebPage() }
                StudioActionRow(title: "Everything", detail: "Project, 3D models and a picture in one folder", symbol: "shippingbox") { desk.exportAllFormats() }
            }
        }
        .disabled(desk.isBusy)
    }
}

// MARK: - Editing helpers

struct SoftSelectPanel: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        StudioPanelFrame("Soft Select", subtitle: "Nearby points follow the ones you move, less and less with distance.", width: 320) {
            Toggle("Soft Select", isOn: $editor.proportionalEditingEnabled).toggleStyle(.switch).labelsHidden()
        } content: {
            StudioSlider(title: "Reach", value: editor.proportionalRadius, range: 0.05...5, format: { String(format: "%.2f m", $0) }) {
                editor.proportionalRadius = $0
            }
            LabeledContent("Shape") {
                Picker("Shape", selection: $editor.proportionalFalloff) {
                    ForEach(FalloffMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden().frame(width: 150)
            }
            HStack(spacing: 5) {
                StudioKeycap("O"); Text("on or off")
                StudioKeycap("[").padding(.leading, 8); StudioKeycap("]"); Text("change reach")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

struct ViewOptionsPanel: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        StudioPanelFrame("View Options", width: 320) {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Show edges on top of surfaces", isOn: $editor.overlayOptions.showWireframeOverlay)
                Toggle("Show physics shapes, joints, pins and forces", isOn: $editor.overlayOptions.showPhysics)
                    .help("Collision shapes and pinned points of the selection, and the joints, forces and hidden emitters of the scene. Renders and exports never show them.")
                    .accessibilityIdentifier("macpoly.viewOptions.physics")
                HStack {
                    Toggle("See and select through objects", isOn: Binding(
                        get: { editor.xRayEnabled }, set: { editor.xRayEnabled = $0; editor.reevaluateScene() }))
                    StudioKeycap("⌥Z")
                }
                Toggle("Show node editor", isOn: $editor.isNodeEditorOpen)
                    .accessibilityIdentifier("macpoly.toolbar.nodesToggle")
                Toggle("Show performance numbers", isOn: Binding(
                    get: { editor.showDiagnosticsPanel },
                    set: { editor.showDiagnosticsPanel = $0; editor.preferences.showDiagnosticsPanel = $0 }))
                LabeledContent("Smoothness while moving") {
                    Picker("Smoothness", selection: $editor.viewportDetailMode) {
                        ForEach(ViewportDetailMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                }
                .help("Adaptive simplifies smooth surfaces while you move the view. Full Quality always shows render detail.")
                .accessibilityIdentifier("macpoly.viewport.detail")
                Divider()
                HStack {
                    Button("Quick Menu") { editor.togglePieMenu() }
                        .help("Opens the round tool menu at the pointer")
                    StudioKeycap("Q")
                    Spacer()
                }
            }
            .font(.system(size: 12))
        }
    }
}

struct ProblemsPanel: View {
    let editor: DocumentEditorState
    let close: () -> Void

    private var items: [DiagnosticItem] {
        let all = editor.diagnostics.filter { !Self.isNote($0) } + editor.diagnostics.filter(Self.isNote)
        guard let chosen = editor.selectedDiagnostic, let first = all.first(where: {
            $0.id == chosen.id || ($0.code == chosen.code && $0.targetEntity == chosen.targetEntity && $0.severity == chosen.severity)
        }) else { return all }
        return [first] + all.filter { $0.id != first.id }
    }

    private static func isNote(_ item: DiagnosticItem) -> Bool { item.severity == .info || item.code == SurfacePreflight.limitCode }

    private func symbol(_ item: DiagnosticItem) -> (image: String, color: Color, name: String) {
        if item.severity == .error { return ("xmark.octagon.fill", .red, "Problem") }
        return Self.isNote(item) ? ("info.circle.fill", .secondary, "Note") : ("exclamationmark.triangle.fill", .orange, "Warning")
    }

    private var subtitle: String {
        if editor.diagnostics.isEmpty { return "No problems found." }
        return editor.diagnostics.allSatisfy(Self.isNote) ? "No problems found. Good to know:" : "Things to look at before you deliver."
    }

    var body: some View {
        StudioPanelFrame("Scene Check", subtitle: subtitle, width: 420) {
            if !items.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(items, id: \.id) { item in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: symbol(item).image)
                                    .foregroundStyle(symbol(item).color)
                                    .accessibilityLabel(symbol(item).name)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.message).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                    if let action = item.suggestedAction {
                                        Text(action).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(item.code).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 4)
                                if item.targetEntity != nil {
                                    VStack(alignment: .trailing, spacing: 5) {
                                        Button("Show") { editor.revealDiagnostic(item); close() }.controlSize(.small)
                                        if item.code == InsideOutCheck.code, let id = item.targetEntity.flatMap(ObjectID.init(uuidString:)) {
                                            Button("Turn Right Side Out") { editor.turnRightSideOut([id]) }
                                                .controlSize(.small).fixedSize()
                                                .help("Turns the inside out parts, also in the object's levels of detail. The shape stays the same.")
                                                .accessibilityIdentifier("macpoly.diagnostics.turnRightSideOut")
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            HStack {
                Button("Info and Reports…") { close(); editor.executeCommand(id: "view.infoReports") }
                    .accessibilityIdentifier("macpoly.diagnostics.info")
                Spacer()
                Button("Copy Details") { editor.copyRawDiagnosticsToPasteboard() }
                    .accessibilityIdentifier("macpoly.diagnostics.copyRaw")
            }
        }
    }
}

// MARK: - Saved views

struct SavedViewsPopover: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingName: Bool
    @State private var draft: Draft?
    @State private var name = ""
    @State private var error: String?

    private enum Draft { case save, rename(UUID) }
    private var views: SavedEditorViews { editor.savedViews }
    private var canCapture: Bool { editor.editorCamera.activeSceneCameraID == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Saved Views").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Save Current View…", systemImage: "plus") {
                    begin(.save, name: views.suggestedName())
                }
                .disabled(!canCapture || draft != nil || views.entries.count >= SavedEditorViews.limit)
                .accessibilityIdentifier("macpoly.savedViews.add")
            }
            Text("Keep an angle you like and return to it later. Views stay on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !canCapture {
                Button("Leave the Shot Camera") { editor.toggleActiveSceneCameraView() }
            } else if views.entries.count >= SavedEditorViews.limit {
                Text("Delete a view to save another.").font(.caption)
            }
            if let draft {
                HStack {
                    TextField("View name", text: $name)
                        .focused($editingName)
                        .onSubmit { submit(draft) }
                        .accessibilityIdentifier("macpoly.savedViews.name")
                    Button("Cancel") { self.draft = nil; error = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { submit(draft) }
                        .buttonStyle(.studioPrimary)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("macpoly.savedViews.save")
                }
            }
            if !views.entries.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(views.entries) { view in entry(view) }
                    }
                }
                .frame(height: min(280, 37 * CGFloat(views.entries.count)))
                .disabled(draft != nil)
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private func entry(_ view: SavedEditorViews.Entry) -> some View {
        HStack(spacing: 6) {
            Button {
                perform { try editor.recallSavedView(view.id); dismiss() }
            } label: {
                Label(view.name, systemImage: view.camera.isOrthographic ? "cube.transparent" : "cube")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Recall \(view.name)")
            .accessibilityIdentifier("macpoly.savedViews.recall.\(view.id)")
            if let slot = view.slot {
                Text("Quick \(slot)").font(.caption).foregroundStyle(.secondary)
            }
            Menu {
                Button("Rename…") { begin(.rename(view.id), name: view.name) }
                Button("Update from Current View") {
                    perform { try views.update(view.id, from: editor.editorCamera) }
                }
                .disabled(!canCapture)
                Divider()
                Button("Delete Saved View", role: .destructive) {
                    perform { try views.delete(view.id) }
                }
            } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("Actions for \(view.name)")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func begin(_ draft: Draft, name: String) {
        self.name = name
        self.draft = draft
        error = nil
        editingName = true
    }

    private func submit(_ draft: Draft) {
        perform {
            switch draft {
            case .save: try views.save(editor.editorCamera, named: name)
            case .rename(let id): try views.rename(id, to: name)
            }
            self.draft = nil
        }
    }

    private func perform(_ operation: () throws -> Void) {
        error = nil
        do { try operation() } catch { self.error = error.localizedDescription }
    }
}
