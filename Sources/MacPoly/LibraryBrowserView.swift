import AppKit
import SwiftUI
import PolyCore
import PolyStorage

/// Opening a document never resolves its links. Each operation is initiated
/// here and preflight, I/O and dependency traversal run off the main actor.
@MainActor
struct LibraryBrowserView: View {
    let editor: DocumentEditorState
    @State private var entries = [LibraryCatalogEntry]()
    @State private var tags = ""
    @State private var query = ""
    @State private var message = ""
    @State private var error = ""
    @State private var busy = false
    @State private var review: LibraryReview?
    @State private var resolutions = [String:LibraryResolution]()

    private var shotURL: URL? {
        NSDocumentController.shared.documents.compactMap { $0 as? MacPolyDocument }
            .first { $0.editorState === editor }?.fileURL
    }

    private var matches: [LibraryCatalogEntry] {
        entries.filter { query.isEmpty || ([$0.name,$0.url.lastPathComponent] + $0.tags)
            .joined(separator:" ").localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Linked libraries",systemImage:"link").font(.headline)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Pack copy…") { export(archive:false) }
                    .help("Keep every linked asset in a new, independent package")
                Button("Archive…") { export(archive:true) }
                    .help("Add editable copies of the verified source packages")
                Button("Unpack…") { unpack() }
            }
            if !error.isEmpty {
                Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).textSelection(.enabled)
            } else if !message.isEmpty {
                Label(message,systemImage:"checkmark.circle").foregroundStyle(.secondary)
            }
            if let review { preview(review) }
            else {
                if editor.snapshot.libraryLinks.isEmpty {
                    Text("Link a library to receive reviewed updates. Append makes an editable local copy.")
                        .foregroundStyle(.secondary)
                }
                ForEach(editor.snapshot.libraryLinks) { link in linked(link) }
                Divider()
                HStack {
                    TextField("Search names and tags",text:$query)
                    TextField("Tags, comma separated",text:$tags)
                    Button("Index library…") { if let url = open() { index(url) } }
                }
                Label("Drop a .macpoly package here to index its contents",systemImage:"square.and.arrow.down")
                    .frame(maxWidth:.infinity).padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:7))
                    .dropDestination(for:URL.self) { urls,_ in
                        guard !busy, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
                        index(url)
                        return true
                    }
                ForEach(matches) { entry in catalog(entry) }
            }
        }
        .disabled(busy).padding(16).controlSize(.small)
        .task {
            let source = Self.catalogURL
            let saved = await Task.detached { () -> [LibraryCatalogEntry]? in
                guard let count = try? source.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                      count <= 64 << 20, let data = try? Data(contentsOf:source),
                      let list = try? JSONDecoder().decode([LibraryCatalogEntry].self,from:data),
                      list.count <= 256, Set(list.map(\.id)).count == list.count else { return nil }
                return list
            }.value
            if let saved, entries.isEmpty { entries = saved }
        }
    }

    private func linked(_ link: LibraryLink) -> some View {
        HStack {
            Image(systemName:link.packed ? "shippingbox" : (link.pinned ? "pin" : "link"))
            VStack(alignment:.leading) {
                Text("\(link.name) · generation \(link.generation)").fontWeight(.medium)
                Text(link.path).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            }
            Spacer()
            if !link.packed {
                Button("Review updates") {
                    do { inspect(try LibraryArchive.locate(link,relativeTo:shotURL),mode:.resync(link.id)) }
                    catch { self.error = error.localizedDescription }
                }
            }
            Button("Relink…") { if let url = open() { inspect(url,mode:.resync(link.id)) } }
            Menu("Actions") {
                Button(link.pinned ? "Unpin" : "Pin generation") {
                    commit { try LibraryService.pin(link.id,enabled:!link.pinned,in:editor.committedSnapshot) }
                }
                Button("Make local") { commit { try LibraryService.makeLocal(link.id,in:editor.committedSnapshot) } }
            }.fixedSize()
        }
    }

    private func catalog(_ entry: LibraryCatalogEntry) -> some View {
        HStack(spacing:12) {
            Group {
                if let bytes = entry.preview, let image = NSImage(data:bytes) {
                    Image(nsImage:image).resizable().scaledToFit()
                } else { Image(systemName:"shippingbox").font(.title2).foregroundStyle(.secondary) }
            }.frame(width:64,height:48).background(.quaternary,in:RoundedRectangle(cornerRadius:6))
            VStack(alignment:.leading,spacing:2) {
                Text(entry.name).fontWeight(.medium)
                Text("\(entry.objects) objects · \(entry.rigs) rigs · \(entry.materials) materials · \(entry.actions) actions")
                Text(entry.tags.joined(separator:" · ")).foregroundStyle(.secondary)
            }.help(entry.url.path)
            Spacer()
            Button("Link") { inspect(entry.url,mode:.link) }
            Button("Append") { inspect(entry.url,mode:.append) }
            Menu {
                Button("Append Reuse") { inspect(entry.url,mode:.appendReuse) }
                Button("Refresh") { index(entry.url,keeping:entry.tags) }
                Button("Replace tags from field") { index(entry.url) }
                Button("Forget entry") { save(entries.filter { $0.id != entry.id }) }
            } label: { Image(systemName:"ellipsis.circle") }.fixedSize()
        }
        .draggable(entry.url)
    }

    private func preview(_ item: LibraryReview) -> some View {
        let plan = item.plan
        let assets = item.assets
        let counts = plan.changes
        return GroupBox {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Text("\(assets.name) · generation \(plan.sourceGeneration)").font(.headline)
                    Spacer()
                    Button("Cancel") { review = nil; resolutions = [:]; error = "" }
                    Button("Apply") {
                        let choices = resolutions
                        perform({ try item.command(resolutions:choices) }) { command in
                            commit { command }
                            if self.error.isEmpty { review = nil; resolutions = [:] }
                        }
                    }.buttonStyle(.studioPrimary).disabled(resolutions.count != plan.conflicts.count)
                }
                Text(item.url.path).font(.caption).textSelection(.enabled)
                Text("\(counts.added) new · \(counts.updated) updated · \(counts.removed) removed · \(counts.retainedOverrides) local fields kept before choices")
                    .foregroundStyle(.secondary)
                if counts.reused > 0 {
                    Text("\(counts.reused) existing dependencies will be shared. Edits affect all their users.")
                }
                ForEach(plan.notes,id:\.self) { Text($0).font(.caption).textSelection(.enabled) }
                ForEach(plan.conflicts) { conflict in
                    HStack {
                        VStack(alignment:.leading) {
                            Text("\(conflict.label) › \(conflict.field)").fontWeight(.medium)
                            Text(conflict.reason).foregroundStyle(.orange).font(.caption)
                        }
                        Spacer()
                        Picker("Decision",selection:Binding<LibraryResolution?>(
                            get:{ resolutions[conflict.id] },set:{ resolutions[conflict.id] = $0 })) {
                            Text("Choose…").tag(Optional<LibraryResolution>.none)
                            Text("Keep local").tag(Optional(LibraryResolution.local))
                            Text("Use upstream").tag(Optional(LibraryResolution.upstream))
                        }.frame(width:200)
                    }
                }
                DisclosureGroup("Source dependencies · \(assets.objects.count) objects") {
                    LazyVStack(alignment:.leading) {
                        ForEach(assets.objectOrder,id:\.self) { key in
                            if let object = assets.objects[key] { dependency(object,in:assets) }
                        }
                        ForEach(assets.clips.values.sorted(by:{ $0.id < $1.id })) { clip in
                            Label(clip.name,systemImage:"film")
                        }
                    }
                }
            }.padding(6)
        }
    }

    @ViewBuilder private func dependency(_ object: SceneObject,in shot: DocumentSnapshot) -> some View {
        if let mesh = object.kind.meshData {
            DisclosureGroup(object.name) {
                VStack(alignment:.leading) {
                    Label(shot.meshNames[mesh.meshID] ?? "Mesh",systemImage:"cube")
                    if let id = mesh.skinBinding?.skeletonID, let rig = shot.skeletons[id] {
                        Label("\(rig.name) · \(rig.joints.count) joints",systemImage:"figure.stand")
                    }
                    ForEach(Array(Set(mesh.materialSlots.compactMap { $0 })).sorted(),id:\.self) { key in
                        if let material = shot.materials[key] {
                            Label(material.name,systemImage:"paintpalette")
                            ForEach(Array(material.referencedImageIDs).sorted(),id:\.self) { image in
                                Text(shot.images[image]?.name ?? "Missing image").padding(.leading,18)
                            }
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        } else { Text(object.name) }
    }

    private static var catalogURL: URL {
        URL.applicationSupportDirectory.appending(path:"MacPoly/LibraryIndex-v1.json")
    }

    private func save(_ list: [LibraryCatalogEntry]) {
        let url = Self.catalogURL
        perform({
            let data = try JSONEncoder().encode(list)
            guard list.count <= 256, data.count <= 64 << 20 else {
                throw LibraryError("Catalog is full. Forget an entry before indexing more packages.")
            }
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:url,options:.atomic)
        }) { entries = list }
    }

    private func index(_ url: URL, keeping: [String]? = nil) {
        let labels = keeping ?? tags.split(separator:",").prefix(24).map { String($0.prefix(64)).trimmingCharacters(in:.whitespaces) }
        perform({ try LibraryCatalogEntry(url:url,tags:labels) }) { item in
            save([item] + entries.filter { $0.id != item.id && $0.url != item.url })
        }
    }

    private func inspect(_ url: URL,mode: LibraryImport) {
        let shot = editor.committedSnapshot, file = shotURL
        perform({ try LibraryReview(url:url,mode:mode,destination:shot,shotURL:file) }) { plan in
            review = plan
            resolutions = [:]
        }
    }

    private func commit(_ command: () throws -> DocumentCommand) {
        do {
            try editor.executeCommand(command())
            error = ""
            message = "Library changes applied. Undo restores the previous shot."
        } catch { self.error = error.localizedDescription }
    }

    private func export(archive: Bool) {
        let shot = editor.committedSnapshot, file = shotURL
        guard let url = destination(archive ? "Shot Archive" : "Packed.macpoly") else { return }
        perform({
            if archive {
                var sources = [UUID:URL]()
                for link in shot.libraryLinks { sources[link.id] = try LibraryArchive.locate(link,relativeTo:file) }
                try LibraryArchive.archive(shot,sources:sources,to:url)
            } else { _ = try LibraryArchive.pack(shot,to:url) }
        }) { message = "Verified \(url.path)" }
    }

    private func unpack() {
        guard let folder = open(directory:true), let url = destination("Editable.macpoly") else { return }
        perform({ _ = try LibraryArchive.unpack(at:folder,to:url) }) { message = "Verified \(url.path)" }
    }

    private func open(directory: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func destination(_ name: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.message = "Choose a new location. Existing packages will be preserved."
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func perform<Value: Sendable>(_ action: @escaping @Sendable () throws -> Value,
                                          completion: @escaping @MainActor (Value) -> Void) {
        busy = true
        message = ""
        error = ""
        Task {
            do {
                let result = try await Task.detached(priority:.userInitiated,operation:action).value
                busy = false
                completion(result)
            } catch {
                busy = false
                self.error = error.localizedDescription
            }
        }
    }
}
