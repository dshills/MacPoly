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

/// The document value from which the draft was opened. A missing resource
/// stays distinct from an authored project that happens to have default values.
private struct TrackingSource: Equatable, Sendable {
    let documentID: DocumentID
    let tracking: TrackingProject?

    init(_ snapshot: DocumentSnapshot) {
        documentID = snapshot.documentID
        tracking = snapshot.tracking
    }

    var draft: TrackingProject {
        tracking ?? TrackingProject(camera:.init(width:640,height:480,focal:640),rate:try! RationalRate(24))
    }
}

/// A drawing stays registered to the plate that opened it, even if history
/// changes and the workspace drops its live solve while the sheet is open.
private struct TrackingOverlay: Identifiable {
    let id = UUID()
    let image: LinearFilm
    let matte: LinearFilm?
    let frame: Int
    let camera: TrackingCamera
    let pose: Transform
}

private enum MotionMode: String, CaseIterable, Sendable {
    case surveyed = "Surveyed Camera"
    case unsurveyed = "Unsurveyed Camera"
    case mesh = "Active Mesh"
}

/// A navigation index for one solve. Keep only observed frame numbers and
/// display evidence, never a second editable copy of the markers or 3D fit.
private struct MarkerReview: Identifiable, Sendable {
    enum Role: Int, Sendable {
        case fitted, skipped, heldOut

        var title: String {
            switch self {
            case .fitted: "Used in fit"
            case .skipped: "Skipped"
            case .heldOut: "Held out"
            }
        }
    }

    let id: UUID
    let name: String
    let role: Role
    let detail: String
    let frames: [Int]
    let rejected: [Int]
    let focus: Int

    static func rows(_ project: TrackingProject, solution: UnsurveyedTrackingSolution,
                     range: ClosedRange<Int>) throws -> [Self] {
        let audit = try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:solution,frames:range)
        let byID = Dictionary(uniqueKeysWithValues:audit.map { ($0.markerID,$0) })
        var rows = [Self]()
        for (index,marker) in project.markers.enumerated() where marker.enabled {
            try Task.checkCancellation()
            let samples = marker.samples.filter { range.contains($0.frame) && $0.confidence > 0 }
            guard let first = samples.first else { continue }
            let endpoints = first.frame == range.lowerBound && samples.last?.frame == range.upperBound
            var focus = first.frame, rejected = [Int]()
            var detail: String
            let role: Role
            if marker.heldOut {
                // Pose errors have no marker IDs. Only link actual observations,
                // including those of tracks that may not have received a score.
                role = .heldOut
                let interior = samples.first { $0.frame > range.lowerBound && $0.frame < range.upperBound }
                focus = interior?.frame ?? first.frame
                detail = !endpoints ? "Unscored · missing endpoint" :
                    (interior == nil ? "Unscored · no interior sample" : "Validation only · no individual score")
            } else if let point = solution.points[marker.id] {
                role = .fitted
                // A single rejected sample can occur even on a well-supported
                // track, which the endpoint audit intentionally leaves out.
                var peak = 3.0, unavailable = 0
                for sample in samples {
                    let pose = solution.poses[sample.frame-range.lowerBound].transform
                    guard let p = try? project.camera.project(point,pose:pose) else {
                        if unavailable == 0 && rejected.isEmpty { focus = sample.frame }
                        unavailable += 1
                        continue
                    }
                    let error = simd_distance(SIMD2(p.x,p.y),sample.pixel)
                    if error > 3 { rejected.append(sample.frame) }
                    if error > peak { peak = error; focus = sample.frame }
                }
                guard !rejected.isEmpty || unavailable > 0 || byID[marker.id] != nil else { continue }
                detail = "\(rejected.count) of \(samples.count) samples over 3 px"
                if !rejected.isEmpty { detail += String(format:" · peak %.1f px",peak) }
                if unavailable > 0 { detail += " · \(unavailable) projections unavailable" }
            } else {
                role = .skipped
                detail = endpoints ? "No reconstructed point" : "Missing endpoint"
            }
            if let diagnostic = byID[marker.id] {
                if let count = diagnostic.interiorInliers {
                    detail += " · \(count)/\(diagnostic.interiorSampleCount) interior inliers"
                }
                switch diagnostic.assessment {
                case .suspectEndpoint(let frame):
                    focus = frame
                    detail += "\nCheck endpoint \(frame)"
                    if let ends = diagnostic.endpointResidualsPixels {
                        let error = frame == range.lowerBound ? ends.x : ends.y
                        detail += String(format:" · %.1f px from interior prediction",error)
                    }
                case .bothEndpointsDisagree:
                    focus = range.lowerBound
                    detail += "\nBoth endpoints disagree. Check both."
                case .endpointsAgree: detail += "\nEndpoints agree. Check the interior samples."
                case .insufficientInterior: detail += "\nToo few interior samples to judge endpoints."
                case .weakGeometry: detail += "\nWeak geometry. Endpoint uncertain."
                case .noConsensus: detail += "\nInterior samples disagree. Endpoint uncertain."
                }
            }
            rows.append(Self(id:marker.id,name:"\(index+1) · \(marker.name)",role:role,detail:detail,
                             frames:samples.map(\.frame),rejected:rejected,focus:focus))
        }
        try Task.checkCancellation()
        return rows.sorted { $0.role.rawValue < $1.role.rawValue }
    }
}

/// The history token also changes when undo restores the same revision.
/// Keep the exact authored inputs with the result until review and Apply.
private struct MotionInput: Equatable, Sendable {
    let mode: MotionMode
    let project: TrackingProject
    let first: Int
    let last: Int
    let source: TrackingSource
    let history: HistoryRequest
    let generation: UInt64
    let target: ObjectID?
    let objectInitial: Transform?

    func solve() throws -> MotionResult {
        try Task.checkCancellation()
        guard first >= 0, last >= first, last <= 10_000_000 else {
            throw TrackingError("Choose an ordered frame range from 0 to 10,000,000.")
        }
        let range = first...last
        switch mode {
        case .unsurveyed:
            let result = try TrackingSolver.solveUnsurveyed(project,frames:range)
            let markers = try MarkerReview.rows(project,solution:result,range:range)
            return MotionResult(input:self,poses:result.poses,reconstruction:result,markers:markers)
        case .mesh, .surveyed:
            if mode == .mesh && (target == nil || objectInitial == nil) {
                throw TrackingError("Select a top-level mesh for the object solve.")
            }
            let poses = try TrackingSolver.solve(project,frames:range,objectInitial:objectInitial)
            return MotionResult(input:self,poses:poses)
        }
    }
}

private struct MotionResult: Sendable {
    let input: MotionInput
    let poses: [TrackingPose]
    let summary: String

    struct Review: Sendable {
        let id = UUID()
        let markers: [MarkerReview]
        let fit: String
        let validation: String
    }
    let review: Review?

    init(input: MotionInput, poses: [TrackingPose], reconstruction: UnsurveyedTrackingSolution? = nil,
         markers: [MarkerReview] = []) {
        self.input = input
        self.poses = poses
        let peak = poses.map(\.rmsPixels).max() ?? 0
        let fit = String(format:"%d frames · peak inlier RMS %.3f px",poses.count,peak)
        let errors = poses.flatMap(\.heldOutErrors).sorted()
        var validation = ""
        if !errors.isEmpty {
            let p95 = Int(ceil(Double(errors.count)*0.95))-1
            validation = String(format:"%d held-out samples · median %.3f px · p95 %.3f px",
                                errors.count,errors[errors.count/2],errors[p95])
        }
        if let result = reconstruction {
            let angle = String(format:"%.2f°",result.medianParallaxDegrees)
            let minimum = poses.map(\.inliers).min() ?? 0
            let support = [
                "\(fit) · minimum \(minimum) inliers",
                "\(result.epipolarInliers) of \(result.commonTracks) endpoint pairs agree · \(angle) median parallax",
                "\(result.points.count) points · \(result.skippedTracks) skipped tracks · \(result.rejectedSamples) rejected samples"
            ]
            if errors.isEmpty {
                validation = poses.count == 2
                    ? "No score. Choose at least three frames to check held-out tracks."
                    : "No score. Hold out tracks visible at both ends and on an interior frame."
            }
            if result.unscoredHeldOutTracks > 0 {
                validation += "\nUnscored held-out tracks · \(result.unscoredHeldOutTracks)"
            }
            review = Review(markers:markers,fit:support.joined(separator:"\n"),validation:validation)
            summary = "Review the camera fit and scale before applying motion."
        } else {
            review = nil
            summary = errors.isEmpty ? fit : "\(fit) · \(validation)"
        }
    }

    func canApply(to current: MotionInput, reviewed: Bool) -> Bool {
        input == current && (input.mode != .unsurveyed || reviewed)
    }

    func command(current: MotionInput, reviewed: Bool, snapshot: DocumentSnapshot) throws -> DocumentCommand {
        guard canApply(to:current,reviewed:reviewed), input.source == TrackingSource(snapshot),
              input.history.documentID == snapshot.documentID,
              input.history.revision == snapshot.revision, input.generation == snapshot.generation else {
            throw TrackingError("Solve again and review the current motion before applying.")
        }
        return try TrackingSolver.command(input.project,solution:poses,snapshot:snapshot,objectID:input.target)
    }
}

/// All edits stay in the draft until the user saves the tracks or applies a
/// solved animation. Reopening requires an explicit plate selection.
struct TrackingWorkspaceView: View {
    let editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var source: TrackingSource
    @State private var confirmReload = false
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
    @State private var motionMode: MotionMode = .surveyed
    @State private var pendingMotion: MotionInput?
    @State private var solution: MotionResult?
    @State private var reviewed = false
    @State private var drawing: TrackingOverlay?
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
        let source = TrackingSource(editor.committedSnapshot)
        let project = source.draft
        _source = State(initialValue:source)
        _draft = State(initialValue:project)
        _numerator = State(initialValue:project.rate.numerator)
        _denominator = State(initialValue:project.rate.denominator)
    }

    var body: some View {
        // Share the document comparisons for this redraw only. Actions recheck live inputs.
        let input = motionInput
        let conflict = input == nil
        VStack(spacing:0) {
            header(trackingChanged:conflict).padding(12)
            if conflict {
                HStack {
                    Label("Tracking changed in the document. Reload before solving, saving or applying.",
                          systemImage:"exclamationmark.triangle")
                    Spacer()
                    Button("Export Draft…") { transfer(importing:false) }
                    Button("Reload Tracks…") { confirmReload = true }
                        .disabled(editor.hasActivePreview)
                }
                .disabled(job != nil || editingMask)
                .padding([.horizontal,.bottom],12)
            }
            Divider()
            HSplitView {
                VStack(spacing:10) {
                    Picker("View",selection:$mode) {
                        ForEach(PlateView.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().disabled(editingMask)
                    plateArea
                    frameControls(trackingChanged:conflict).disabled(editingMask)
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
            if let details = currentSolution(for:input)?.review {
                motionReview(details)
                Divider()
            }
            HStack {
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { cancel() }.keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Stop tracking operation")
                }
                Text(status).font(.callout).lineLimit(3).textSelection(.enabled)
                Spacer()
                Button("Save Tracks") { commitTracking(.setTracking(draft)) }
                    .disabled(job != nil || editingMask || editor.hasActivePreview || conflict)
                Button("Apply Motion") { apply() }.buttonStyle(.studioPrimary)
                    .disabled(!canApply(to:input))
            }.padding(12)
        }
        .controlSize(.small)
        .frame(minWidth:900,idealWidth:1120,minHeight:610,idealHeight:730)
        .onChange(of:input) { previous, current in motionInputChanged(from:previous,to:current) }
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
        .sheet(item:$drawing) { overlay in
            DrawingStudioView(plate:overlay.image,matte:overlay.matte,frame:overlay.frame,
                project:{ try overlay.camera.project($0,pose:overlay.pose) },
                unproject:{ try overlay.camera.unproject($0,pose:overlay.pose) },editor:editor)
        }
        .confirmationDialog("Discard this draft and reload tracks?",isPresented:$confirmReload,titleVisibility:.visible) {
            Button("Discard Draft and Reload",role:.destructive) { reloadTracks() }
            Button("Keep Draft",role:.cancel) {}
        } message: {
            Text("Reloading replaces all unsaved tracking edits and disconnects the plate. To keep a copy, choose Keep Draft and then Export Draft.")
        }
        .confirmationDialog("Replace this draft and its marker data?",isPresented:$replacePlate) {
            Button("Open Different Plate",role:.destructive) { open(reconnect:false) }
        }
        .accessibilityIdentifier("macpoly.tracking")
    }

    private func header(trackingChanged: Bool) -> some View {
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
            Button("Draw Overlay…") { openDrawing() }.disabled(plate == nil || trackingChanged)
            if !editingMask && job == nil {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityHint("Discard unsaved tracking changes")
            }
        }.disabled(job != nil || editingMask)
    }

    private func frameControls(trackingChanged: Bool) -> some View {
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
                    .disabled(editor.hasActivePreview || trackingChanged)
                    .help(editor.hasActivePreview ? "Finish or cancel the active preview first." : "Fit motion over the selected range.")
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
                    let sampleFrame = plate?.frame ?? frame
                    if let sample = marker.sample(at:sampleFrame) {
                        Text("Frame \(sampleFrame) · X \(sample.pixel.x) · Y \(sample.pixel.y) · confidence \(sample.confidence)")
                            .monospacedDigit().textSelection(.enabled)
                    } else {
                        Text("No sample at frame \(sampleFrame)")
                    }
                    if let position = Binding($draft.markers[i].position) {
                        Text(motionMode == .mesh ? "Local position (m)" : "World position (m)")
                        HStack {
                            ForEach(0..<3,id:\.self) { k in
                                TextField(["X","Y","Z"][k],value:position[k],format:.number)
                            }
                        }
                        Button("Clear 3D Position") { draft.markers[i].position = nil }
                    } else if motionMode != .unsurveyed {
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
                Picker("Solve",selection:$motionMode) {
                    ForEach(MotionMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
                    .accessibilityIdentifier("macpoly.tracking.motionMode")
                if motionMode == .unsurveyed {
                    Text("Use a fixed, calibrated lens and a static scene. Translate the camera. Track at least 16 points at different depths in both end frames. Leave their 3D positions empty.")
                    Text("Choose 2–120 frames with at least 12 inliers per frame. The solve sets the distance between camera endpoints to one arbitrary scene unit.")
                        .foregroundStyle(.secondary)
                }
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
                }.disabled(motionMode != .surveyed)
                if motionMode != .unsurveyed {
                    Text(motionMode == .mesh
                         ? "Use six or more surveyed markers in mesh coordinates and a fixed camera."
                         : "Use six or more surveyed world positions per frame. Camera keys match the rectified plate.")
                        .foregroundStyle(.secondary)
                }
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
        pendingMotion = nil
        status = "Stopped. The draft is unchanged."
    }

    private func perform<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T,
                                      complete: @escaping @MainActor (T) -> Void) {
        let token = UUID()
        request = token
        let worker = Task.detached(priority:.userInitiated) { try await operation() }
        job = Task {
            defer {
                if request == token {
                    job = nil
                    pendingMotion = nil
                }
            }
            do {
                let value = try await withTaskCancellationHandler(operation:{ try await worker.value },
                                                                  onCancel:{ worker.cancel() })
                if request == token && !Task.isCancelled { complete(value) }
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
            // A pending field edit can reach the draft after tracking began.
            guard draft == project, first == start, last == end, self.radius == radius, self.search == search else {
                status = "Tracking inputs changed. Your edits were kept. Run Track Range again."
                return
            }
            draft = result
            setPlate(current)
            status = "Accepted \(matches) observations. Check missing markers before solving."
        }
    }

    private var currentGeneration: UInt64? {
        // Saving advances committed history before the displayed snapshot refreshes.
        let committed = editor.committedSnapshot
        guard source == TrackingSource(editor.snapshot), source == TrackingSource(committed) else { return nil }
        return committed.generation
    }

    private var trackingChanged: Bool { currentGeneration == nil }

    private func reloadTracks() {
        guard trackingChanged, job == nil, !editingMask, !editor.hasActivePreview else { return }
        let latest = TrackingSource(editor.committedSnapshot)
        source = latest
        draft = latest.draft
        numerator = draft.rate.numerator
        denominator = draft.rate.denominator
        solution = nil
        reviewed = false
        selected = nil
        maskID = nil
        markerDrag = nil
        points = []
        plate = nil
        preview = nil
        output = nil
        mode = .original
        frame = 0
        first = 0
        last = 239
        status = latest.tracking == nil ? "No tracks in the document. Open a plate or import a survey."
            : "Reloaded the document’s tracks. Check the range and reconnect the plate."
    }

    private func commitTracking(_ command: DocumentCommand) {
        guard job == nil, !editingMask, !editor.hasActivePreview else { return }
        guard !trackingChanged else {
            status = "Tracking changed in the document. Reload tracks before saving or applying."
            return
        }
        if editor.commit(command) {
            source = TrackingSource(editor.committedSnapshot)
            dismiss()
        } else {
            status = "Could not save tracking changes. Review the document diagnostics."
        }
    }

    private var motionInput: MotionInput? {
        guard let generation = currentGeneration else { return nil }
        let mesh = motionMode == .mesh && editor.activeMeshObjectData != nil ? editor.activeObject : nil
        return MotionInput(mode:motionMode,project:draft,first:first,last:last,
                           source:source,history:editor.history.request,generation:generation,
                           target:mesh?.id,objectInitial:mesh?.transform)
    }

    private func motionInputChanged(from previous: MotionInput?, to current: MotionInput?) {
        if previous?.project != current?.project && mode != .original { mode = .original }
        if let pendingMotion, pendingMotion != current {
            cancel()
            status = "The solve inputs changed. Solve again before applying."
        }
        if let solution, solution.input != current {
            self.solution = nil
            reviewed = false
            if status == solution.summary { status = "The solve inputs changed. Solve again before applying." }
        }
    }

    private func currentSolution(for input: MotionInput?) -> MotionResult? {
        guard let solution, solution.input == input, !editor.hasActivePreview else { return nil }
        return solution
    }

    private func canApply(to input: MotionInput?) -> Bool {
        guard let input else { return false }
        return job == nil && !editingMask && !editor.hasActivePreview &&
            solution?.canApply(to:input,reviewed:reviewed) == true
    }

    private func inspectMarker(_ id: UUID, at index: Int, reviewID: UUID) {
        guard job == nil, !editingMask, markerDrag == nil, let input = motionInput,
              let review = currentSolution(for:input)?.review, review.id == reviewID,
              let row = review.markers.first(where:{ $0.id == id }), row.frames.contains(index) else { return }
        guard let plate else {
            selected = id
            frame = index
            mode = .original
            status = "\(row.name) · frame \(index). Reconnect the original plate to see the image."
            return
        }
        let url = plate.url, project = input.project
        guard !project.sourceDigest.isEmpty, plate.digest == project.sourceDigest else {
            status = "Reconnect the original plate before inspecting a marker."
            return
        }
        pendingMotion = input
        status = "Checking the plate for frame \(index)…"
        // Recheck the file at this URL. Publish the image, frame and UUID together
        // only while the originating review and media connection are still live.
        perform({ try await TrackedPlate.load(url:url,frame:index,rate:project.rate) }) { loaded in
            guard currentSolution(for:motionInput)?.review?.id == reviewID,
                  !editingMask, markerDrag == nil, self.plate?.url == url,
                  self.plate?.digest == project.sourceDigest else {
                status = "The review changed. Check the current solve before inspecting a marker."
                return
            }
            guard loaded.digest == project.sourceDigest, loaded.image.width == project.camera.width,
                  loaded.image.height == project.camera.height else {
                status = "The source changed. Reconnect the original plate."
                return
            }
            setPlate(loaded)
            selected = id
            status = "\(row.name) · frame \(index)"
        }
    }

    private func motionReview(_ details: MotionResult.Review) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(alignment:.top,spacing:18) {
                VStack(alignment:.leading,spacing:4) {
                    Text("Unsurveyed camera · frames \(first)–\(last)").font(.headline)
                    Text(details.fit)
                }
                Divider()
                VStack(alignment:.leading,spacing:4) {
                    Text("Held-out check").font(.headline)
                    Text(details.validation)
                    Text("Only frames between the endpoints are scored.").foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .textSelection(.enabled)
            .fixedSize(horizontal:false,vertical:true)
            HStack(spacing:12) {
                MarkerReviewButton(markers:details.markers) { id, index in
                    inspectMarker(id,at:index,reviewID:details.id)
                }
                .id(details.id)
                Toggle("I reviewed the fit and accept one arbitrary scene unit between the first and last camera positions.",
                       isOn:$reviewed)
                    .accessibilityIdentifier("macpoly.tracking.review")
            }
            .disabled(job != nil || editingMask)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(12)
    }

    private func solve() {
        guard let input = motionInput else {
            status = "Tracking changed in the document. Reload tracks before solving."
            return
        }
        solution = nil
        reviewed = false
        pendingMotion = input
        status = "Solving motion…"
        perform({ try input.solve() }) { result in
            guard input == motionInput, !editor.hasActivePreview else {
                status = "The solve inputs changed. Solve again before applying."
                return
            }
            solution = result
            status = result.summary
        }
    }

    private func apply() {
        guard let input = motionInput, let solution else { return }
        do {
            let command = try solution.command(current:input,reviewed:reviewed,snapshot:editor.committedSnapshot)
            commitTracking(command)
        } catch { status = error.localizedDescription }
    }

    private func openDrawing() {
        guard let plate, let input = motionInput else { return }
        let project = draft
        let pose = motionMode == .mesh ? project.initialCamera :
            (currentSolution(for:input)?.poses.first(where:{ $0.frame == plate.frame })?.transform ?? project.initialCamera)
        func present(_ matte: LinearFilm?) {
            drawing = TrackingOverlay(image:plate.image,matte:matte,frame:plate.frame,camera:project.camera,pose:pose)
        }
        guard !project.masks.isEmpty else { present(nil); return }
        perform({ try TrackingFilm.matte(project,frame:plate.frame) }) { film in present(film) }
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

/// Selecting a row only changes which frame actions are available.
private struct MarkerReviewButton: View {
    let markers: [MarkerReview]
    let inspect: (UUID,Int) -> Void
    @State private var showing = false
    @State private var selection: UUID?

    var body: some View {
        Button("Review Markers (\(markers.count))…") { showing = true }
            .disabled(markers.isEmpty)
            .accessibilityIdentifier("macpoly.tracking.reviewMarkers")
            .help("Inspect rejected samples, skipped tracks and held-out observations.")
            .popover(isPresented:$showing) {
                VStack(alignment:.leading,spacing:8) {
                    Text("Review markers").font(.headline)
                    Text("Endpoint suggestions use the fitted cameras. Check the plate before correcting a sample.")
                        .fixedSize(horizontal:false,vertical:true)
                    List(markers,selection:$selection) { marker in
                        VStack(alignment:.leading,spacing:3) {
                            HStack {
                                Text(marker.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(marker.role.title)
                            }
                            Text(marker.detail).font(.callout).fixedSize(horizontal:false,vertical:true)
                        }
                        .padding(.vertical,3)
                        .accessibilityElement(children:.combine)
                    }
                    .accessibilityLabel("Markers to inspect")
                    .onAppear { if selection == nil { selection = markers.first?.id } }
                    HStack {
                        Button("Done") { showing = false }.keyboardShortcut(.cancelAction)
                        Spacer()
                        if let marker = markers.first(where:{ $0.id == selection }) {
                            Menu("All samples") {
                                ForEach(marker.frames,id:\.self) { index in
                                    let label = marker.rejected.contains(index) ? " · over 3 px" : ""
                                    Button("Frame \(index)\(label)") { show(marker,at:index) }
                                }
                            }
                            .fixedSize()
                            .accessibilityLabel("All observed frames for \(marker.name)")
                            Button("Show frame \(marker.focus)") { show(marker,at:marker.focus) }
                                .keyboardShortcut(.defaultAction)
                                .accessibilityLabel("Show \(marker.name) at frame \(marker.focus)")
                                .accessibilityIdentifier("macpoly.tracking.showMarker")
                        }
                    }
                }
                .padding(12)
                .frame(width:420,height:330)
            }
    }

    private func show(_ marker: MarkerReview, at frame: Int) {
        showing = false
        inspect(marker.id,frame)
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
