import AppKit
import CryptoKit
import SwiftUI
import simd
import PolyCore
import PolyEvaluation
import PolyMetal

private enum PlateView: String, CaseIterable {
    case original = "Plate"
    case rectified = "Rectified"
    case stabilized = "Stabilized"
    case matte = "Matte"
}

private struct TrackedPlate: Sendable {
    let url: URL
    let digest: String
    let frame: Int
    let image: LinearFilm
    let preview: Data

    static func load(url: URL, frame: Int, rate: RationalRate, knownDigest: String? = nil) async throws -> Self {
        let digest: String
        if let knownDigest { digest = knownDigest }
        else {
            let reader = try FileHandle(forReadingFrom:url)
            defer { try? reader.close() }
            var hash = SHA256()
            while let block = try reader.read(upToCount:1<<20), !block.isEmpty {
                try Task.checkCancellation()
                hash.update(data:block)
            }
            digest = Data(hash.finalize()).base64EncodedString()
        }
        let source = try await SequenceMedia.frame(from:url,index:frame,rate:rate)
        let film = SequenceMedia.film(width:source.width,height:source.height,pixels:try SequenceMedia.pixels(source))
        return Self(url:url,digest:digest,frame:frame,image:film,preview:try CompositeIO.png(film))
    }
}

/// All edits stay in the draft until the user saves the tracks or applies a
/// solved animation. Reopening requires an explicit plate selection.
struct TrackingWorkspaceView: View {
    let editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TrackingProject
    @State private var plate: TrackedPlate?
    @State private var selected: UUID?
    @State private var first = 0
    @State private var last = 239
    @State private var frame = 0
    @State private var search = 8
    @State private var radius = 5
    @State private var numerator: Int
    @State private var denominator: Int
    @State private var mode: PlateView = .original
    @State private var preview: Data?
    @State private var output: LinearFilm?
    @State private var status = "Open a local plate or import a survey."
    @State private var job: Task<Void,Never>?
    @State private var request = UUID()
    @State private var objectMotion = false
    @State private var solution: [TrackingPose] = []
    @State private var target: ObjectID?
    @State private var solvingRevision: UInt64?
    @State private var drawing = false
    @State private var drawingMask: LinearFilm?
    @State private var editingMask = false
    @State private var points: [SIMD2<Double>] = []
    @State private var feather = 3.0
    @State private var opacity = 1.0
    @State private var useWarp = true
    @State private var maskID: UUID?
    @State private var replacePlate = false
    @State private var markerDrag: UUID?
    @State private var pixelEntry: PlatePixelEntry?
    @FocusState private var pixelButton: Bool

    init(editor: DocumentEditorState) {
        self.editor = editor
        let existing = editor.snapshot.tracking
        let rate = existing?.rate ?? (try! RationalRate(24))
        _draft = State(initialValue:existing ?? TrackingProject(camera:.init(width:640,height:480,focal:640),rate:rate))
        _numerator = State(initialValue:rate.numerator)
        _denominator = State(initialValue:rate.denominator)
    }

    var body: some View {
        VStack(spacing:0) {
            header.padding(12)
            Divider()
            HSplitView {
                VStack(spacing:10) {
                    Picker("View",selection:$mode) {
                        ForEach(PlateView.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().disabled(editingMask)
                    plateArea
                    frameControls.disabled(editingMask)
                }.padding(12).frame(minWidth:510)
                ScrollView {
                    VStack(alignment:.leading,spacing:15) {
                        markerSettings
                        solveSettings
                        maskSettings
                    }.padding(14)
                }.frame(minWidth:290,idealWidth:315,maxWidth:370)
            }.disabled(job != nil)
            Divider()
            HStack {
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { cancel() }.keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Stop tracking operation")
                }
                Text(status).font(.callout).lineLimit(3).textSelection(.enabled)
                Spacer()
                Button("Save Tracks") { if editor.commit(.setTracking(draft)) { dismiss() } }
                    .disabled(job != nil || editingMask)
                Button("Apply Motion") { apply() }.buttonStyle(.borderedProminent)
                    .disabled(job != nil || solution.isEmpty || editingMask)
            }.padding(12)
        }
        .controlSize(.small)
        .frame(minWidth:900,idealWidth:1120,minHeight:610,idealHeight:730)
        .onChange(of:draft) { _,_ in
            solution = []
            if mode != .original { mode = .original }
        }
        .onChange(of:objectMotion) { _,_ in solution = [] }
        .onChange(of:first) { _,_ in solution = [] }
        .onChange(of:last) { _,_ in solution = [] }
        .onChange(of:mode) { _,_ in refresh() }
        .onDisappear { cancel() }
        .sheet(item: $pixelEntry, onDismiss: { pixelButton = true }) { entry in
            PlatePixelForm(entry: entry, width: draft.camera.width, height: draft.camera.height) { point in
                guard plate?.frame == entry.frame else {
                    status = "The plate changed. Reopen pixel entry."
                    return
                }
                switch entry.kind {
                case .point:
                    guard editingMask else { return }
                    points.append(point)
                    status = "Added point \(points.count) at \(point.x), \(point.y)."
                case .add:
                    var marker = TrackingMarker(name: "Marker \(draft.markers.count + 1)")
                    marker.put(.init(frame: entry.frame, pixel: point))
                    draft.markers.append(marker)
                    selected = marker.id
                case .correct(let id):
                    guard let index = draft.markers.firstIndex(where: { $0.id == id }) else { return }
                    draft.markers[index].put(.init(frame: entry.frame, pixel: point))
                }
            }
        }
        .sheet(isPresented:$drawing) {
            let camera = draft.camera
            let pose = objectMotion ? draft.initialCamera :
                (solution.first(where:{ $0.frame == plate?.frame })?.transform ?? draft.initialCamera)
            DrawingStudioView(plate:plate?.image,matte:drawingMask,frame:plate?.frame ?? frame,
                project:{ try camera.project($0,pose:pose) },
                unproject:{ try camera.unproject($0,pose:pose) },editor:editor)
        }
        .confirmationDialog("Replace this draft and its marker data?",isPresented:$replacePlate) {
            Button("Open Different Plate",role:.destructive) { open(reconnect:false) }
        }
        .accessibilityIdentifier("macpoly.tracking")
    }

    private var header: some View {
        HStack {
            Label("Tracking",systemImage:"viewfinder").font(.headline)
            Button("Open Plate…") {
                if draft.markers.isEmpty && draft.masks.isEmpty { open(reconnect:false) }
                else { replacePlate = true }
            }
            if !draft.sourceDigest.isEmpty || !draft.markers.isEmpty { Button("Reconnect…") { open(reconnect:true) } }
            Menu("File") {
                Button("Import Survey…") { transfer(importing:true) }
                Button("Export Survey…") { transfer(importing:false) }
                Button("Export Current View…") { exportView() }.disabled(output == nil)
            }
            Text(draft.sourceName).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button("Draw Overlay…") { openDrawing() }.disabled(plate == nil)
            if !editingMask && job == nil {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityHint("Discard unsaved tracking changes")
            }
        }.disabled(job != nil || editingMask)
    }

    private var frameControls: some View {
        VStack {
            HStack {
                Text("Frame")
                TextField("Frame",value:$frame,format:.number).frame(width:55).onSubmit { loadFrame() }
                Stepper("Frame",value:$frame,in:0...10_000_000).labelsHidden()
                Button("Load") { loadFrame() }
                Spacer()
                Text("Rate")
                TextField("Numerator",value:$numerator,format:.number.grouping(.never)).frame(width:68)
                Text("/")
                TextField("Denominator",value:$denominator,format:.number.grouping(.never)).frame(width:50)
                Button("Set") {
                    do {
                        let rate = try RationalRate(numerator,denominator)
                        guard (1...240).contains(rate.value) else { throw TrackingError("Use a rate from 1 to 240 fps.") }
                        draft.rate = rate
                        loadFrame()
                    } catch { status = error.localizedDescription }
                }.disabled(draft.markers.contains { $0.samples.count > 1 })
            }
            HStack {
                Text("Range")
                TextField("Reference",value:$first,format:.number).frame(width:55)
                Text("to")
                TextField("Last",value:$last,format:.number).frame(width:55)
                Spacer()
                Button("Track Range") { track() }.disabled(plate == nil || draft.markers.isEmpty)
                Button("Solve Motion") { solve() }
            }
        }.textFieldStyle(.roundedBorder)
    }

    private var plateArea: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let sx = size.width / Double(draft.camera.width)
            let sy = size.height / Double(draft.camera.height)
            let scale = min(sx,sy)
            let width = Double(draft.camera.width)*scale, height = Double(draft.camera.height)*scale
            ZStack {
                Color.black.opacity(0.86)
                if let preview, let image = NSImage(data:preview) {
                    ZStack {
                        Image(nsImage:image).resizable().frame(width:width,height:height)
                            .accessibilityLabel("\(mode.rawValue) at frame \(plate?.frame ?? frame)")
                            .accessibilityHint("Use Markers and Feathered masks for pixel coordinates.")
                        if mode == .original, let plate {
                            overlays(scale:scale,frame:plate.frame)
                        }
                    }
                    .frame(width:width,height:height)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { event in
                        guard mode == .original, !editingMask, let plate else { return }
                        let p = SIMD2(Double(event.location.x),Double(event.location.y))/scale
                        if markerDrag == nil {
                            let near = draft.markers.compactMap { marker -> (UUID,Double)? in
                                guard let sample = marker.sample(at:plate.frame) else { return nil }
                                return (marker.id,simd_distance(sample.pixel,p))
                            }.min { $0.1 < $1.1 }
                            if let near, near.1 * scale <= 9 { selected = near.0 }
                            else {
                                let marker = TrackingMarker(name:"Marker \(draft.markers.count+1)")
                                draft.markers.append(marker)
                                selected = marker.id
                            }
                            markerDrag = selected
                        }
                        guard let i = draft.markers.firstIndex(where:{ $0.id == markerDrag }) else { return }
                        draft.markers[i].put(.init(frame:plate.frame,pixel:p))
                    }.onEnded { event in
                        markerDrag = nil
                        guard mode == .original, editingMask else { return }
                        points.append(SIMD2(Double(event.location.x),Double(event.location.y))/scale)
                    })
                } else {
                    ContentUnavailableView("Plate offline",systemImage:"film",
                        description:Text("Open a movie or image. Reconnect a saved survey to its original plate."))
                        .foregroundStyle(.white)
                }
            }.clipShape(RoundedRectangle(cornerRadius:8))
        }
    }

    private func overlays(scale: Double, frame: Int) -> some View {
        Canvas { context,_ in
            func dot(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x:p.x*scale,y:p.y*scale) }
            func line(_ points: [SIMD2<Double>], close: Bool) {
                var path = Path()
                path.addLines(points.map(dot))
                if close { path.closeSubpath() }
                context.stroke(path,with:.color(.mint),lineWidth:1.5)
            }
            for mask in draft.masks {
                if let shape = try? mask.evaluated(in:draft,frame:frame) { line(shape.vertices,close:true) }
            }
            if !points.isEmpty { line(points,close:false) }
            for marker in draft.markers {
                guard let p = marker.sample(at:frame)?.pixel else { continue }
                let location = dot(p)
                let color: Color = !marker.enabled ? .gray : marker.id == selected ? .yellow : marker.heldOut ? .pink : .cyan
                let rect = CGRect(x:location.x-6,y:location.y-6,width:12,height:12)
                context.stroke(Path(rect),with:.color(color),lineWidth:2)
                context.fill(Path(ellipseIn:rect.insetBy(dx:4,dy:4)),with:.color(color))
                context.draw(Text(marker.name).font(.caption2).foregroundColor(color),
                             at:CGPoint(x:location.x+9,y:location.y),anchor:.leading)
            }
        }
    }

    private var markerSettings: some View {
        GroupBox("Markers · \(draft.markers.count)") {
            VStack(alignment:.leading,spacing:8) {
                Text("Click the plate to add a marker. Drag to correct its current sample. Pink markers measure accuracy.").foregroundStyle(.secondary)
                Stepper("Patch radius · \(radius) px",value:$radius,in:2...24)
                Stepper("Search · ±\(search) px",value:$search,in:1...64)
                if !draft.markers.isEmpty {
                    Picker("Marker",selection:$selected) {
                        Text("Select…").tag(UUID?.none)
                        ForEach(draft.markers) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                if let plate, mode == .original, !editingMask {
                    HStack {
                        Button("Add at Pixel…") {
                            pixelEntry = .init(frame: plate.frame, kind: .add)
                        }
                        .focused($pixelButton)
                        .disabled(draft.markers.count >= 4096)
                        .accessibilityIdentifier("macpoly.tracking.addPixel")
                        if let marker = draft.markers.first(where: { $0.id == selected }) {
                            Button("Set Sample…") {
                                pixelEntry = .init(frame: plate.frame, kind: .correct(marker.id),
                                                   point: marker.sample(at: plate.frame)?.pixel)
                            }
                            .accessibilityIdentifier("macpoly.tracking.setPixel")
                        }
                    }
                }
                if let i = draft.markers.firstIndex(where:{ $0.id == selected }) {
                    let marker = draft.markers[i]
                    let drivesMask = draft.masks.contains { $0.markerIDs.contains(marker.id) }
                    TextField("Name",text:$draft.markers[i].name)
                    HStack {
                        Toggle("Enabled",isOn:$draft.markers[i].enabled)
                            .disabled(drivesMask && marker.enabled)
                        Toggle("Hold out",isOn:$draft.markers[i].heldOut)
                            .disabled(drivesMask && !marker.heldOut)
                    }
                    if drivesMask {
                        Text("This marker drives a mask. Keep it enabled and included in the solve.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("\(marker.samples.count) samples")
                    if let frame = plate?.frame {
                        if let sample = marker.sample(at: frame) {
                            Text("Frame \(frame) · X \(sample.pixel.x) · Y \(sample.pixel.y) · confidence \(sample.confidence)")
                                .monospacedDigit().textSelection(.enabled)
                        } else {
                            Text("No sample at frame \(frame)")
                        }
                    }
                    if let position = Binding($draft.markers[i].position) {
                        Text(objectMotion ? "Local position (m)" : "World position (m)")
                        HStack {
                            ForEach(0..<3,id:\.self) { k in
                                TextField(["X","Y","Z"][k],value:position[k],format:.number)
                            }
                        }
                        Button("Clear 3D Position") { draft.markers[i].position = nil }
                    } else {
                        Button("Set 3D Position") { draft.markers[i].position = [0,0,-3] }
                    }
                    HStack {
                        Button("Drop Sample") { draft.markers[i].samples.removeAll { $0.frame == plate?.frame } }
                        Button("Delete Marker") {
                            draft.markers.remove(at:i)
                            selected = nil
                        }.disabled(drivesMask)
                    }
                }
            }.padding(6)
        }
    }

    private var solveSettings: some View {
        GroupBox("Calibration and motion") {
            VStack(alignment:.leading,spacing:8) {
                Picker("Solve",selection:$objectMotion) {
                    Text("Camera").tag(false)
                    Text("Active mesh").tag(true)
                }.pickerStyle(.segmented)
                HStack {
                    Text("Focal length (px)")
                    TextField("Focal",value:$draft.camera.focal,format:.number)
                }
                HStack {
                    Text("Principal")
                    TextField("Cx",value:$draft.camera.principal.x,format:.number)
                    TextField("Cy",value:$draft.camera.principal.y,format:.number)
                }
                HStack {
                    Text("Radial")
                    TextField("K1",value:$draft.camera.radial.x,format:.number)
                    TextField("K2",value:$draft.camera.radial.y,format:.number)
                }
                Button("Use Scene Camera") {
                    guard let id = editor.snapshot.renderSettings.activeCameraID, let scene = editor.snapshot.objects[id],
                          scene.parentID == nil, case .perspective(let focal)? = scene.kind.cameraData?.projection else {
                        status = "Choose a top-level perspective scene camera."
                        return
                    }
                    draft.initialCamera = Transform(translation:scene.transform.translation,rotation:scene.transform.rotation)
                    draft.camera.focal = focal*Double(draft.camera.width)/36
                }
                Button("Fit Lens at Reference") {
                    do {
                        draft.camera = try TrackingSolver.calibrate(draft,frame:first,pose:draft.initialCamera)
                        status = "Lens calibrated from surveyed points."
                    } catch { status = error.localizedDescription }
                }.disabled(objectMotion)
                Text("Use six or more surveyed markers. A mesh solve uses a fixed camera. Camera keys match the rectified plate.")
                    .foregroundStyle(.secondary)
            }.padding(6)
        }
    }

    private var maskSettings: some View {
        GroupBox("Feathered masks") {
            VStack(alignment:.leading,spacing:8) {
                Picker("Mask",selection:$maskID) {
                    Text("New mask").tag(UUID?.none)
                    ForEach(draft.masks) { Text($0.name).tag(Optional($0.id)) }
                }.disabled(editingMask)
                Toggle("Follow visible markers",isOn:$useWarp).disabled(maskID != nil)
                HStack {
                    Text("Feather (px)")
                    TextField("Feather",value:$feather,format:.number)
                }
                Slider(value:$opacity,in:0...1) { Text("Opacity") }
                if editingMask {
                    Text("Click the plate to place polygon corners in order. Keyframes must have matching vertex counts.")
                    if let plate {
                        Button("Add Point at Pixel…") {
                            pixelEntry = .init(frame: plate.frame, kind: .point)
                        }
                        .focused($pixelButton)
                        .disabled(mode != .original || points.count >= 4096)
                        .accessibilityIdentifier("macpoly.tracking.maskPixel")
                        Text("\(points.count) points on frame \(plate.frame)")
                        if let last = points.last { Text("Last point X \(last.x), Y \(last.y)") }
                    }
                    HStack {
                        Button("Undo Point") { _ = points.popLast() }
                        Button("Save Key") { finishMask() }.disabled(points.count < 3)
                        Button("Cancel") { editingMask = false; points = [] }
                            .keyboardShortcut(.cancelAction).accessibilityLabel("Discard mask points")
                    }
                } else {
                    HStack {
                        Button("Draw Key") { mode = .original; editingMask = true }.disabled(plate == nil)
                        if let maskID {
                            Button("Delete Mask") { draft.masks.removeAll { $0.id == maskID }; self.maskID = nil }
                        }
                    }
                }
            }.padding(6)
        }
    }

    private func finishMask() {
        guard let plate else { return }
        do {
            let frame = plate.frame
            var next = draft
            let id: UUID
            if let index = next.masks.firstIndex(where:{ $0.id == maskID }) {
                let mask = next.masks[index]
                let warp = mask.markerIDs.isEmpty ? nil : try TrackingWarp(project:draft,reference:mask.reference,
                                                                             frame:frame,markerIDs:mask.markerIDs)
                let base = try points.map { try warp?.map($0,inverse:true) ?? $0 }
                let key = MaskShape(frame:frame,vertices:base,feather:feather,opacity:opacity)
                next.masks[index].shapes.removeAll { $0.frame == frame }
                next.masks[index].shapes.append(key)
                next.masks[index].shapes.sort { $0.frame < $1.frame }
                id = mask.id
            } else {
                let ids = draft.markers.filter { $0.enabled && !$0.heldOut && $0.sample(at:frame) != nil }.map(\.id)
                guard !useWarp || !ids.isEmpty else { throw TrackingError("Add visible markers or disable tracking for this mask.") }
                let shape = MaskShape(frame:frame,vertices:points,feather:feather,opacity:opacity)
                let mask = TrackingMask(name:"Mask \(draft.masks.count+1)",reference:frame,
                                        markerIDs:useWarp ? ids : [], shapes:[shape])
                next.masks.append(mask)
                id = mask.id
            }
            try next.validate()
            draft = next
            maskID = id
            points = []
            editingMask = false
        } catch { status = error.localizedDescription }
    }

    private func cancel() {
        request = UUID()
        job?.cancel()
        job = nil
        status = "Stopped. The draft is unchanged."
    }

    private func perform<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T,
                                      complete: @escaping @MainActor (T) -> Void) {
        let token = UUID()
        request = token
        let worker = Task.detached(priority:.userInitiated) { try await operation() }
        job = Task {
            defer { if request == token { job = nil } }
            do {
                let value = try await withTaskCancellationHandler(operation:{ try await worker.value },
                                                                  onCancel:{ worker.cancel() })
                if request == token { complete(value) }
            } catch { if request == token { status = error.localizedDescription } }
        }
    }

    private func setPlate(_ plate: TrackedPlate) {
        self.plate = plate
        mode = .original
        frame = plate.frame
        preview = plate.preview
        output = plate.image
        status = "Showing frame \(plate.frame) · \(plate.image.width) × \(plate.image.height)"
    }

    private func open(reconnect: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rate = draft.rate, index = reconnect ? frame : 0
        status = "Reading plate…"
        perform({ try await TrackedPlate.load(url:url,frame:index,rate:rate) }) { loaded in
            if reconnect {
                guard draft.sourceDigest.isEmpty || loaded.digest == draft.sourceDigest, loaded.image.width == draft.camera.width,
                      loaded.image.height == draft.camera.height else {
                    status = "The source differs from this survey. Reconnect the exact original or start a new survey."
                    return
                }
                draft.sourceName = loaded.url.lastPathComponent
                draft.sourceDigest = loaded.digest
            } else {
                let camera = TrackingCamera(width:loaded.image.width,height:loaded.image.height,focal:Double(loaded.image.width))
                draft = TrackingProject(camera:camera,rate:rate,sourceName:url.lastPathComponent,sourceDigest:loaded.digest)
                selected = nil
                maskID = nil
                first = 0
            }
            editingMask = false
            points = []
            setPlate(loaded)
        }
    }

    private func loadFrame() {
        guard let plate else { return }
        let index = frame, rate = draft.rate
        status = "Loading frame \(index)…"
        perform({ try await TrackedPlate.load(url:plate.url,frame:index,rate:rate,knownDigest:plate.digest) },complete:setPlate)
    }

    private func refresh() {
        guard mode != .original else {
            preview = plate?.preview
            output = plate?.image
            return
        }
        guard let plate else { return }
        preview = nil
        output = nil
        let view = mode, project = draft, reference = first
        perform({
            let film: LinearFilm
            switch view {
            case .matte: film = try TrackingFilm.matte(project,frame:plate.frame)
            case .rectified: film = try TrackingFilm.rectify(plate.image,camera:project.camera)
            case .stabilized:
                let warp = try TrackingWarp(project:project,reference:reference,frame:plate.frame)
                film = try TrackingFilm.stabilize(plate.image,warp:warp)
            case .original: film = plate.image
            }
            return (film,try CompositeIO.png(film))
        }) { film,bytes in output = film; preview = bytes }
    }

    private func track() {
        guard let plate, first >= 0, last > first, last <= 10_000_000, last - first <= 10_000 else {
            status = "Choose an ordered range of at most 10,000 steps."
            return
        }
        let project = draft, start = first, end = last, radius = radius, search = search
        status = "Matching markers from frame \(start) through \(end)…"
        perform({
            try project.validate()
            guard project.markers.contains(where:{ $0.enabled && $0.sample(at:start) != nil }) else {
                throw TrackingError("Place at least one marker on the reference frame.")
            }
            var result = project
            var current = try await TrackedPlate.load(url:plate.url,frame:start,rate:project.rate)
            guard current.digest == project.sourceDigest else { throw TrackingError("The source changed. Reconnect the original plate.") }
            let template = try TrackingImage(film:current.image)
            var matches = 0
            for n in (start+1)...end {
                try Task.checkCancellation()
                let source = try await SequenceMedia.frame(from:plate.url,index:n,rate:project.rate)
                let image = SequenceMedia.film(width:source.width,height:source.height,pixels:try SequenceMedia.pixels(source))
                let next = try TrackingImage(film:image)
                matches += try next.track(&result,template:template,reference:start,frame:n,radius:radius,search:search)
                if n == end {
                    current = TrackedPlate(url:plate.url,digest:plate.digest,frame:n,image:image,preview:try CompositeIO.png(image))
                }
            }
            try result.validate()
            return (result,current,matches)
        }) { result,current,matches in
            draft = result
            setPlate(current)
            status = "Accepted \(matches) observations. Check missing markers before solving."
        }
    }

    private func solve() {
        guard first >= 0, last >= first, last <= 10_000_000 else {
            status = "Choose an ordered frame range."
            return
        }
        let object = objectMotion ? editor.activeObject : nil
        if objectMotion && object?.kind.meshData == nil {
            status = "Select a top-level mesh for the object solve."
            return
        }
        let project = draft, range = first...last
        solvingRevision = editor.snapshot.revision
        solution = []
        target = object?.id
        status = "Solving motion…"
        perform({ try TrackingSolver.solve(project,frames:range,objectInitial:object?.transform) }) { poses in
            solution = poses
            let errors = poses.flatMap(\.heldOutErrors).sorted()
            let maximum = poses.map(\.rmsPixels).max() ?? 0
            status = String(format:"%d frames · peak inlier RMS %.3f px",poses.count,maximum)
            if !errors.isEmpty {
                let p95 = min(errors.count-1,Int(ceil(Double(errors.count)*0.95))-1)
                status += String(format:" · held out median %.3f px, p95 %.3f px",errors[errors.count/2],errors[p95])
            }
        }
    }

    private func apply() {
        do {
            guard solvingRevision == editor.snapshot.revision else { throw TrackingError("The document changed. Solve again before applying.") }
            let command = try TrackingSolver.command(draft,solution:solution,snapshot:editor.snapshot,objectID:target)
            if editor.commit(command) { dismiss() }
            else { status = "Unable to apply this motion. Review the document diagnostics." }
        } catch { status = error.localizedDescription }
    }

    private func openDrawing() {
        guard let plate else { return }
        guard !draft.masks.isEmpty else { drawingMask = nil; drawing = true; return }
        let project = draft
        perform({ try TrackingFilm.matte(project,frame:plate.frame) }) { film in
            drawingMask = film
            drawing = true
        }
    }

    private func transfer(importing: Bool) {
        do {
            if importing {
                let panel = NSOpenPanel()
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let bytes = try Data(contentsOf:url,options:.mappedIfSafe)
                guard bytes.count <= 64 << 20 else { throw TrackingError("Survey exceeds 64 MiB.") }
                var next = try JSONDecoder().decode(TrackingProject.self,from:bytes)
                try next.validate()
                if let plate, next.sourceDigest.isEmpty {
                    guard next.camera.width == plate.image.width, next.camera.height == plate.image.height else {
                        throw TrackingError("The survey and plate have different dimensions.")
                    }
                    next.sourceDigest = plate.digest
                    next.sourceName = plate.url.lastPathComponent
                }
                if next.sourceDigest != plate?.digest { plate = nil; preview = nil; output = nil }
                numerator = next.rate.numerator
                denominator = next.rate.denominator
                draft = next
                selected = nil
                maskID = nil
                status = "Imported \(draft.markers.count) markers and \(draft.masks.count) masks."
            } else {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "survey.tracking.json"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try draft.encoded().write(to:url,options:.atomic)
                status = "Saved \(url.lastPathComponent)"
            }
        } catch { status = error.localizedDescription }
    }

    private func exportView() {
        guard let output else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(mode.rawValue)-\(plate?.frame ?? frame).exr"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform({ try CompositeIO.write(output,to:url) }) { _ in status = "Saved \(url.lastPathComponent)" }
    }
}

private struct PlatePixelEntry: Identifiable {
    enum Kind { case add, correct(UUID), point }
    let id = UUID()
    let frame: Int
    let kind: Kind
    var point: SIMD2<Double>? = nil

    var title: String {
        switch kind {
        case .add: return "Add marker"
        case .correct: return "Set marker sample"
        case .point: return "Add mask point"
        }
    }
}

private struct PlatePixelForm: View {
    let entry: PlatePixelEntry
    let width: Int
    let height: Int
    let save: (SIMD2<Double>) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingX: Bool
    @State private var x = ""
    @State private var y = ""

    private var point: SIMD2<Double>? {
        guard let px = Double(x), let py = Double(y),
              (0...Double(width)).contains(px), (0...Double(height)).contains(py) else { return nil }
        return [px, py]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(entry.title) · frame \(entry.frame)").font(.headline)
            Text("Origin at top left. X from 0 to \(width), Y from 0 to \(height). First pixel center is 0.5, 0.5.")
            TextField("Pixel X", text: $x).focused($editingX)
            TextField("Pixel Y", text: $y)
            if point == nil { Text("Enter both coordinates in range using a decimal point.").font(.callout) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(entry.title) {
                    guard let point else { return }
                    save(point)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(point == nil)
            }
        }.padding(20).frame(width: 340)
        .onAppear {
            if let p = entry.point { x = String(p.x); y = String(p.y) }
            editingX = true
        }
    }
}
