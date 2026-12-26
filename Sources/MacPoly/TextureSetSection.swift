import ImageIO
import Observation
import PolyCore
import PolyEvaluation
import SwiftUI

/// Draws shared textures beside the interface. It belongs to the document, so it goes on while the artist looks at another panel.
@MainActor
@Observable
final class TextureSetSession {
    enum Work: Sendable {
        case combine([ObjectID], TextureSetSettings)
        case bake([DetailPair], DetailBakeSettings)
    }

    private(set) var progress: Double?
    /// What the last run made, until the document changes its material.
    private(set) var result: TextureSetResult?
    /// The bake behind `result`.
    private(set) var baked: (pairs: [DetailPair], settings: DetailBakeSettings)?
    @ObservationIgnored private var job: Task<TextureSetResult, any Error>?
    @ObservationIgnored private var serial = 0

    var isRunning: Bool { progress != nil }

    func cancel() {
        serial += 1
        job?.cancel()
        job = nil
        progress = nil
    }

    func run(_ work: Work, in editor: DocumentEditorState) {
        guard !editor.hasActivePreview, editor.activePaintStroke == nil else {
            editor.reportTransientError("Apply or cancel the active preview first.")
            return
        }
        cancel()
        let serial = serial, snapshot = editor.snapshot, token = editor.history.request
        result = nil
        progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, self.serial == serial, self.progress != nil else { return }
                self.progress = max(self.progress ?? 0, value)
            }
        }
        let job = Task.detached(priority: .userInitiated) {
            switch work {
            case .combine(let ids, let settings): try TextureSetMaker.combine(ids, settings: settings, in: snapshot, progress: report)
            case .bake(let pairs, let settings): try TextureSetMaker.bake(pairs, settings: settings, in: snapshot, progress: report)
            }
        }
        self.job = job
        Task { [weak self, weak editor] in
            let outcome = await job.result
            guard let self, let editor, self.serial == serial else { return }
            self.job = nil
            self.progress = nil
            guard editor.history.accepts(token), !editor.hasActivePreview, editor.activePaintStroke == nil else {
                editor.reportTransientError("The document changed while the textures were being drawn. Nothing was applied. Try again.")
                return
            }
            do {
                let made = try outcome.get()
                guard editor.commit(made.command) else { return }
                self.result = made
                self.baked = if case .bake(let pairs, let settings) = work { (pairs, settings) } else { nil }
                if editor.shadingMode == .solid || editor.shadingMode == .wireframe {
                    editor.shadingMode = .materialPreview
                    editor.reevaluateScene()
                }
                let count = made.objectIDs.count, objects = count == 1 ? "1 object" : "\(count) objects"
                editor.statusBannerMessage = switch work {
                case .combine: made.sets.count == 1 ? "\(objects.capitalizedFirst) now share one material." : "\(objects.capitalizedFirst) now share \(made.sets.count) materials."
                case .bake: "Detail drawn onto \(objects)."
                }
            } catch is CancellationError {
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// One set of textures for several objects: from what they show now, or from their detailed models.
struct TextureSetSection: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    /// Shows another material in the editor above.
    let showMaterial: (MaterialID) -> Void
    @State var mode = Mode.combine
    @State private var set = TextureSetSettings()
    @State private var bake = DetailBakeSettings()
    @State private var packs: Bool?
    @State private var plan = TextureSetPlan()
    /// The selection that `plan` is about.
    @State private var planned = [ObjectID]()

    enum Mode: String, CaseIterable { case combine, detail }
    private static let sizes = [512, 1024, 2048, 4096]

    private var session: TextureSetSession { editor.textureSets }
    private var chosen: [ObjectID] {
        editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0]?.kind.meshData != nil }
    }

    /// Pairs by name first. Without any, the active object is the light model and the others are its detail.
    private var pairs: [DetailPair] {
        let ids = chosen, named = DetailPair.matching(ids.isEmpty ? nil : ids, in: editor.snapshot)
        guard named.isEmpty, ids.count > 1, let low = editor.selection.activeObjectID, ids.contains(low) else { return named }
        return [DetailPair(low: low, high: ids.filter { $0 != low })]
    }

    /// What the plan depends on.
    private struct Search: Equatable { let ids: [ObjectID], revision: UInt64 }

    private func makePlan(_ ids: [ObjectID]) async {
        let snapshot = editor.snapshot
        // Large meshes take a moment, so the panel does not wait for them.
        let found = await Task.detached(priority: .userInitiated) { TextureSetMaker.plan(ids, in: snapshot) }.value
        if !Task.isCancelled { (plan, planned) = (found, ids) }
    }

    private func materials(_ ids: [ObjectID]) -> [MaterialResource] {
        var seen = Set<MaterialID>()
        return ids.flatMap { editor.snapshot.objects[$0]?.kind.meshData?.materialSlots ?? [] }.compactMap { $0 }
            .filter { seen.insert($0).inserted }.compactMap { editor.snapshot.materials[$0] }
    }

    private func name(_ id: ObjectID) -> String { editor.snapshot.objects[id]?.name ?? "" }

    var body: some View {
        StudioSection("Shared Textures", systemImage: "square.grid.2x2", identifier: "macpoly.materials.textureSet") {
            StudioSegments(items: [
                .init(value: Mode.combine, title: "Combine", systemImage: "square.stack.3d.down.right", help: "One material for objects that already have textures",
                      identifier: "macpoly.materials.textureSet.combine"),
                .init(value: Mode.detail, title: "From Detail", systemImage: "wand.and.rays", help: "Draw a detailed model onto its light copy",
                      identifier: "macpoly.materials.textureSet.detail")
            ], selection: mode, fill: true) { mode = $0 }
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            OldBakeCard(editor: editor, light: false, ids: chosen)
            Group {
                switch mode {
                case .combine: combine
                case .detail: detail
                }
            }
            .disabled(session.isRunning)
            .task(id: Search(ids: mode == .combine ? chosen : [], revision: editor.snapshot.revision)) { await makePlan(mode == .combine ? chosen : []) }
            running
            if !session.isRunning, let result = session.result, result.sets.contains(where: { editor.snapshot.materials[$0.materialID] != nil }) { made(result) }
        }
    }

    // MARK: - Combine

    @ViewBuilder
    private var combine: some View {
        let ids = chosen, looks = materials(ids)
        // The last plan may be about objects that are not selected any more.
        let misfits = plan.misfits.filter { ids.contains($0.id) }, sets = planned == ids ? plan.sets : 1
        if ids.isEmpty {
            StudioHint("Select the objects that should share one material. They keep their look, and a game draws them faster.")
        } else {
            flow(looks, objects: ids.count, sets: sets)
            if sets > 1 {
                StudioHint("The materials differ in \(plan.differences), so this makes \(sets) sets in one step.")
                    .accessibilityIdentifier("macpoly.materials.textureSet.sets")
            }
            sizes(set.fitsPictures ? 0 : set.size, automatic: true) { size in
                set.fitsPictures = size == 0
                set.size = size == 0 ? TextureSetSettings().size : size
            }
            StudioSegments(items: [
                .init(value: TextureSetSettings.Detail.even, title: "Even Detail", systemImage: nil, help: "Every surface is equally sharp"),
                .init(value: .asBefore, title: "Detail as Before", systemImage: nil, help: "Objects with larger images stay sharper than the others")
            ], selection: set.detail, height: 22, fill: true) { set.detail = $0 }
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Toggle("Equal parts share a place", isOn: $set.sharesPlaces)
                .help("Copies with the same material use the same part of the image, which leaves more room for everything. Turn it off for baked light.")
                .accessibilityIdentifier("macpoly.materials.textureSet.share")
            fill($set.trims, $set.splits)
            let missing = TextureSetSettings.missingCopies(ids, in: editor.snapshot)
            if !misfits.isEmpty { misfitList(misfits, of: ids.count) } else if !missing.isEmpty {
                advice(missing.count == 1 ? "‘\(name(missing[0]))’ uses the same mesh as a selected object, so both have to join."
                                          : "\(missing.count) more objects use the same meshes as the selected ones, so all of them have to join.",
                       action: missing.count == 1 ? "Add It" : "Add \(missing.count) Copies", symbol: "plus.square.on.square",
                       help: "Selects the missing copies too", identifier: "macpoly.materials.textureSet.addCopies") {
                    editor.updateSelection { $0.selectedObjectIDs += missing }
                }
            }
            if !session.isRunning {
                Button(sets > 1 ? "Combine into \(sets) Sets" : ids.count == 1 ? "Make One Material" : "Combine \(ids.count) Objects") {
                    var settings = set
                    settings.name = freeName("Texture Set", ids)
                    session.run(.combine(ids, settings), in: editor)
                }
                .buttonStyle(.studioPrimary)
                .disabled(!missing.isEmpty || !misfits.isEmpty)
                .help(!misfits.isEmpty ? "Leave out what does not fit first" : !missing.isEmpty ? "Add the missing copies first" : "Draws the shared images and a new UV map. The old materials stay in the project, and one Undo takes everything back.")
                .accessibilityIdentifier("macpoly.materials.textureSet.make")
            }
        }
    }

    /// The materials that go in, and the one that comes out.
    private func flow(_ looks: [MaterialResource], objects: Int, sets: Int) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: -14) {
                ForEach(looks.prefix(looks.count > 4 ? 3 : 4)) { ball($0, size: 36) }
                if looks.count > 4 {
                    Text("+\(looks.count - 3)").font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .frame(width: 36, height: 36).background(colors.sidebar, in: Circle())
                        .overlay { Circle().fill(Color.primary.opacity(0.08)) }
                }
                if looks.isEmpty { Image(systemName: "circle.dashed").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary) }
            }
            Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(colors.accent.opacity(0.18))
                Image(systemName: "square.grid.2x2.fill").font(.system(size: 17)).foregroundStyle(colors.accent)
            }
            .frame(width: 40, height: 40)
            .overlay(alignment: .topTrailing) {
                if sets > 1 {
                    Text("\(sets)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17).background(colors.accent, in: Capsule()).offset(x: 6, y: -6)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(looks.count == 1 ? "1 material" : "\(looks.count) materials").font(.system(size: 12, weight: .semibold))
                Text(objects == 1 ? "on 1 object" : "on \(objects) objects").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .lineLimit(1).fixedSize()
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(looks.count) materials on \(objects) objects become \(sets > 1 ? "\(sets) sets" : "one")")
    }

    private func ball(_ material: MaterialResource, size: CGFloat) -> some View {
        let used = material.referencedImageIDs
        return StudioThumbnail(key: "set.\(material.id).\(material.hashValue)", group: "scene.\(material.id)", symbol: "circle.fill") {
            .material(material, images: editor.snapshot.images.filter { used.contains($0.key) })
        }
        .frame(width: size, height: size)
        .background(colors.sidebar, in: Circle())
        .help(material.name)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        let pairs = pairs
        if pairs.isEmpty {
            StudioHint("Put the detailed model and its light copy in the same place. Then name them Barrel_high and Barrel_low, or select both with the light one last.")
        } else {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(pairs.prefix(4), id: \.low) { pair in
                    HStack(spacing: 6) {
                        Text(pair.high.count == 1 ? name(pair.high[0]) : "\(name(pair.high[0])) and \(pair.high.count - 1) more")
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                        Text(name(pair.low)).fontWeight(.medium)
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1).truncationMode(.middle)
                }
                if pairs.count > 4 { StudioHint("and \(pairs.count - 4) more pairs") }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            let moves = DetailPair.moves(pairs, in: editor.snapshot)
            if !moves.isEmpty {
                advice(pairs.count == 1 ? "The detailed model is not in the same place as its light copy, so its detail would be missed."
                                        : "Some detailed models are not in the same place as their light copies, so their detail would be missed.",
                       action: "Put Them Together", symbol: "arrow.down.right.and.arrow.up.left",
                       help: "Moves the detailed model onto its light copy. Undo moves it back.", identifier: "macpoly.materials.textureSet.together") {
                    _ = editor.commit(.transformObjects(transforms: moves, label: "Put Detail in Place"))
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(DetailMap.allCases, id: \.self) { chip($0) }
            }
            if bake.maps.contains(where: { !$0.isShown }) {
                StudioHint("Curvature and height join the project's images for other tools. They do not change the material.")
            }
            sizes(bake.size) { bake.size = $0 }
            reach
            Toggle("New shared UV map", isOn: Binding(get: { packs ?? (pairs.count > 1) }, set: { packs = $0 }))
                .help("Gives every light model its own place in the image. Turn it off when their UV maps already fit together.")
                .accessibilityIdentifier("macpoly.materials.textureSet.pack")
            if packs ?? (pairs.count > 1) { fill($bake.trims, $bake.splits) }
            if !session.isRunning {
                Button(pairs.count == 1 ? "Draw Detail" : "Draw Detail onto \(pairs.count) Objects") {
                    var settings = bake
                    settings.packs = packs ?? (pairs.count > 1)
                    settings.name = freeName("Baked Textures", pairs.map(\.low))
                    session.run(.bake(pairs, settings), in: editor)
                }
                .buttonStyle(.studioPrimary)
                .disabled(bake.maps.isEmpty)
                .help(bake.maps.isEmpty ? "Choose at least one map" : "Draws the images and puts them on the light models. One Undo takes everything back.")
                .accessibilityIdentifier("macpoly.materials.textureSet.bake")
            }
        }
    }

    private func chip(_ map: DetailMap) -> some View {
        let on = bake.maps.contains(map)
        return Button {
            if on { bake.maps.remove(map) } else { bake.maps.insert(map) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: map.symbol).font(.system(size: 14, weight: .medium)).frame(height: 18)
                Text(map.displayName).font(.system(size: 10.5, weight: on ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(on ? colors.accent : Color.secondary)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(on ? colors.accent.opacity(0.16) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? colors.accent.opacity(0.55) : .clear, lineWidth: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "\(map.displayName) is drawn from the detailed model" : "\(map.displayName) stays as it is")
        .accessibilityLabel(map.displayName)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("macpoly.materials.textureSet.map.\(map.rawValue)")
    }

    private var reach: some View {
        HStack(spacing: 8) {
            Toggle("Find distance by itself", isOn: Binding(get: { bake.distance == nil }, set: { bake.distance = $0 ? nil : 0.05 }))
                .help("Looks for detail within a twentieth of each object's size")
                .accessibilityIdentifier("macpoly.materials.textureSet.autoDistance")
            Spacer(minLength: 0)
            if let distance = bake.distance {
                TextField("Distance", value: Binding(get: { distance }, set: { bake.distance = min(max($0, 1e-5), 1e4) }), format: .number.precision(.significantDigits(1...4)))
                    .textFieldStyle(.roundedBorder).frame(width: 64).multilineTextAlignment(.trailing)
                    .help("How far from the light model to look for detail")
                Text("m").foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
    }

    // MARK: - Shared parts

    private func misfitList(_ misfits: [TextureSetMisfit], of count: Int) -> some View {
        StudioMisfits(misfits: misfits, count: count, purpose: "join a set", identifier: "macpoly.materials.textureSet.leaveOut", editor: editor)
    }

    /// Something to put right first, with the button that does it.
    private func advice(_ text: String, action: String, symbol: String, help: String, identifier: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            Button(action, systemImage: symbol, action: perform)
                .controlSize(.small)
                .help(help)
                .accessibilityIdentifier(identifier)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private func fill(_ trims: Binding<Bool>, _ splits: Binding<Bool>) -> some View {
        Toggle("Cut rings and curves open", isOn: splits)
            .help("Gives rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty. The mesh stays as it is.")
            .accessibilityIdentifier("macpoly.materials.textureSet.cut")
        Toggle("Cut off the empty part", isOn: trims)
            .help("Makes the images flatter, such as 2048 × 256, when their lower part would stay empty. Everything stays as sharp. Turn it off for square images.")
            .accessibilityIdentifier("macpoly.materials.textureSet.trim")
    }

    private func sizes(_ size: Int, automatic: Bool = false, change: @escaping (Int) -> Void) -> some View {
        Picker("Image size", selection: Binding(get: { size }, set: change)) {
            if automatic { Text("As Needed").tag(0) }
            ForEach(Self.sizes, id: \.self) { Text("\(String($0)) px").tag($0) }
        }
        .controlSize(.small)
        .help(automatic ? "Width of all shared images. As Needed takes the smallest ones that hold as much as the present images, at most 2048." : "Width of all shared images. They are never higher than this.")
        .accessibilityIdentifier("macpoly.materials.textureSet.size")
    }

    /// Objects that already share a material of this name update it. Others get a name that is still free.
    private func freeName(_ base: String, _ ids: [ObjectID]) -> String {
        let present = materials(ids)
        if let first = present.first, present.allSatisfy({ $0.name.hasPrefix(base) && Set(editor.snapshot.objectsUsingMaterial($0.id)).isSubset(of: ids) }) { return first.name }
        let taken = Set(editor.snapshot.materials.values.map(\.name))
        return ([base] + (2...999).map { "\(base) \($0)" }).first { !taken.contains($0) } ?? base
    }

    @ViewBuilder
    private var running: some View {
        if let progress = session.progress {
            HStack(spacing: 8) {
                ProgressView(value: progress).accessibilityLabel("Drawing textures")
                Text("\(Int((progress * 100).rounded()))%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                Button("Cancel") { session.cancel() }
                    .controlSize(.small)
                    .help("Stops and changes nothing")
                    .accessibilityIdentifier("macpoly.materials.textureSet.cancel")
            }
        }
    }

    private func made(_ result: TextureSetResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(result.sets, id: \.materialID) { set in
                if let material = editor.snapshot.materials[set.materialID] { row(set, name: material.name) }
            }
            ForEach(result.notes, id: \.self) { StudioHint($0) }
            if !result.overlapping.isEmpty, let baked = session.baked, !baked.settings.packs, !session.isRunning {
                Button("Separate and Draw Again", systemImage: "square.on.square.dashed") {
                    var settings = baked.settings
                    settings.packs = true
                    packs = true
                    session.run(.bake(baked.pairs, settings), in: editor)
                }
                .controlSize(.small)
                .help("Gives every face its own place in a new UV map, then draws the detail again. Leave it when mirrored halves share a texture on purpose.")
                .accessibilityIdentifier("macpoly.materials.textureSet.separate")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func row(_ set: TextureSetResult.Made, name: String) -> some View {
        Button { showMaterial(set.materialID) } label: {
            HStack(spacing: 10) {
                if let id = set.images["color"], let image = editor.snapshot.images[id] {
                    TextureSheetPicture(image: image).frame(width: 64, height: 64)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 12.5, weight: .semibold))
                    Text("\(set.images.count) images, \(String(set.width)) × \(String(set.height))").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text("\(Int((set.coverage * 100).rounded()))% filled, \(set.pointsPerMeter.formatted(.number.precision(.significantDigits(1...3)))) px per meter")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Shows the new material")
        .accessibilityIdentifier("macpoly.materials.textureSet.result")
    }
}

/// Every selected object that does not fit, and why, with a button that takes them out of the selection.
struct StudioMisfits: View {
    @Environment(\.studioColors) private var colors
    let misfits: [TextureSetMisfit]
    /// Number of selected objects.
    let count: Int
    /// What they cannot do, such as "join a set".
    let purpose: String
    let identifier: String
    let editor: DocumentEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(misfits.count == count && count > 1 ? "None of these can \(purpose):" : misfits.count == 1 ? "1 object cannot \(purpose):" : "\(misfits.count) objects cannot \(purpose):")
                .font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(misfits.prefix(6), id: \.id) { misfit in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(misfit.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Spacer(minLength: 0)
                        Text(misfit.reason).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 11))
                    .help("\(misfit.name): \(misfit.reason)")
                }
                if misfits.count > 6 { StudioHint("and \(misfits.count - 6) more") }
            }
            if misfits.count < count {
                Button(misfits.count == 1 ? "Leave It Out" : "Leave Out \(misfits.count)", systemImage: "minus.square", action: leaveOut)
                    .controlSize(.small)
                    .help("Takes them out of the selection. The objects themselves stay as they are.")
                    .accessibilityIdentifier(identifier)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func leaveOut() {
        let out = Set(misfits.map(\.id))
        editor.updateSelection { selection in
            selection.selectedObjectIDs.removeAll { out.contains($0) }
            if let active = selection.activeObjectID, out.contains(active) { selection.activeObjectID = selection.selectedObjectIDs.last }
        }
    }
}

/// A small view of a shared image, decoded once.
struct TextureSheetPicture: View {
    let image: PolyCore.ImageResource
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            Color.primary.opacity(0.06)
            if let picture { Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
        .task(id: image.id) {
            let data = image.encodedBytes
            let small = await Task.detached(priority: .utility) { () -> CGImage? in
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 128] as CFDictionary
                return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
            }.value
            picture = small.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }
}

private extension DetailMap {
    var symbol: String {
        switch self {
        case .color: "paintpalette"
        case .roughness: "circle.dotted"
        case .metal: "shield.lefthalf.filled"
        case .glow: "sun.max"
        case .normal: "cube.transparent"
        case .occlusion: "circle.lefthalf.filled"
        case .curvature: "scribble.variable"
        case .height: "mountain.2"
        }
    }
}
