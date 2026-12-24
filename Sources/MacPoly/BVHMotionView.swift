import AppKit
import PolyCore
import PolyExchange
import SwiftUI
import UniformTypeIdentifiers

/// A capture adds a skeleton and take to the current document. It never opens
/// another document or edits an unrelated skin.
struct BVHMotionView: View {
    @Bindable var editor: DocumentEditorState
    var source: URL?
    /// Takes the chosen file to a figure of the project instead.
    var bring: ((URL) -> Void)?
    let close: () -> Void
    @State private var exporting = false
    @State private var busy = false
    @State private var up = BVHCoordinates.Up.y
    @State private var unit = BVHCoordinates.Unit.centimetres
    @State private var positions = BVHCoordinates.Positions.absolute
    @State private var rig: SkeletonID?
    @State private var clip: ClipID?
    @State private var incoming: BVHImport?
    @State private var outgoing: BVHExport?
    @State private var message = ""
    @State private var chosen: URL?

    private var axes: BVHCoordinates { .init(up:up,unit:unit,positions:positions) }
    private var type: UTType { UTType(filenameExtension:"bvh") ?? .data }
    private var document: DocumentSnapshot { editor.committedSnapshot }
    private var canReview: Bool {
        exporting ? rig != nil && clip != nil : !document.isReadOnly && !editor.hasActivePreview
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Picker("Motion capture",selection:$exporting) {
                Text("Import a take").tag(false)
                Text("Export joint motion").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            Text("BVH does not declare its coordinate system. Use the same axis and units at both ends.")
                .fixedSize(horizontal:false,vertical:true)
            HStack {
                Picker("File axis",selection:$up) {
                    ForEach(BVHCoordinates.Up.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Units",selection:$unit) {
                    ForEach(BVHCoordinates.Unit.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
            }
            Picker("Position channels",selection:$positions) {
                ForEach(BVHCoordinates.Positions.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            Text(up == .y ? "Right handed · Y up · −Z forward" : "Right handed · Z up · +Y forward")
                .foregroundStyle(.secondary).font(.callout)
            if exporting {
                Picker("Armature",selection:$rig) {
                    Text("Choose an armature").tag(nil as SkeletonID?)
                    ForEach(document.skeletons.keys.sorted(),id:\.self) { id in
                        Text("\(document.skeletons[id]?.name ?? "") · \(id.uuidString.prefix(8))").tag(Optional(id))
                    }
                }
                Picker("Take",selection:$clip) {
                    Text("Choose a clip").tag(nil as ClipID?)
                    ForEach(document.clips.keys.sorted(),id:\.self) { id in
                        Text("\(document.clips[id]?.name ?? "") · \(id.uuidString.prefix(8))").tag(Optional(id))
                    }
                }
                Text("Use a joint-only clip with whole-frame keys. Bake constraints and layered actions first.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(canReview ? "Add a new armature and clip in one undoable edit. Existing skins stay unchanged." :
                     "Use an editable document and finish the current preview first.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    if let incoming {
                        Text(incoming.clip.name).bold()
                        Text("\(incoming.skeleton.joints.count) joints · \(incoming.clip.frameCount) frames · \(incoming.clip.preciseFPS, specifier: "%.6g") fps")
                    }
                    if let outgoing { Text("\(outgoing.sampleCount) samples · \(outgoing.data.count) bytes").bold() }
                    let notes = incoming?.notes ?? outgoing?.notes ?? []
                    ForEach(notes.indices,id:\.self) { Text(notes[$0]) }
                    if !message.isEmpty { Text(message).textSelection(.enabled) }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:142)
            HStack {
                Button("Close",action:close).keyboardShortcut(.cancelAction)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                if !exporting, let bring, let chosen, incoming != nil, !document.skeletons.isEmpty {
                    Button("Bring to a Figure…") { bring(chosen) }.help("Play this motion on a figure you already have").accessibilityIdentifier("macpoly.capture.bring")
                }
                Button(exporting ? "Review Take" : "Choose BVH…",action:review).disabled(!canReview)
                Button(exporting ? "Save BVH…" : "Add to Document",action:finish)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canReview || (outgoing == nil && incoming == nil))
            }
        }
        .disabled(busy)
        .padding(22)
        .frame(width:560)
        .onAppear {
            rig = document.skeletons.keys.sorted().first
            clip = editor.activeClip?.id
            if let source { read(source) }
        }
        .onChange(of:axes) { _,_ in clear() }
        .onChange(of:exporting) { _,_ in clear() }
        .onChange(of:rig) { _,_ in clear() }
        .onChange(of:clip) { _,_ in clear() }
        .onChange(of:document.revision) { _,_ in clear() }
    }

    private func clear() { incoming = nil; outgoing = nil; message = "" }

    private func review() {
        clear()
        let snapshot = document, settings = axes
        if exporting {
            guard let rig, let clip else { return }
            busy = true
            Task {
                defer { busy = false }
                do {
                    let candidate = try await Task.detached(priority:.userInitiated) {
                        try BVHMotion.encode(snapshot,skeletonID:rig,clipID:clip,coordinates:settings)
                    }.value
                    guard snapshot.revision == document.revision else { message = "Document changed. Review again."; return }
                    outgoing = candidate
                } catch { message = error.localizedDescription }
            }
        } else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [type]
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            read(url)
        }
    }

    private func read(_ url: URL) {
        let settings = axes
        chosen = url
        busy = true
        Task {
            defer { busy = false }
            do {
                incoming = try await Task.detached(priority:.userInitiated) {
                    try BVHMotion.read(url,coordinates:settings)
                }.value
            } catch { message = error.localizedDescription }
        }
    }

    private func finish() {
        if !exporting, let incoming {
            if editor.commit(incoming.command(in:document)) {
                editor.currentFrame = incoming.clip.startFrame
                close()
            } else { message = editor.statusBannerMessage ?? "Cannot add this take." }
        } else if exporting, let outgoing {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [type]
            panel.nameFieldStringValue = "Capture.bvh"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try outgoing.write(to:url,overwrite:FileManager.default.fileExists(atPath:url.path))
                close()
            } catch { message = error.localizedDescription }
        }
    }
}
