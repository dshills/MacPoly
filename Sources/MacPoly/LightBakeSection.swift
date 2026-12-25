import Observation
import PolyCore
import PolyEvaluation
import PolyMetal
import SwiftUI

/// Traces light beside the interface. It belongs to the document, so it goes on while the artist looks at another panel.
@MainActor
@Observable
final class LightBakeSession {
    private(set) var progress: Double?
    /// What the last run made.
    private(set) var result: LightBakeResult?
    private(set) var pointResult: PointLightResult?
    @ObservationIgnored private var job: Task<Made, any Error>?
    @ObservationIgnored private var serial = 0

    private enum Made: Sendable {
        case image(LightBakeResult), points(PointLightResult)
        var command: DocumentCommand { switch self { case .image(let made): made.command; case .points(let made): made.command } }
        var count: Int { switch self { case .image(let made): made.objectIDs.count; case .points(let made): made.objectIDs.count } }
    }

    var isRunning: Bool { progress != nil }

    func cancel() {
        serial += 1
        job?.cancel()
        job = nil
        progress = nil
    }

    func bake(_ ids: [ObjectID], settings: LightBakeSettings, intoPoints: Bool = false, in editor: DocumentEditorState) {
        guard !editor.hasActivePreview, editor.activePaintStroke == nil else {
            editor.reportTransientError("Apply or cancel the active preview first.")
            return
        }
        cancel()
        let serial = serial, snapshot = editor.snapshot, token = editor.history.request
        result = nil
        pointResult = nil
        progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, self.serial == serial, self.progress != nil else { return }
                self.progress = max(self.progress ?? 0, value)
            }
        }
        let job = Task.detached(priority: .userInitiated) { () throws -> Made in
            intoPoints ? .points(try LightBaker.bakePoints(ids, settings: settings, in: snapshot, progress: report))
                : .image(try LightBaker.bake(ids, settings: settings, in: snapshot, progress: report))
        }
        self.job = job
        Task { [weak self, weak editor] in
            let outcome = await job.result
            guard let self, let editor, self.serial == serial else { return }
            self.job = nil
            self.progress = nil
            guard editor.history.accepts(token), !editor.hasActivePreview, editor.activePaintStroke == nil else {
                editor.reportTransientError("The document changed while the light was being traced. Nothing was applied. Try again.")
                return
            }
            do {
                let made = try outcome.get()
                guard editor.commit(made.command) else { return }
                switch made {
                case .image(let result): self.result = result
                case .points(let result): self.pointResult = result
                }
                editor.showBakedLight(true)
                editor.statusBannerMessage = made.count == 1 ? "Light baked onto 1 object." : "Light baked onto \(made.count) objects."
            } catch is CancellationError {
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }
}

extension DocumentEditorState {
    /// Baked light only shows in the view with the light of the scene.
    func showBakedLight(_ on: Bool) {
        showsBakedLight = on
        if on, shadingMode != .sceneLit { shadingMode = .sceneLit }
        reevaluateScene()
    }
}

/// Light and shadow in a second UV map or in the points of the meshes, for games.
struct LightBakeSection: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    @State private var settings = LightBakeSettings()
    /// The person's choice. Until then, the kind of light that the selection already has.
    @State private var chosenPlace: Bool?

    private enum Quality: Int, CaseIterable {
        case draft = 16, good = 64, fine = 256
        var title: String { switch self { case .draft: "Draft"; case .good: "Good"; case .fine: "Fine" } }
        var symbol: String { switch self { case .draft: "hare"; case .good: "sparkle"; case .fine: "sparkles" } }
    }

    private var session: LightBakeSession { editor.lightBakes }
    private var chosen: [ObjectID] { editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0]?.kind.meshData != nil } }

    private func light(_ id: ObjectID) -> BakedLight? {
        editor.snapshot.objects[id]?.kind.meshData?.materialSlots.lazy.compactMap { $0.flatMap { editor.snapshot.materials[$0]?.bakedLight } }.first
    }

    private func hasPointLight(_ id: ObjectID) -> Bool {
        editor.snapshot.objects[id]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.hasPointLight == true
    }

    var body: some View {
        StudioSection("Baked Light", systemImage: "sun.max", identifier: "macpoly.materials.lightBake") {
            let ids = chosen, pointed = ids.filter(hasPointLight), lit = ids.filter { light($0) != nil || pointed.contains($0) }
            let inPoints = chosenPlace ?? !pointed.isEmpty
            let misfits = inPoints ? LightBaker.pointMisfits(ids, in: editor.snapshot) : LightBaker.misfits(ids, in: editor.snapshot)
            if editor.snapshot.hasBakedLight { comparison }
            OldBakeCard(editor: editor, light: true, ids: ids)
            if ids.isEmpty {
                StudioHint("Select the objects that should keep their light. A game then shows soft light and shadow at almost no cost.")
            } else {
                Group {
                    choices(inPoints: inPoints)
                    if !misfits.isEmpty { StudioMisfits(misfits: misfits, count: ids.count, purpose: "hold baked light", identifier: "macpoly.materials.lightBake.leaveOut", editor: editor) }
                }
                .disabled(session.isRunning)
                if !session.isRunning {
                    HStack(spacing: 8) {
                        Button(lit.count == ids.count ? "Bake Again" : ids.count == 1 ? "Bake Light" : "Bake Light onto \(ids.count) Objects") { session.bake(ids, settings: settings, intoPoints: inPoints, in: editor) }
                            .buttonStyle(.studioPrimary)
                            .disabled(!misfits.isEmpty)
                            .help(misfits.isEmpty ? "Traces lamps, sky and glow. Colors stay as they are, and one Undo takes everything back." : "Leave out what cannot hold light first")
                            .accessibilityIdentifier("macpoly.materials.lightBake.make")
                        if !lit.isEmpty {
                            Button("Remove") { remove(lit) }
                                .fixedSize()
                                .help("Takes the baked light away from the selected objects")
                                .accessibilityIdentifier("macpoly.materials.lightBake.remove")
                        }
                    }
                }
            }
            running
            if !session.isRunning, let id = ids.first(where: { light($0) != nil }), let baked = light(id), let image = editor.snapshot.images[baked.texture.imageID] {
                sheet(image)
            }
            if !session.isRunning, !pointed.isEmpty { pointCard(pointed) }
        }
    }

    /// Flips between the lamps of the scene and what a game will show.
    private var comparison: some View {
        StudioSegments(items: [
            .init(value: false, title: "Lamps", systemImage: "lightbulb", help: "Shows the lamps and the sky of the scene", identifier: "macpoly.materials.lightBake.lamps"),
            .init(value: true, title: "In the Game", systemImage: "gamecontroller", help: "Shows color times baked light, the way a game draws it", identifier: "macpoly.materials.lightBake.game")
        ], selection: editor.showsBakedLight && editor.shadingMode == .sceneLit, fill: true) { editor.showBakedLight($0) }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func choices(inPoints: Bool) -> some View {
        StudioSegments(items: [
            .init(value: false, title: "In an Image", systemImage: "photo", help: "Fine shadows on any shape. Needs an image and a second UV map.", identifier: "macpoly.materials.lightBake.image"),
            .init(value: true, title: "In the Points", systemImage: "point.3.connected.trianglepath.dotted", help: "No image and no second UV map. Shadows are as fine as the points of the mesh.", identifier: "macpoly.materials.lightBake.points")
        ], selection: inPoints, fill: true) { chosenPlace = $0 }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        StudioSegments(items: Quality.allCases.map {
            .init(value: $0.rawValue, title: $0.title, systemImage: $0.symbol, help: "\($0.rawValue) rays for each place that is traced", identifier: "macpoly.materials.lightBake.\($0.title.lowercased())")
        }, selection: settings.samples, height: 24, fill: true) { settings.samples = $0 }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        if inPoints {
            StudioHint("Costs a game almost nothing. Best for small props, because shadows are only as fine as the points of the mesh.")
        } else {
            Picker("Image size", selection: $settings.size) {
                ForEach([128, 256, 512, 1024, 2048], id: \.self) { Text("\(String($0)) px").tag($0) }
            }
            .controlSize(.small)
            .help("Light is soft, so a small image is enough. All selected objects share it.")
            .accessibilityIdentifier("macpoly.materials.lightBake.size")
        }
        Toggle("Light bounces between surfaces", isOn: Binding(get: { settings.bounces > 0 }, set: { settings.bounces = $0 ? 3 : 0 }))
            .help("A red wall then tints the floor beside it, and corners stay brighter")
            .accessibilityIdentifier("macpoly.materials.lightBake.bounces")
        if !inPoints {
            Toggle("Smooth out noise", isOn: $settings.smooths)
                .help("Evens the light out without crossing edges")
                .accessibilityIdentifier("macpoly.materials.lightBake.smooth")
        }
    }

    private func remove(_ ids: [ObjectID]) {
        do {
            guard editor.commit(try LightBaker.removal(ids, in: editor.snapshot)) else { return }
            if !editor.snapshot.hasBakedLight { editor.showBakedLight(false) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    @ViewBuilder
    private var running: some View {
        if let progress = session.progress {
            HStack(spacing: 8) {
                ProgressView(value: progress).accessibilityLabel("Tracing light")
                Text("\(Int((progress * 100).rounded()))%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                Button("Cancel") { session.cancel() }
                    .controlSize(.small)
                    .help("Stops and changes nothing")
                    .accessibilityIdentifier("macpoly.materials.lightBake.cancel")
            }
        }
    }

    private func pointCard(_ ids: [ObjectID]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 20)).foregroundStyle(colors.accent).frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Light in the points").font(.system(size: 12.5, weight: .semibold))
                    Text(ids.count == 1 ? "1 object, no image" : "\(ids.count) objects, no image").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            if let result = session.pointResult, !Set(result.objectIDs).isDisjoint(with: ids) { ForEach(result.notes, id: \.self) { StudioHint($0) } }
            StudioHint("GLB and FBX write it into the vertex colors. Use an unlit material in the engine.")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.materials.lightBake.pointCard")
    }

    private func sheet(_ image: PolyCore.ImageResource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextureSheetPicture(image: image).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Light in the second UV map").font(.system(size: 12.5, weight: .semibold))
                    Text("1 image, \(String(image.width)) × \(String(image.height))").font(.system(size: 11)).foregroundStyle(.secondary)
                    if let result = session.result, result.imageID == image.id {
                        Text("\(result.pointsPerMeter.formatted(.number.precision(.significantDigits(1...3)))) px per meter").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            if let result = session.result, result.imageID == image.id { ForEach(result.notes, id: \.self) { StudioHint($0) } }
            StudioHint("Bake again after moving lamps or objects. GLB and FBX carry the second UV map.")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
