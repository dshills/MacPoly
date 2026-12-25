import AppKit
import AVFoundation
import SwiftUI
import PolyCore
import PolyExchange
import UniformTypeIdentifiers
import PolyJobs
import PolyMetal

@MainActor
private final class SequenceAudition {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()

    func play(_ channels: [[Float]]) throws {
        guard channels.count == 2, !channels[0].isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2),
              let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(channels[0].count)),
              let planes = block.floatChannelData else { return }
        if !engine.isRunning {
            if player.engine == nil {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }
            try engine.start()
        }
        player.stop()
        block.frameLength = block.frameCapacity
        for c in 0..<2 {
            channels[c].withUnsafeBufferPointer { planes[c].update(from: $0.baseAddress!, count: $0.count) }
        }
        player.scheduleBuffer(block)
        player.play()
    }

    func stop() { player.stop(); engine.stop() }
}

public struct SequenceSheet: View {
    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var edit: SequenceTimeline
    @State private var frame = 0
    @State private var selected: UUID?
    @State private var preview: NSImage?
    @State private var interchangeNote = ""
    @State private var waveform: [Float] = []
    @State private var useProxy = false
    @State private var hearAudio = false
    @State private var status = "Add media or open an edit."
    @State private var render: Task<Void, Never>?
    @State private var scope: Task<Void, Never>?
    @State private var delivery: RenderCancellationToken?
    @State private var audition = SequenceAudition()
    @State private var title = "Title"
    @State private var marker = "Cut"
    @State private var format = MovieOutputFormat.mp4H264
    private let root: URL

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
        root = editorState.mediaDirectory?() ?? FileManager.default.homeDirectoryForCurrentUser
        let snapshot = editorState.snapshot
        // Movies are smaller than the largest pictures.
        let picture = snapshot.renderSettings
        let fit = min(1, Double(RenderSettings.maxDimension) / Double(max(picture.width, picture.height)))
        func side(_ pixels: Int) -> Int { max(RenderSettings.minDimension, Int((Double(pixels) * fit).rounded())) }
        let blank = SequenceTimeline(width: side(picture.width), height: side(picture.height),
            rate: try! RationalRate(24000,1001), root: SequenceEdit(name: "Edit", duration: 240))
        _edit = State(initialValue: snapshot.sequenceTimeline ?? blank)
        _selected = State(initialValue: snapshot.sequenceTimeline?.root.strips.first?.id)
    }

    @FocusState private var stripsFocused: Bool
    private var lastFrame: Int { max(1, min(10_000_000, edit.root.duration)) - 1 }
    private var index: Int? { edit.root.strips.firstIndex { $0.id == selected } }

    public var body: some View {
        VStack(spacing: 12) {
            toolbar
            if !interchangeNote.isEmpty {
                HStack {
                    Text(interchangeNote).font(.callout).textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { interchangeNote = "" }
                        .accessibilityLabel("Dismiss timeline interchange report")
                }
            }
            HSplitView {
                VStack {
                    ZStack {
                        Color.black
                        if let preview {
                            Image(nsImage: preview).resizable().scaledToFit()
                                .accessibilityLabel("Sequence preview, frame \(frame)")
                        }
                        else { Text("Sequence preview").foregroundStyle(.secondary) }
                    }
                    .frame(minWidth: 360, minHeight: 180)
                    HStack {
                        Button { move(-1) } label: { Image(systemName:"backward.frame") }
                            .accessibilityLabel("Previous sequence frame")
                        Text(edit.timecode(frame)).monospacedDigit()
                        TextField("Frame", value: Binding(get: { frame }, set: { frame = min(lastFrame, max(0, $0)) }),
                                  format: .number.grouping(.never))
                            .frame(width: 72)
                            .accessibilityLabel("Sequence frame")
                            .accessibilityIdentifier("macpoly.sequence.frame")
                        Button { move(1) } label: { Image(systemName:"forward.frame") }
                            .accessibilityLabel("Next sequence frame")
                        Spacer()
                        Toggle("Proxy", isOn: $useProxy)
                        Toggle("Scrub audio", isOn: $hearAudio)
                        Button("Refresh") { refresh() }
                    }
                    bars
                    Slider(value: Binding(get: { Double(frame) }, set: { frame = min(lastFrame, Int($0.rounded())) }),
                           in: 0...Double(max(1, lastFrame)), step: 1)
                        .disabled(lastFrame == 0)
                        .accessibilityLabel("Sequence playhead")
                        .accessibilityValue("Frame \(frame) of \(lastFrame)")
                    HStack {
                        Button("Snap") { frame = max(0, min(lastFrame, edit.root.snapped(frame))) }
                        TextField("Marker",text:$marker)
                        Button("Mark") { edit.root.markers.append(.init(frame,marker)) }
                        Menu("Markers") {
                            ForEach(edit.root.markers.indices, id: \.self) { i in
                                let m = edit.root.markers[i]
                                Button("\(m.name)  \(m.frame)") { frame = max(0, min(lastFrame, m.frame)) }
                            }
                            Divider()
                            Button("Remove here") { edit.root.markers.removeAll { $0.frame == frame } }
                        }
                    }
                }.padding(.trailing,10)
                VStack {
                    List(edit.root.strips, selection: $selected) { strip in
                        VStack(alignment:.leading) {
                            Text(strip.name).lineLimit(1)
                            Text("Channel \(strip.channel)   \(strip.start) – \(strip.end - 1)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(strip.muted ? "Muted" : "Active")
                        .tag(strip.id)
                    }.frame(minHeight:90)
                    .focused($stripsFocused)
                    .accessibilityLabel("Sequence strips")
                    .accessibilityIdentifier("macpoly.sequence.strips")
                    if let i = index { controls(i) }
                }.padding(.leading,10).frame(width:298)
            }
            HStack {
                Text(status).lineLimit(2).font(.callout)
                Spacer()
                if let delivery { ProgressView().controlSize(.small); Button("Cancel export") { delivery.cancel() }.keyboardShortcut(.cancelAction) }
                else {
                    Picker("Movie",selection:$format) {
                        Text("H.264").tag(MovieOutputFormat.mp4H264)
                        Text("ProRes 422").tag(MovieOutputFormat.proRes422)
                    }.frame(width:170)
                    Button("Export…") { export() }
                }
                if delivery == nil {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                        .accessibilityHint("Discard sequence changes since opening this sheet")
                }
                Button("Apply to document") {
                    perform {
                        let stored = try editorState.mediaDirectory?().map { try edit.rebased(from: root, to: $0) } ?? edit
                        try stored.validate()
                        if editorState.commit(.setSequenceTimeline(stored)) { dismiss() }
                    }
                }.keyboardShortcut(.defaultAction).disabled(delivery != nil)
            }
        }
        .padding().frame(minWidth:970, minHeight:680)
        .onAppear { if selected != nil { stripsFocused = true }; refresh() }
        .onChange(of: edit.root.duration) { _, _ in frame = min(lastFrame, frame) }
        .onChange(of:frame) { _,_ in refresh() }
        .onChange(of:useProxy) { _,_ in refresh() }
        .onDisappear { render?.cancel(); scope?.cancel(); audition.stop() }
    }

    private var toolbar: some View {
        HStack {
            Label("Sequence",systemImage:"film.stack").font(.headline)
            Button("Open…") { open() }
            Button("Save…") { save() }
            Menu("OTIO") {
                Button("Import timeline…") { openOTIO() }
                Button("Import with media folder…") { openOTIO(chooseFolder: true) }
                Button("Import and relink by filename…") { openOTIO(chooseFolder: true, relink: true) }
                Divider()
                Button("Export with relative paths…") { saveOTIO(.relative) }
                Button("Export with absolute paths…") { saveOTIO(.absolute) }
            }
            .accessibilityLabel("OpenTimelineIO interchange")
            .disabled(delivery != nil)
            Menu("Add media") {
                ForEach(SequenceMediaKind.allCases,id:\.self) { kind in Button(kind.rawValue) { add(kind) } }
                Divider()
                Button("Color plate") { insert("Black",source:.solid(SIMD4(0,0,0,1))) }
            }
            TextField("Text",text:$title).frame(maxWidth:120)
            Button("Add title") { insert(title,source:.title(title,color:.one,size:48)) }
            Menu("\(edit.rate.numerator)/\(edit.rate.denominator) fps") {
                ForEach([24000,30000,24,25,30,60],id:\.self) { n in
                    Button(n > 1000 ? "\(n)/1001" : "\(n)") {
                        if let rate = try? RationalRate(n,n > 1000 ? 1001 : 1) { edit.rate = rate }
                    }
                }
            }
            Text("Frames")
            TextField("Length", value: Binding(get: { edit.root.duration },
                set: { edit.root.duration = min(10_000_000, max(1, $0)) }),
                format: .number.grouping(.never)).frame(width:68)
                .accessibilityLabel("Sequence length in frames")
            Button("Waveform") { measureWaveform() }
        }
    }

    private var bars: some View {
        Canvas { context, size in
            let width = size.width/CGFloat(max(1,edit.root.duration))
            let rows = max(1, min(128,edit.root.strips.map(\.channel).max() ?? 1))
            let row = (size.height-34) / CGFloat(rows)
            for strip in edit.root.strips {
                let area = CGRect(x:width*CGFloat(strip.start),y:CGFloat(rows - max(1,min(128,strip.channel)))*row + 2,
                                  width:width*CGFloat(strip.duration),height:max(1,row-3))
                let color: Color = strip.id == selected ? .accentColor : .secondary
                context.fill(Path(roundedRect:area,cornerRadius:3),with:.color(color.opacity(strip.muted ? 0.2 : 0.75)))
                if area.width > 76 && row > 18 {
                    context.draw(Text(String(strip.name.prefix(9))).font(.caption),at:CGPoint(x:area.midX,y:area.midY))
                }
            }
            for (i,peak) in waveform.enumerated() {
                let span = size.width/CGFloat(max(1,waveform.count))
                let h = CGFloat(min(1,peak))*30
                let bar = CGRect(x:CGFloat(i)*span,y:size.height-16-h/2,width:max(1,span),height:h)
                context.fill(Path(bar),with:.color(.mint))
            }
            for mark in edit.root.markers {
                context.fill(Path(CGRect(x:CGFloat(mark.frame)*width,y:0,width:2,height:10)),with:.color(.orange))
            }
            context.fill(Path(CGRect(x:CGFloat(frame)*width,y:0,width:1,height:size.height)),with:.color(.red))
        }.frame(height:120).background(.quaternary)
        .accessibilityLabel("Sequence overview")
        .accessibilityValue("\(edit.root.strips.count) strips, \(edit.root.markers.count) markers, frame \(frame)")
        .accessibilityHint("Choose a strip from the list to edit its timing.")
    }

    private func controls(_ i: Int) -> some View {
        let strip = $edit.root.strips[i]
        return VStack(spacing:8) {
            HStack {
                TextField("Name",text:strip.name)
                Toggle("Mute",isOn:strip.muted)
                Button("Relink…") { relink(i) }
            }
            if case .asset(let id) = strip.wrappedValue.source,
               let asset = edit.assets.first(where: { $0.id == id }), asset.kind != .scene && asset.kind != .sound {
                Picker("Framing", selection: Binding<SequenceFraming>(
                    get: { strip.wrappedValue.framing ?? .stretch },
                    set: { value in
                        if value != .stretch { edit.formatVersion = 2 }
                        strip.wrappedValue.framing = value == .stretch ? nil : value
                    })) {
                    Text("Fit").tag(SequenceFraming.fit)
                    Text("Fill").tag(SequenceFraming.fill)
                    Text("Stretch").tag(SequenceFraming.stretch)
                }.help("Fit keeps the entire picture. Fill crops the center to the canvas. Stretch resizes each axis.")
            }
            if case .asset(let id) = strip.wrappedValue.source,
               edit.assets.first(where: { $0.id == id })?.kind == .imageSequence {
                Button("New take from playhead…") { revise(i) }
                    .disabled(frame < strip.wrappedValue.start || frame >= strip.wrappedValue.end)
                    .help("Select the revised frame for this position. Keep the original four-digit source numbering.")
            }
            HStack {
                Text("Start")
                TextField("Strip start", value: Binding(get: { strip.start.wrappedValue },
                          set: { strip.start.wrappedValue = max(0, min(lastFrame, $0)) }),
                          format: .number.grouping(.never))
                Text("Slip"); TextField("Source in",value:strip.sourceIn,format:.number)
                Text("Ch"); TextField("Channel",value:strip.channel,format:.number)
            }
            HStack {
                Button("Trim in") { perform { try edit.validate(); let end = strip.wrappedValue.end; guard frame < end else { return }; try edit.root.strips[i].trim(to:frame..<end) } }
                Button("Trim out") { perform { try edit.validate(); let first = strip.wrappedValue.start; guard first <= frame else { return }; try edit.root.strips[i].trim(to:first..<(frame+1)) } }
                Button("Split") { perform { try edit.validate(); let new = try edit.root.strips[i].split(at:frame); edit.root.strips.insert(new,at:i+1) } }
                Button("Nest") { nest(i) }
            }
            HStack {
                Menu("Speed \(strip.wrappedValue.speed?.value ?? 1, specifier: "%.2f")×") {
                    ForEach([25,50,100,150,200], id:\.self) { n in Button("\(n)%") { strip.speed.wrappedValue = try? RationalRate(n,100) } }
                }
                Button("Remove") { edit.root.strips.remove(at:i); selected=nil }
                Button("Ripple") {
                    perform {
                        try edit.validate()
                        let old = strip.wrappedValue
                        try edit.root.rippleDelete(old.start..<old.end)
                        frame = min(frame,edit.root.duration-1)
                        selected=nil
                    }
                }
            }
            HStack {
                Picker("Transition",selection:strip.transition) {
                    Text("Dissolve").tag(SequenceTransition.dissolve)
                    Text("Wipe").tag(SequenceTransition.wipe)
                }.labelsHidden()
                Text("In"); TextField("Fade in frames",value:strip.fadeIn,format:.number)
                Text("Out"); TextField("Fade out frames",value:strip.fadeOut,format:.number)
            }
            parameter("Gain",strip.gain,.gain,0...2,i)
            parameter("Pan",strip.pan,.pan,-1...1,i)
            parameter("Opacity",strip.opacity,.opacity,0...1,i)
            parameter("Exposure",strip.exposure,.exposure,-5...5,i)
            parameter("Scale",strip.scale,.scale,0.1...3,i)
            parameter("X",strip.translation.x,.x,-1000...1000,i)
            parameter("Y",strip.translation.y,.y,-1000...1000,i)
            Button("Clear keyframes") { strip.curves.wrappedValue = [:] }
        }
    }

    private func parameter(_ name: String, _ binding: Binding<Double>, _ key: SequenceParameter,
                           _ range: ClosedRange<Double>, _ i: Int) -> some View {
        HStack {
            Text(name).frame(width:64,alignment:.leading)
            Slider(value:binding,in:range).accessibilityLabel(name)
            TextField(name,value:binding,format:.number.precision(.fractionLength(2))).frame(width:60)
            Button {
                let strip = edit.root.strips[i]
                guard strip.start >= 0, strip.end > strip.start, (strip.start..<strip.end).contains(frame) else {
                    status = "Move the playhead inside the selected strip to set a key."
                    return
                }
                let local = frame - strip.start + strip.trimOffset
                var keys = strip.curves[key.rawValue] ?? []
                keys.removeAll { $0.frame == local }
                keys.append(.init(local,binding.wrappedValue))
                edit.root.strips[i].curves[key.rawValue] = keys.sorted { $0.frame < $1.frame }
                refresh()
            } label: { Image(systemName:"diamond") }
            .help("Set a key at the current frame")
            .accessibilityLabel("Set \(name) key at frame \(frame)")
            .accessibilityValue("\(edit.root.strips[i].curves[key.rawValue]?.count ?? 0) keys")
            .accessibilityIdentifier("macpoly.sequence.key.\(key.rawValue)")
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); refresh() }
        catch { status = error.localizedDescription }
    }

    private func move(_ delta: Int) { frame = max(0,min(lastFrame,frame+delta)) }

    private func insert(_ name: String, source: SequenceSource) {
        let channel = min(127, max(0, edit.root.strips.map(\.channel).max() ?? 0))+1
        let strip = SequenceStrip(name,source:source,start:frame,duration:max(1,lastFrame+1-frame),channel:channel)
        edit.root.strips.append(strip)
        selected = strip.id
        refresh()
    }

    private func add(_ kind: SequenceMediaKind) {
        let panel = NSOpenPanel()
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var path = url.path
        var first = 0
        if kind == .imageSequence {
            let suffix = String(url.deletingPathExtension().lastPathComponent.suffix(4))
            guard suffix.count == 4, let value = Int(suffix) else { status = "Select a frame ending in four digits."; return }
            first = value
            path = String(url.deletingPathExtension().path.dropLast(4)) + "{frame}." + url.pathExtension
        }
        let asset = SequenceAsset(path,kind:kind,firstFrame:first)
        edit.assets.append(asset)
        insert(url.lastPathComponent,source:.asset(asset.id))
    }

    private func revise(_ i: Int) {
        let strip = edit.root.strips[i]
        guard case .asset(let id) = strip.source,
              let asset = edit.assets.first(where: { $0.id == id }) else { return }
        perform {
            try edit.validate()
            let number = try strip.sourceFrame(at: frame, timelineRate: edit.rate, mediaRate: asset.frameRate) + asset.firstFrame
            let panel = NSOpenPanel()
            panel.message = "Choose the replacement image numbered \(number). All later frames in this strip use its sequence."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let stem = url.deletingPathExtension().lastPathComponent
            guard stem.count >= 4, number < 10000, stem.suffix(4) == String(format: "%04d", number) else {
                throw SequenceError("Choose a frame with the original four-digit source number.")
            }
            let name = String(stem.dropLast(4)) + "{frame}." + url.pathExtension
            let path = url.deletingLastPathComponent().appendingPathComponent(name).path
            selected = try edit.replaceFrames(of: strip.id, in: frame..<strip.end, from: path)
        }
    }

    private func relink(_ i: Int) {
        guard case .asset(let id) = edit.root.strips[i].source else { return }
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var path = url.path
        if edit.assets.first(where: { $0.id == id })?.kind == .imageSequence {
            let stem = url.deletingPathExtension().path
            guard Int(stem.suffix(4)) != nil else { status = "Select a frame ending in four digits."; return }
            path = String(stem.dropLast(4)) + "{frame}." + url.pathExtension
        }
        perform { try edit.relink(id,to:path) }
    }

    private func nest(_ i: Int) {
        var old = edit.root.strips[i]
        let start = old.start, channel = old.channel
        old.start = 0
        let child = SequenceEdit(name:old.name,duration:old.duration,strips:[old])
        let group = SequenceStrip(old.name,source:.nested(child.id),start:start,duration:old.duration,channel:channel)
        edit.nested.append(child)
        edit.root.strips[i] = group
        selected=group.id
    }

    private func open() {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.pathExtension.lowercased() == "otio" { importOTIO(url); return }
        perform {
            var loaded = try SequenceTimeline.load(url)
            interchangeNote = ""
            for i in loaded.assets.indices where !loaded.assets[i].path.hasPrefix("/") {
                loaded.assets[i].path = url.deletingLastPathComponent().appendingPathComponent(loaded.assets[i].path).path
            }
            edit = loaded
            frame = 0
            selected = loaded.root.strips.first?.id
            waveform = []
        }
    }

    private func openOTIO(chooseFolder: Bool = false, relink: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "otio") ?? .data]
        panel.message = "Choose a flat timeline of local movie, still and audio cuts."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard chooseFolder else { importOTIO(url); return }
        let folder = NSOpenPanel()
        folder.canChooseDirectories = true
        folder.canChooseFiles = false
        folder.directoryURL = url.deletingLastPathComponent()
        folder.message = relink
            ? "Replace every source by its matching filename in one folder. Check each take before applying."
            : "Choose a common parent containing the timeline and its referenced media."
        guard folder.runModal() == .OK, let directory = folder.url else { return }
        importOTIO(url, mediaRoot: directory, relink: relink)
    }

    private func importOTIO(_ url: URL, mediaRoot: URL? = nil, relink: Bool = false) {
        do {
            let result = try OTIOExchange.load(from: url, mediaRoot: mediaRoot, relinkByName: relink,
                                               width: edit.width, height: edit.height)
            let next = try result.timeline.rebased(from: url.deletingLastPathComponent(), to: root)
            scope?.cancel()
            audition.stop()
            waveform = []
            preview = nil
            edit = next
            selected = next.root.strips.first?.id
            frame = 0
            interchangeNote = (["Imported \(next.root.strips.count) OTIO strips. Apply to keep this edit."]
                               + result.warnings).joined(separator: " ")
            refresh()
        } catch { interchangeNote = error.localizedDescription }
    }

    private func saveOTIO(_ paths: OTIOExchange.Paths) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "otio") ?? .data]
        panel.nameFieldStringValue = "Edit.otio"
        panel.message = paths == .relative
            ? "Media stays external. Move the timeline and its media together."
            : "Absolute file URLs reveal local folders. Use for Blender on this Mac."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try OTIOExchange.write(edit, mediaRoot: root, to: url, paths: paths, replace: true)
            interchangeNote = "Exported \(url.lastPathComponent). Keep your native edit for unused assets and undo history."
        } catch { interchangeNote = error.localizedDescription }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Edit.mpsequence"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { try edit.rebased(from:root,to:url.deletingLastPathComponent()).encoded().write(to:url,options:.atomic) }
    }

    private func refresh() {
        render?.cancel()
        let value = edit, index = frame, base = root, audio = hearAudio
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("MacPolySequenceProxies")
        let color = editorState.snapshot.filmColor
        render = Task {
            do {
                let cache = useProxy ? try SequenceProxy(directory:location) : nil
                let renderer = try SequenceRenderer(timeline:value,root:base,preview:cache)
                let film = try await renderer.frame(index)
                try Task.checkCancellation()
                let png = try CompositeIO.png(film,color:color)
                preview = NSImage(data:png)
                if audio { try audition.play(SequenceMixer(timeline:value,root:base).scrub(frame:index)) }
                status = "Frame \(index)  ·  \(film.width) × \(film.height)"
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }

    private func measureWaveform() {
        scope?.cancel()
        let value = edit, base = root
        scope = Task {
            do {
                let peaks = try await Task.detached { try SequenceMixer(timeline:value,root:base).waveform(bins:512) }.value
                if !Task.isCancelled { waveform = peaks }
            } catch { status = error.localizedDescription }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Delivery"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let token = RenderCancellationToken()
        delivery = token
        let value = edit, base = root, color = editorState.snapshot.filmColor
        Task {
            defer { delivery = nil }
            do {
                let result = try await SequenceExporter.export(value,root:base,directory:url,format:format,
                                                                 color:color,cancellation:token)
                status = "Exported \(result.frames) frames and \(result.samples) samples."
            } catch { status = error.localizedDescription }
        }
    }
}
