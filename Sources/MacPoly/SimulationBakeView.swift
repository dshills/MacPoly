import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal

private enum BakeMode: String, CaseIterable, Sendable {
    case rigid = "Rigid bodies"
    case cloth = "Cloth"
    case soft = "Soft body"
    case particles = "Particles"
    case groom = "Hair guides"
    case liquid = "Liquid tank"
    case gas = "Smoke and fire"

    var solid: SolidMode? {
        switch self {
        case .rigid: .rigid
        case .cloth: .cloth
        case .soft: .soft
        case .particles: .particles
        case .groom: .groom
        case .liquid, .gas: nil
        }
    }
}

private struct BakeParameters: Equatable, Sendable {
    var mode = BakeMode.rigid
    var options = SimulationBakeOptions(substeps: 4)
    var frame = 48
    var quotaMiB = 512
    var seed: UInt64 = 42
    var gravity = 9.81
    var wind = 0.0
    var damping = 0.01
    var stiffness = 0.92
    var pinTop = 0.05
    var iterations = 8
    var selfCollision = true
    var resolution = 16
    var noise = GasDetailSettings()
    var viscosity = 0.001
    var buoyancy = 1.5
    var burnRate = 0.5
    var turbulence = 0.42
    var obstacle = true
    var collider: ObjectID?
    var radial = 0.0
    var vortex = 0.0
    var tether = false
    var tetherDistance = 1.0

    func directory(_ documentID: DocumentID) -> URL {
        URL.cachesDirectory.appending(path: "MacPoly/Simulation/\(documentID)/\(mode.rawValue)")
    }

    func fluidSettings() -> FluidSettings {
        var value = mode == .gas ? FluidSettings.plume(resolution: resolution) : .tank(resolution: resolution)
        value.seed = seed
        value.gravity = gravity
        value.viscosity = viscosity
        if mode == .gas {
            value.buoyancy = buoyancy
            value.burnRate = burnRate
            value.turbulence = turbulence
        }
        if !obstacle { value.collider = []; value.colliderRadius = 0 }
        return value
    }
}

private enum BakeAction: Sendable { case bake, read, invalidate, clear, bakeNoise, readNoise, freeNoise, recallNoise }

private struct BakeResult: Sendable {
    let message: String
    var commands: [DocumentCommand] = []
    var fluid: FluidState?
    var noise: GasDetailState?
    var recalled: GasDetailSettings?
    var picture: Data?
    var hasVolume: Bool { fluid != nil || noise != nil }
}

private struct BakeRequest: Sendable {
    let snapshot: DocumentSnapshot
    let active: ObjectID?
    let clip: ClipID?
    let parameters: BakeParameters
    let action: BakeAction

    func run(progress: @Sendable (SimulationProgress) -> Void) throws -> BakeResult {
        let p = parameters
        guard (0...100_000).contains(p.frame), (1...32_768).contains(p.quotaMiB) else {
            throw SimulationCacheError("Choose frame 0–100000 and a disk quota of 1–32768 MiB.")
        }
        let cache = try SimulationCache(directory: p.directory(snapshot.documentID), diskQuotaBytes: p.quotaMiB << 20)
        switch action {
        case .recallNoise:
            return BakeResult(message: "Restored noise controls.", recalled: try cache.cachedGasNoiseSettings())
        case .freeNoise:
            try cache.gasNoiseCache().clear()
            return BakeResult(message: "Freed noise. Base gas frames are unchanged.")
        case .clear:
            if p.mode == .gas { try cache.gasNoiseCache().clear() }
            try cache.clear()
            return BakeResult(message: "Cleared the \(p.mode.rawValue.lowercased()) cache for this document.")
        case .invalidate:
            if p.mode == .gas { try cache.gasNoiseCache().invalidate(from: p.frame) }
            try cache.invalidate(from: p.frame)
            return BakeResult(message: "Removed cached frames from \(p.frame) onward.")
        default: break
        }
        func solve<S: SimulationSolver>(_ solver: S) throws -> (S.State,String) {
            if case .read = action {
                return (try cache.read(solver,frame: p.frame,options: p.options),"Loaded frame \(p.frame) from disk.")
            }
            let result = try cache.bake(solver,through: p.frame,options: p.options,progress: progress)
            let report = result.statistics
            let disk = ByteCountFormatter.string(fromByteCount: Int64(report.diskBytes),countStyle: .file)
            let prefix = report.restoredFrame.map { "Resumed at \($0). " } ?? ""
            return (result.state, "\(prefix)Computed \(report.computedFrames) frames. Evicted \(report.evictedFrames). \(disk) on disk.")
        }
        if let mode = p.mode.solid {
            var ids = snapshot.objectOrder.filter { id in
                guard let obj = snapshot.objects[id] else { return false }
                return obj.parentID == nil && obj.viewportVisible && obj.kind.meshData != nil
            }
            if mode != .rigid {
                guard let active, let index = ids.firstIndex(of:active) else {
                    throw SimulationCacheError("Select a visible top-level mesh to simulate.")
                }
                ids.remove(at:index)
                ids.insert(active,at:0)
            }
            var settings = SolidSettings(gravity:[0,-p.gravity,0],wind:[p.wind,0,0],damping:p.damping,
                stiffness:p.stiffness,iterations:p.iterations,selfCollision:p.selfCollision,
                pinTopFraction:p.pinTop,seed:p.seed)
            settings.radialForce = p.radial
            settings.vortexForce = p.vortex
            var scene = snapshot
            var keys: [ColliderKey] = []
            var bodies: [RigidBodyConfig] = []
            if let collider = p.collider {
                guard let clip, ids.contains(collider), mode == .rigid || ids.first != collider else {
                    throw SimulationCacheError("Choose a different visible collider and an active animation clip.")
                }
                bodies = [RigidBodyConfig(objectID:collider,isStatic:true)]
                for frame in 0...p.frame {
                    try Task.checkCancellation()
                    let pose = AnimationEvaluator.evaluate(snapshot:snapshot,clipID:clip,frame:frame)
                    guard let position = pose.objectTransforms[collider]?.translation else {
                        throw SimulationCacheError("Missing animated collider transform.")
                    }
                    if frame == 0 { scene.objects[collider]?.transform.translation = position }
                    else { keys.append(ColliderKey(collider,frame:frame,translation:position)) }
                }
            }
            if mode == .rigid && p.tether {
                guard let active, ids.contains(active), active != p.collider, p.tetherDistance > 0,
                      let position = scene.objects[active]?.transform.translation else {
                    throw SimulationCacheError("Choose an active dynamic body and a positive tether length.")
                }
                settings.joints = [.init(first:active,anchor:position + SIMD3(p.tetherDistance,0,0),distance:p.tetherDistance)]
            }
            let solver = try SolidSolver(snapshot:scene,objectIDs:ids,mode:mode,settings:settings,
                                         bodies:bodies,colliderKeys:keys)
            let (state,message) = try solve(solver)
            let detail = String(format:"%d contacts · %.5g J · pin drift %.4g mm",
                                state.contacts,state.kineticEnergy,1000 * state.maxPinDrift)
            return BakeResult(message:message + "\n" + detail,commands:try solver.commands(for:state))
        }
        let fluid = try FluidSimulation(settings:p.fluidSettings())
        if action == .bakeNoise || action == .readNoise {
            let bake = try GasDetailBake(base: cache, fluid: fluid, settings: p.noise)
            let state: GasDetailState
            let message: String
            if action == .readNoise {
                state = try bake.read(frame: p.frame, options: p.options)
                message = "Loaded noise frame \(p.frame)."
            } else {
                let output = try bake.bake(through: p.frame, options: p.options, progress: progress)
                state = output.state
                let stats = output.statistics
                let resumed = stats.restoredFrame.map { "Resumed at \($0). " } ?? ""
                let size = ByteCountFormatter.string(fromByteCount: Int64(stats.diskBytes), countStyle: .file)
                message = "\(resumed)Computed \(stats.computedFrames) noise frames. \(size) on disk."
            }
            try Task.checkCancellation()
            let preview = try state.volume().preview(width: 360, height: 240)
            return BakeResult(message: "\(message)\n\(state.resolution)³ · base frames unchanged.",
                              noise: state, picture: try CompositeIO.png(preview))
        }
        let (state,message) = try solve(fluid)
        try Task.checkCancellation()
        let metrics = state.metrics
        let detail = p.mode == .liquid
            ? String(format:"Liquid volume %.5f m³",metrics.liquidVolumeM3)
            : String(format:"Smoke centroid %.4f m",metrics.smokeCentroidY)
        let info = String(format:"%@ · %d active cells · divergence %.5g", detail, metrics.activeCells, metrics.maxDivergence)
        let preview = try state.preview(width: 360,height: 240)
        return BakeResult(message:message + "\n" + info,fluid:state,picture:try CompositeIO.png(preview))
    }
}

struct SimulationBakeView: View {
    let editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var settings = BakeParameters()
    @State private var status = "Bake a range or read a previously saved frame."
    @State private var task: Task<Void,Never>?
    @State private var progress: Double = 0
    @State private var result: BakeResult?
    @State private var sourceRevision: UInt64?
    @State private var clearPrompt = false
    @State private var freeNoisePrompt = false
    @State private var runID = UUID()

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label("Simulation Cache",systemImage:"waveform.path.ecg").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(alignment:.top,spacing:18) {
                ScrollView {
                    Form {
                    Picker("Solver",selection:$settings.mode) {
                        ForEach(BakeMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                    TextField("Frame",value:$settings.frame,format:.number)
                    TextField("Frames per second",value:$settings.options.fps,format:.number)
                    TextField("Time scale",value:$settings.options.timeScale,format:.number)
                    Stepper("Substeps · \(settings.options.substeps)",value:$settings.options.substeps,in:1...128)
                    TextField("Seed",value:$settings.seed,format:.number)
                    TextField("Gravity (m/s²)",value:$settings.gravity,format:.number)
                    if settings.mode.solid != nil { solids } else { fluids }
                    Divider()
                    TextField(settings.mode == .gas ? "MiB per cache" : "Disk quota (MiB)",
                              value:$settings.quotaMiB,format:.number)
                    TextField("Checkpoint interval",value:$settings.options.checkpointInterval,format:.number)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .frame(width:300)
                .disabled(task != nil)
                VStack(alignment:.leading,spacing:12) {
                    if let data = result?.picture, let preview = NSImage(data:data) {
                        Image(nsImage:preview).resizable().scaledToFit().frame(width:360,height:240)
                    } else {
                        guidance.frame(width:360,alignment:.leading)
                    }
                    ProgressView(value:progress,total:1)
                    Text(status).font(.callout).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    Spacer()
                    HStack {
                        if task != nil { Button("Cancel Bake") { task?.cancel() } }
                        else {
                            Button("Bake Through Frame") { run(.bake) }.buttonStyle(.borderedProminent)
                            Button("Read Frame") { run(.read) }
                        }
                    }
                    if settings.mode == .gas {
                        HStack {
                            Button("Bake Noise") { run(.bakeNoise) }
                                .accessibilityIdentifier("macpoly.simulation.bakeNoise")
                            Button("Read Noise") { run(.readNoise) }
                            Button("Free Noise…") { freeNoisePrompt = true }
                        }.disabled(task != nil)
                    }
                    HStack {
                        Button("Invalidate From Frame") { run(.invalidate) }
                        Button("Clear Cache…") { clearPrompt = true }
                    }.disabled(task != nil)
                }.frame(width:360,alignment:.leading)
            }
            Divider()
            HStack {
                Text("Applying one frame creates a single undoable edit.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if result?.hasVolume == true { Button("Export Volume…") { exportVolume() }.disabled(task != nil) }
                Button(result?.hasVolume == true ? "Add Surface" : "Apply Frame") { apply() }
                    .disabled(task != nil || (result?.hasVolume != true && result?.commands.isEmpty != false))
            }
        }
        .padding(20)
        .frame(width:730,height:620)
        .onChange(of:settings) { _,_ in
            result = nil
            progress = 0
            status = "Read a matching cached frame or bake with these settings."
        }
        .onChange(of:settings.mode) { _,_ in settings.collider = nil }
        .onDisappear { runID = UUID(); task?.cancel() }
        .confirmationDialog("Clear the cache for this solver and document?",isPresented:$clearPrompt) {
            Button("Clear Cache",role:.destructive) { run(.clear) }
        }
        .confirmationDialog("Free noise and retain the base gas bake?", isPresented: $freeNoisePrompt) {
            Button("Free Noise", role: .destructive) { run(.freeNoise) }
        }
        .accessibilityIdentifier("macpoly.simulation.bake")
    }

    @ViewBuilder private var guidance: some View {
        if settings.mode == .rigid {
            Text("Visible top-level meshes take part in the rigid-body simulation.")
        } else if settings.mode.solid != nil {
            Text("The active mesh is simulated. Other visible top-level meshes act as colliders.")
            if settings.mode == .groom { Text("The active mesh needs a groom.") }
        } else if let solver = try? FluidSimulation(settings:settings.fluidSettings()) {
            let amount = Int64(solver.estimatedCheckpointBytes) * Int64(min(100_000,max(0,settings.frame)) + 1)
            let size = ByteCountFormatter.string(fromByteCount:amount,countStyle:.file)
            Text("The two-meter domain is centered above the origin.")
            Text("Estimated upper bound for all frames · \(size)")
        }
        Text("The initial state is frame 0. Under disk pressure the cache removes older frames before periodic checkpoints.")
            .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private var solids: some View {
        TextField("Wind X",value:$settings.wind,format:.number)
        TextField("Damping",value:$settings.damping,format:.number)
        TextField("Radial force",value:$settings.radial,format:.number)
        TextField("Vortex force",value:$settings.vortex,format:.number)
        if settings.mode == .rigid {
            Toggle("Tether active body",isOn:$settings.tether)
            if settings.tether { TextField("Length (m)",value:$settings.tetherDistance,format:.number) }
        }
        if editor.activeClip != nil {
            Picker("Animated collider",selection:$settings.collider) {
                Text("None").tag(ObjectID?.none)
                ForEach(editor.snapshot.objectOrder,id:\.self) { id in
                    if let object = editor.snapshot.objects[id], object.parentID == nil, object.viewportVisible,
                       object.kind.meshData != nil, settings.mode == .rigid || id != editor.selection.activeObjectID {
                        Text(object.name).tag(Optional(id))
                    }
                }
            }.help("Sample the clip’s local translation at each numbered frame. The collider keeps its initial rotation and scale.")
        }
        TextField("Stiffness",value:$settings.stiffness,format:.number)
        Stepper("Iterations · \(settings.iterations)",value:$settings.iterations,in:1...64)
        if settings.mode != .rigid {
            TextField("Pinned top fraction",value:$settings.pinTop,format:.number)
            Toggle("Self collision",isOn:$settings.selfCollision)
        }
    }

    @ViewBuilder private var fluids: some View {
        Stepper("Resolution · \(settings.resolution)³",value:$settings.resolution,in:8...64,step:4)
        TextField("Viscosity",value:$settings.viscosity,format:.number)
        if settings.mode == .gas {
            TextField("Buoyancy",value:$settings.buoyancy,format:.number)
            TextField("Turbulence",value:$settings.turbulence,format:.number)
            TextField("Burn rate",value:$settings.burnRate,format:.number)
            Divider()
            Text("Gas detail").font(.headline)
            Text("Bake through the frame first. Noise uses a separate cache and reads all base gas frames.")
                .font(.caption).foregroundStyle(.secondary)
            Stepper("Noise scale · \(settings.noise.factor)×", value: $settings.noise.factor, in: 2...4)
            TextField("Noise strength", value: $settings.noise.strength, format: .number)
            TextField("Size (base cells)", value: $settings.noise.wavelength, format: .number)
            TextField("Renewal per second", value: $settings.noise.renewal, format: .number)
            TextField("Noise seed", value: $settings.noise.seed, format: .number)
            Button("Restore Cached Noise Settings") { run(.recallNoise) }
            if let n = try? settings.noise.resolution(for: settings.fluidSettings()) {
                let bytes = ByteCountFormatter.string(fromByteCount: Int64(n*n*n*32+8), countStyle: .file)
                Text("\(n)³ · \(bytes) per noise frame").font(.caption)
            } else {
                Text("Limit the fine grid to 96³, strength to 0–2, size to 1–8 and renewal to 0–10.")
                    .font(.caption).foregroundStyle(.orange)
            }
        } else { Toggle("Moving obstacle",isOn:$settings.obstacle) }
    }

    private func run(_ action: BakeAction) {
        let request = BakeRequest(snapshot:editor.snapshot,active:editor.selection.activeObjectID,
                                  clip:editor.activeClip?.id,parameters:settings,action:action)
        result = nil
        sourceRevision = editor.snapshot.revision
        progress = 0
        status = "Checking cached frames…"
        let id = UUID()
        runID = id
        let worker = Task.detached(priority:.userInitiated) {
            try request.run { step in
                Task { @MainActor in
                    guard runID == id else { return }
                    progress = Double(step.frame + 1) / Double(step.target + 1)
                    status = "Frame \(step.frame) of \(step.target)"
                }
            }
        }
        task = Task {
            defer { task = nil; runID = UUID() }
            do {
                let output = try await withTaskCancellationHandler(operation:{ try await worker.value },
                                                                   onCancel:{ worker.cancel() })
                try Task.checkCancellation()
                status = output.message
                if let recalled = output.recalled { settings.noise = recalled }
                result = output
                progress = 1
            } catch is CancellationError {
                status = "Stopped. Completed frames are available to resume."
            } catch { status = error.localizedDescription }
        }
    }

    private func apply() {
        guard let result, sourceRevision == editor.snapshot.revision else {
            status = "The document changed. Read or bake the current frame again."
            return
        }
        if result.hasVolume {
            do {
                guard let mesh = try result.noise?.surfaceMesh() ?? result.fluid?.surfaceMesh() else { return }
                let name = editor.makeUniqueName("\(settings.mode.rawValue) \(settings.frame)")
                let object = SceneObject(name:name,collectionID:editor.snapshot.rootCollectionID,kind:.mesh(.init(meshID:mesh.meshID)))
                if editor.commit(.addObject(object:object,mesh:mesh,meshName:name)) { dismiss() }
            } catch { status = error.localizedDescription }
        } else if editor.commit(.batch(commands:result.commands,label:"Apply simulation frame \(settings.frame)")) {
            dismiss()
        }
    }

    private func exportVolume() {
        guard let result, result.hasVolume else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "frame-\(settings.frame).mpvolume"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        task = Task {
            defer { task = nil }
            do {
                try await Task.detached(priority:.userInitiated) {
                    let volume = try result.noise?.volume() ?? result.fluid?.volume()
                    try volume?.write(to:url)
                }.value
                status = "Saved \(url.lastPathComponent)"
            } catch { status = error.localizedDescription }
        }
    }
}
