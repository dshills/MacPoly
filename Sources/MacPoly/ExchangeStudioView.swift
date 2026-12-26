import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyExchange
import PolyStorage

/// An immutable revision is reviewed and written together. Imports publish a
/// separate, verified native document, preserving IDs, skeletons and animation.
struct ExchangeStudioView: View {
    let snapshot: DocumentSnapshot
    let selection: SelectionState
    let frame: Int
    private let source: URL?
    let close: () -> Void
    @State private var format = ExchangeFormat.gltf
    @State private var direction = ExchangeDirection.write
    @State private var sidecars = false
    @State private var draco = false
    @State private var joins = false
    @State private var keepsLight = false
    @State private var keepsBones = false
    /// The last export check found points with more than four bones. It stays while the next check runs.
    @State private var hasMoreBones = false
    @State private var engine: GameAssetConvention?
    @State private var precision = 14
    @State private var svgCurves = false
    @State private var selected = false
    @State private var pose = false
    @State private var includesBlinking = true
    @State private var root: URL?
    @State private var check: ExchangeConversionReport?
    @State private var approvals = Set<ExchangeLossCode>()
    @State private var imported: ExchangeImportResult?
    @State private var failure: String?
    @State private var busy = false
    @State private var showBatch = false
    @State private var readSource = false

    init(snapshot: DocumentSnapshot, selection: SelectionState, frame: Int, source: (format: ExchangeFormat, url: URL)? = nil, writes: ExchangeFormat? = nil,
         close: @escaping () -> Void) {
        self.snapshot = snapshot
        self.selection = selection
        self.frame = frame
        self.source = source?.url
        self.close = close
        if let writes { _format = State(initialValue: writes) }
        if let source {
            _format = State(initialValue: source.format)
            _direction = State(initialValue: .read)
        }
    }

    private var importCurves: Bool { direction == .read && format == .svg && svgCurves }
    private var profile: ExchangeProfile {
        importCurves ? SVGCurveImport.profile : ExchangeRegistry.profile(format, direction: direction)
    }
    private var needsMTL: Bool { format == .obj && sidecars }
    private var dracoBits: Int? {
        draco && direction == .write && (format == .glb || format == .gltf) ? precision : nil
    }
    /// Nil lets the writer use the standard convention of the format.
    private var gameAssets: GameAssetConvention? {
        guard direction == .write, let engine, GameAssetConvention.supported(by: format).contains(engine) else { return nil }
        return engine
    }
    private var showsEngine: Bool {
        direction == .write && !GameAssetConvention.supported(by: format).isEmpty
            && (snapshot.objects.values.contains { $0.gameAsset?.hasParts == true } || format == .fbx && hasSurfacePictures)
    }
    /// FBX puts these beside the file, in another order for each engine.
    private var hasSurfacePictures: Bool {
        snapshot.materials.values.contains { $0.metallicRoughnessTexture != nil || $0.occlusionTexture != nil }
    }
    private var joinsColors: Bool { joins && canJoin }
    private var unlit: Bool { keepsLight && canBeUnlit }
    private var eightBones: Bool { keepsBones && canKeepBones }
    private var canKeepBones: Bool { direction == .write && [.glb, .gltf, .fbx].contains(format) }
    private var canBeUnlit: Bool { direction == .write && (format == .glb || format == .gltf) && snapshot.hasPointLight }
    private var canJoin: Bool { direction == .write && !GameAssetConvention.supported(by: format).isEmpty }
    private var reviewKey: String { "\(joinsColors)/\(unlit)/\(eightBones)/\(includesBlinking)/\(gameAssets?.rawValue ?? "")/\(profile.id)/\(importCurves)/\(needsMTL)/\(dracoBits ?? 0)/\(selected)/\(pose)/\(root?.path ?? "")" }
    private var showsBlinking: Bool { !pose && [.glb, .gltf, .fbx].contains(format) && snapshot.hasBlinking && !snapshot.clips.isEmpty }
    private var scene: DocumentSnapshot { showsBlinking && !includesBlinking ? snapshot.withoutBlinking() : snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Operation", selection: $direction) {
                    Text("Export").tag(ExchangeDirection.write)
                    Text("Import").tag(ExchangeDirection.read)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                Spacer()
                Button("Collection Batch…") { showBatch = true }
                Picker("Format", selection: $format) {
                    ForEach(ExchangeFormat.allCases, id: \.self) { item in
                        Text(item.rawValue.uppercased()).tag(item)
                    }
                }.frame(width: 160)
            }
            Text("\(profile.id)   ·   \(profile.units)   ·   \(profile.axes)").font(.subheadline).foregroundStyle(.secondary)
            ForEach(profile.notes, id: \.self) { Text($0).font(.callout).fixedSize(horizontal: false, vertical: true) }
            DisclosureGroup("Supported channels") {
                ForEach([ExchangeSupport.native,.partial,.unsupported], id: \.rawValue) { status in
                    LabeledContent(status.rawValue.capitalized) {
                        Text(ExchangeCapability.allCases.filter { profile[$0] == status }.map(\.rawValue).joined(separator: ", "))
                            .font(.caption).multilineTextAlignment(.trailing)
                    }
                }
            }
            Divider()
            if direction == .write {
                HStack {
                    Toggle("Selection only", isOn: $selected).disabled(selection.selectedObjectIDs.isEmpty)
                    Toggle("Freeze frame \(frame)", isOn: $pose)
                    if format == .obj { Toggle("Include MTL", isOn: $sidecars) }
                    if format == .glb || format == .gltf {
                        Toggle("Draco", isOn: $draco)
                            .accessibilityIdentifier("macpoly.exchange.draco")
                        if draco {
                            Stepper("\(precision) bits", value: $precision, in: 8...20)
                                .accessibilityLabel("Draco precision")
                                .accessibilityValue("\(precision) bits")
                        }
                    }
                }
                if canJoin { JoinColorsOption(isOn: $joins, report: check?.materialJoin) }
                if canBeUnlit { UnlitOption(isOn: $keepsLight) }
                if canKeepBones, hasMoreBones { EightBonesOption(isOn: $keepsBones) }
                if showsBlinking {
                    Toggle("Include automatic blinking", isOn: $includesBlinking)
                        .help("Turn this off when your game blinks the eyes itself")
                        .accessibilityIdentifier("macpoly.exchange.profileBlinking")
                }
                if showsEngine {
                    Picker("Game engine", selection: Binding(
                        get: { gameAssets ?? GameAssetConvention.standard(for: format) ?? .gltf }, set: { engine = $0 })) {
                        ForEach(GameAssetConvention.supported(by: format), id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .frame(maxWidth: 340)
                    .help("Each engine reads detail levels, collision and surface pictures in its own way.")
                    .accessibilityIdentifier("macpoly.exchange.engine")
                }
            } else {
                Text("Import into a new MacPoly document. Existing files will remain unchanged.").font(.caption)
                HStack {
                    Button("Choose Source…", action: readFile).disabled(!profile.available)
                    if format == .svg {
                        Toggle("Editable Bézier curves", isOn: $svgCurves)
                            .accessibilityIdentifier("macpoly.exchange.svgCurves")
                    }
                    if [.obj,.gltf,.fbx,.usd,.usda,.usdc].contains(format) {
                        Button("Authorize Folder…", action: chooseRoot)
                        if let root {
                            Text(root.path).lineLimit(1).truncationMode(.middle)
                            Button("Clear") { self.root = nil }
                        }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let check {
                        if direction == .read, let imported {
                            Text("Ready to import \(imported.snapshot.objects.count) objects and \(imported.snapshot.meshes.count) meshes.")
                        } else if check.losses.isEmpty && !check.isBlocked { Text("No approval required.") }
                        if let step = check.engineStep { EngineStepNote(text: step) }
                        ForEach(Array(check.errors + check.warnings), id: \.id) { diagnostic in
                            Text(diagnostic.message).foregroundStyle(diagnostic.severity == .error ? Color.red : .orange)
                        }
                        ForEach(ExchangeLossCode.allCases.filter(check.requiredLossCodes.contains), id: \.rawValue) { code in
                            Toggle("Allow \(code.rawValue) loss", isOn: approval(code)).font(.headline)
                            ForEach(check.losses.filter { $0.code == code }, id: \.self) { item in
                                Text(item.message).font(.callout)
                                if !item.affectedEntities.isEmpty {
                                    Text(item.affectedEntities.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else if direction == .write { ProgressView("Reviewing scene…") }
                    if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
                Button(direction == .write ? "Export…" : "Save Imported Copy…", action: publish)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
            }
        }
        .padding(20).frame(width: 600, height: 555).disabled(busy)
        .task(id: reviewKey) {
            failure = nil
            check = nil
            imported = nil
            approvals.removeAll()
            guard direction == .write else {
                if let source, !readSource {
                    readSource = true
                    read(source)
                }
                return
            }
            let target = format, ids = selected ? selection : nil, current = pose ? frame : nil, mtl = needsMTL, bits = dracoBits, assets = gameAssets, joined = joinsColors, plain = unlit, bones = eightBones
            let report = await Task.detached { [snapshot = scene] in
                ExchangeRegistry.preflight(target, snapshot: snapshot, selection: ids, frame: current, sidecars: mtl, dracoBits: bits, gameAssets: assets, joinsColors: joined, unlit: plain, eightBones: bones)
            }.value
            if !Task.isCancelled {
                check = report
                hasMoreBones = report.pointsWithMoreBones != nil
            }
        }
        .sheet(isPresented: $showBatch) {
            CollectionExportSheet(snapshot: snapshot, selection: selection, frame: frame)
        }
        .accessibilityIdentifier("macpoly.exchange.profiles")
    }

    private var ready: Bool {
        guard profile.available, let check, !check.isBlocked, check.requiredLossCodes.isSubset(of: approvals) else { return false }
        return direction == .write || imported?.isPartialPreview == false
    }

    private func approval(_ code: ExchangeLossCode) -> Binding<Bool> {
        Binding(get: { approvals.contains(code) }, set: { enabled in
            if enabled { approvals.insert(code) } else { approvals.remove(code) }
        })
    }

    private func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK { root = panel.url }
    }

    private func readFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        read(url)
    }

    private func read(_ url: URL) {
        failure = nil
        imported = nil
        check = nil
        busy = true
        let target = format, folder = root, curves = importCurves
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached {
                    try curves ? SVGCurveImport.read(url) : ExchangeRegistry.read(target, from: url, authorizedRoot: folder).remembering(url)
                }.value
                imported = result
                check = result.report
            } catch { failure = error.localizedDescription }
        }
    }

    private func publish() {
        guard ready else { return }
        let panel = NSSavePanel()
        let ext = direction == .write ? format.rawValue : "macpoly"
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = (imported?.snapshot.name ?? snapshot.name) + "." + ext
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        failure = nil
        let target = format, ids = selected ? selection : nil, current = pose ? frame : nil, mtl = needsMTL, bits = dracoBits, assets = gameAssets, joined = joinsColors, plain = unlit, bones = eightBones
        let approved = approvals, copy = imported?.snapshot
        Task {
            defer { busy = false }
            do {
                let warning = try await Task.detached { [snapshot = scene] () throws -> String? in
                    if let copy {
                        try PackageWriter().publishImport(copy, to: url)
                        return nil
                    } else {
                        let report = try ExchangeRegistry.write(target, snapshot: snapshot, to: url, selection: ids, frame: current,
                            approved: approved, sidecars: mtl, overwrite: true, dracoBits: bits, gameAssets: assets, joinsColors: joined, unlit: plain, eightBones: bones)
                        return report.warnings.first { $0.code == "exchange.credits" }?.message
                    }
                }.value
                if let warning { failure = warning; return }
                close()
                if copy != nil { NSWorkspace.shared.open(url) }
            } catch { failure = error.localizedDescription }
        }
    }
}
