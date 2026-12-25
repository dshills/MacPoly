import AppKit
import PolyCore
import PolyExchange
import SwiftUI
import UniformTypeIdentifiers

struct CollectionExportSheet: View {
    let snapshot: DocumentSnapshot
    let selection: SelectionState
    let frame: Int
    @Environment(\.dismiss) private var dismiss
    @State private var recipe = CollectionExportRecipe(jobs: [])
    @State private var plan: CollectionExportPlan?
    @State private var approvals = Set<ExchangeLossCode>()
    @State private var message: String?
    @State private var failure: String?
    @State private var work: Task<Void, Never>?

    private var collections: [CollectionNode] {
        snapshot.collections.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Collection Batch", systemImage: "square.stack.3d.up").font(.title2)
                Spacer()
                Button("Load Recipe…", action: load)
                Button("Save Recipe…", action: save).disabled(recipe.jobs.isEmpty)
            }
            Text("One file per row. Use the same collection on several rows to deliver multiple formats together.")
                .foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(recipe.jobs.indices, id: \.self) { i in
                        row(i, job: binding(i))
                        Divider()
                    }
                    HStack {
                        Button("Add Export", systemImage: "plus") { add() }
                        Button("Add Selected Collections") {
                            let ids = Set(selection.selectedObjectIDs.compactMap { snapshot.objects[$0]?.collectionID })
                            guard ids.count + recipe.jobs.count <= CollectionExportRecipe.limit else {
                                failure = "A batch can contain up to 128 exports. Remove rows or select fewer collections."
                                return
                            }
                            for collection in collections where ids.contains(collection.id) { add(collection.id) }
                        }.disabled(selection.selectedObjectIDs.isEmpty)
                    }.disabled(recipe.jobs.count >= CollectionExportRecipe.limit)
                    if let plan, plan.report.recipe == recipe { review(plan.report) }
                }.padding(4)
            }
            if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
            if let message { Text(message).textSelection(.enabled) }
            Divider()
            HStack {
                if work != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Review All", action: preflight).disabled(recipe.jobs.isEmpty)
                Button("Publish Batch…", action: publish)
                    .keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
        .padding(20).frame(width: 740, height: 560)
        .disabled(work != nil)
        .interactiveDismissDisabled(work != nil)
        .overlay(alignment: .bottomLeading) {
            if let work { Button("Cancel") { work.cancel() }.padding(.leading, 55).padding(.bottom, 20) }
        }
        .onChange(of: recipe) { reset() }
        .onAppear { if recipe.jobs.isEmpty { add() } }
        .accessibilityIdentifier("macpoly.exchange.collections")
    }

    private func binding(_ i: Int) -> Binding<CollectionExportRecipe.Job> {
        let original = recipe.jobs[i]
        return .init(get: { recipe.jobs.indices.contains(i) ? recipe.jobs[i] : original },
                     set: { if recipe.jobs.indices.contains(i) { recipe.jobs[i] = $0 } })
    }

    private func row(_ i: Int, job: Binding<CollectionExportRecipe.Job>) -> some View {
        let current = job.wrappedValue
        let id = try? current.resolve(in: snapshot)
        let captured = selection.selectedObjectIDs.filter { object in
            guard let id, let item = snapshot.objects[object], snapshot.effectiveRenderVisible(objectID: object) else { return false }
            return item.collectionID == id || (current.descendants && snapshot.isCollection(item.collectionID, inside: id))
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                Picker("Collection", selection: Binding(get: { id?.uuidString ?? "" }, set: { key in
                    job.wrappedValue.collection = key
                    job.wrappedValue.only = nil
                })) {
                    if id == nil { Text("Choose collection").tag("") }
                    ForEach(collections) { item in
                        Text("\(item.name) · \(item.id.uuidString.prefix(6))").tag(item.id.uuidString)
                    }
                }.labelsHidden().frame(width: 213)
                TextField("Filename stem", text: job.stem).accessibilityLabel("Filename stem for export \(i+1)")
                Picker("Format", selection: Binding(get: { current.format }, set: { format in
                    job.wrappedValue.format = format
                    job.wrappedValue.sidecars = format == .obj ? true : nil
                })) {
                    ForEach(CollectionExportRecipe.formats, id: \.self) { format in
                        Text(format.rawValue.uppercased()).tag(format)
                    }
                }.labelsHidden().frame(width: 100)
                Button(role: .destructive) { recipe.jobs.remove(at: i) } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Remove export \(i+1)")
            }
            HStack {
                Toggle("Descendants", isOn: job.descendants)
                Toggle(current.only.map { "Selection (\($0.count))" } ?? "Selection only",
                       isOn: Binding(get: { current.only != nil }, set: { job.wrappedValue.only = $0 ? captured : nil }))
                    .disabled(current.only == nil && captured.isEmpty)
                    .help("Capture selected renderable objects inside this collection as stable IDs.")
                Toggle("Freeze frame", isOn: Binding(get: { current.frame != nil },
                                                       set: { job.wrappedValue.frame = $0 ? frame : nil }))
                if let value = current.frame {
                    TextField("Frame", value: Binding(get: { value }, set: { job.wrappedValue.frame = $0 }), format: .number)
                        .frame(width: 72)
                }
                if current.format == .obj {
                    Toggle("Include MTL", isOn: Binding(get: { current.sidecars == true }, set: { job.wrappedValue.sidecars = $0 }))
                }
            }.controlSize(.small)
        }
    }

    private func review(_ report: CollectionExportReport) -> some View {
        let combined = report.combined
        return VStack(alignment: .leading, spacing: 6) {
            Text("Conversion review").font(.headline)
            ForEach(report.entries, id: \.filename) { row in
                Text("\(row.filename) · \(row.members.count) members · \(row.externalDependencies.count) external dependencies · \(row.skippedHidden) hidden")
                ForEach(row.conversion.errors + row.conversion.warnings, id: \.id) { issue in
                    Text(issue.message).foregroundStyle(issue.severity == .error ? Color.red : .orange)
                }
                ForEach(row.conversion.losses, id: \.self) { item in
                    Text("\(item.code.rawValue) · \(item.message) \(item.affectedEntities.joined(separator: ", "))").font(.callout)
                }
            }
            ForEach(ExchangeLossCode.allCases.filter(combined.requiredLossCodes.contains), id: \.rawValue) { code in
                Toggle("Allow \(code.rawValue) loss for the reviewed rows", isOn: Binding(get: { approvals.contains(code) },
                    set: { enabled in if enabled { approvals.insert(code) } else { approvals.remove(code) } }))
            }
            if let step = combined.engineStep { EngineStepNote(text: step) }
        }
    }

    private var ready: Bool {
        guard let plan, plan.report.recipe == recipe else { return false }
        let report = plan.report.combined
        return !report.isBlocked && report.requiredLossCodes.isSubset(of: approvals)
    }

    private func add(_ collection: CollectionID? = nil) {
        guard recipe.jobs.count < CollectionExportRecipe.limit else { return }
        let id = collection ?? selection.activeObjectID.flatMap { snapshot.objects[$0]?.collectionID } ?? snapshot.rootCollectionID
        var number = recipe.jobs.count + 1
        while recipe.jobs.contains(where: { $0.stem.lowercased() == "collection_\(number)" }) { number += 1 }
        recipe.jobs.append(.init(collection: id.uuidString, stem: "Collection_\(number)", format: .glb))
    }

    private func reset() {
        plan = nil
        approvals = []
        message = nil
        failure = nil
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reset()
        do {
            var copy = try CollectionExportRecipe.read(url)
            for i in copy.jobs.indices {
                if let id = try? copy.jobs[i].resolve(in: snapshot) { copy.jobs[i].collection = id.uuidString }
            }
            recipe = copy
        } catch { failure = error.localizedDescription }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Collections.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try recipe.encoded().write(to: url, options: .atomic); failure = nil }
        catch { failure = error.localizedDescription }
    }

    private func preflight() {
        reset()
        let review = Task.detached { [recipe, snapshot] in try CollectionExportPlan(snapshot: snapshot, recipe: recipe) }
        work = Task {
            defer { work = nil }
            do { plan = try await withTaskCancellationHandler { try await review.value } onCancel: { review.cancel() } }
            catch { failure = error.localizedDescription }
        }
    }

    private func publish() {
        guard ready, let plan else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CollectionExports"
        panel.prompt = "Publish"
        panel.message = "Name a new folder. Existing folders are never replaced."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        failure = nil
        message = nil
        let task = Task.detached { [approvals] in try plan.publish(to: url, approved: approvals) }
        work = Task {
            defer { work = nil }
            do {
                try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                message = "Published \(plan.report.entries.count) files in \(url.path)"
            } catch { failure = error.localizedDescription }
        }
    }
}
