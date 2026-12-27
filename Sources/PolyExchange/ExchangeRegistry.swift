import Foundation
import PolyCore

/// Shared by the app, command line and framework clients. A format's declared
/// ceiling never substitutes for checking the selected scene and pose.
public enum ExchangeRegistry {
    public static var profiles: [ExchangeProfile] {
        ExchangeFormat.allCases.flatMap { format in
            ExchangeDirection.allCases.map { profile(format, direction: $0) }
        }
    }

    public static func profile(_ format: ExchangeFormat, direction: ExchangeDirection) -> ExchangeProfile {
        let axis = "Right handed, +Y up"
        switch format {
        case .spz:
            let reading = direction == .read
            return ExchangeProfile(format: format, direction: direction, units: "source units as m", axes: axis,
                native: [], partial: reading ? [.geometry, .colors, .alpha, .compressed] : [],
                notes: reading ? ["SPZ 2–4, up to one million splats and 32 MiB. No vendor extensions. The native package retains the original SPZ.", SPZSource.proxyMessage] :
                    ["SPZ is an import profile. Keep the native package or extract its unmodified source."], available: reading)
        case .glb, .gltf:
            var partial: Set<ExchangeCapability> = [.normals,.uvSets,.materials,.alpha,.cameras,.lights,
                .animation,.skin,.morph,.instances,.timing]
            var notes = ["glTF 2.0 triangle meshes, PBR and supported material extensions. Directional, point and spot lights use KHR_lights_punctual. Area lights, animated light intensity and authored visibility have no glTF form.",
                         "Skin, morph and transform channels are subject to the scene conversion report."]
            if direction == .read {
                partial.formUnion([.compressed,.sparse])
                notes.append("EXT and KHR meshopt streams and bounded sparse accessors. Draco supports the required sequential 2.2 position and UV0 profile only.")
            } else {
                partial.insert(.compressed)
                notes.append("Optional lossy Draco 2.2 positions and UV0. Shared placements use referenced meshes.")
            }
            if format == .gltf { notes.append("External buffers and PNG/JPEG images require an authorized directory on import.") }
            return ExchangeProfile(format: format, direction: direction, units: "m", axes: axis,
                                   native: [.geometry,.hierarchy], partial: partial, notes: notes)
        case .obj:
            return ExchangeProfile(format: format, direction: direction, units: "m by default", axes: axis,
                partial: [.geometry,.normals,.uvSets,.materials,.alpha],
                notes: ["Geometry and one UV set. No hierarchy or animation.",
                        "Optional Wavefront MTL carries diffuse color, opacity, Pr, Pm and diffuse PNG/JPEG. Import requires an authorized directory."])
        case .usd,.usda,.usdc,.usdz:
            var partial: Set<ExchangeCapability> = [.geometry,.hierarchy,.uvSets,.materials,.alpha,.cameras,.lights]
            partial.formUnion([.normals, .instances])
            partial.formUnion([.animation, .timing])
            partial.formUnion([.skin, .morph])
            if direction == .read { partial.insert(.caches) }
            if format != .usdz { partial.insert(.layers); partial.insert(.variants) }
            let composed = format == .usdz ? "The first layer in the archive is the scene. Text and binary layers and PNG or JPEG images inside the archive are read. System usdcat converts binary layers." :
                "Explicit directory required for referenced assets. System usdcat resolves approved layers, variant selections and binary crates."
            let directionNote = direction == .read ?
                "Imports the scene with materials, texture maps, skeletons, blend shapes, animation, built-in shapes, curves and smoothing settings. You choose between variants. Copies share one mesh. What is left out is named in the report." :
                "PreviewSurface, evaluated meshes, transform samples and shared placements. Characters keep their skeleton, skin weights and moving shape keys. .usd writes a root with a sublayer. Use writeVariants for named alternatives in .usd or .usda."
            return ExchangeProfile(format: format, direction: direction,
                units: direction == .read ? "metersPerUnit" : "m", axes: direction == .read ? "+Y or +Z up" : axis,
                partial: partial, notes: [composed, directionNote],
                available: format != .usdc || USDLayerExchange.hasConverter)
        default: return AdditionalExchange.profile(format, direction: direction)
        }
    }

    // Kept inside the legacy export plans too, so a direct exporter call cannot
    // bypass disclosures that were presented by the registry.
    static func appendAuthoringLosses(_ snapshot: DocumentSnapshot, to losses: inout [ExchangeLossItem], carriesGameAssets: Bool = false) {
        let extras = authoringResources(snapshot, carriesGameAssets: carriesGameAssets)
        if !extras.isEmpty {
            losses.append(.init(code: .hierarchy,
                message: "The exchange file omits native editing resources. Keep a native package.",
                affectedEntities: extras))
        }
    }

    static func authoringResources(_ snapshot: DocumentSnapshot, carriesGameAssets: Bool = false) -> [String] {
        var extras = [String]()
        if !carriesGameAssets, snapshot.objects.values.contains(where: { $0.gameAsset?.hasParts == true }) {
            extras.append("Detail levels and collision shapes")
        }
        // The formats for games carry it.
        if !carriesGameAssets, !snapshot.bakedLightMaps.isEmpty || snapshot.hasPointLight { extras.append("Baked light (GLB and FBX carry it)") }
        if !snapshot.libraryLinks.isEmpty { extras.append("Library links and local overrides") }
        if snapshot.geometrySources.values.contains(where: { if case .splats = $0 { return true }; return false }) {
            extras.append("Gaussian splats (sampled opaque proxy mesh only, no opacity or spherical harmonics)")
        }
        if !snapshot.textBlocks.isEmpty { extras.append("Document text blocks") }
        if snapshot.drawing != nil { extras.append("Drawing layers and exposures") }
        if snapshot.tracking != nil { extras.append("Tracking markers and solves") }
        if snapshot.sequenceTimeline != nil { extras.append("Sequence timeline and sound") }
        if snapshot.compositeGraph != nil { extras.append("Compositor") }
        if snapshot.objects.values.contains(where: { $0.kind.meshData?.faceControls.isEmpty == false }) {
            extras.append("Face sliders (their motion is delivered as shape key weights)")
        }
        if !snapshot.grooms.isEmpty { extras.append("Groom guides") }
        if !snapshot.paintStacks.isEmpty { extras.append("Paint layers (their flattened maps are delivered)") }
        if !snapshot.sculpts.isEmpty { extras.append("Sculpt levels and stroke history") }
        if snapshot.meshes.values.contains(where: \.hasFaceSets) { extras.append("Sculpt face sets") }
        if snapshot.usesPhysics { extras.append("Physics settings, joints and world (solved keys are ordinary animation)") }
        if snapshot.usesEffects { extras.append("Particle settings, force fields and the bonds of shattered pieces") }
        if snapshot.usesVolumes { extras.append(volumeLoss(snapshot)) }
        return extras
    }

    /// No exchange format here carries smoke, fire or fog, so each is named.
    static func volumeLoss(_ snapshot: DocumentSnapshot) -> String {
        let names = snapshot.objectOrder.compactMap { snapshot.objects[$0]?.volume == nil ? nil : snapshot.objects[$0]?.name }
        let shown = names.prefix(8).joined(separator: ", ") + (names.count > 8 ? " and \(names.count - 8) more" : "")
        return "Smoke, fire and fog, with their baked frames (\(shown))"
    }

    public static func preflight(_ format: ExchangeFormat, snapshot: DocumentSnapshot,
                                 selection: SelectionState? = nil, frame: Int? = nil,
                                 sidecars: Bool = false, expandObjectSelection: Bool = true,
                                 dracoBits: Int? = nil, gameAssets: GameAssetConvention? = nil, joinsColors: Bool = false, unlit: Bool = false,
                                 eightBones: Bool = false) -> ExchangeConversionReport {
        check(format, snapshot: snapshot, selection: selection, frame: frame, sidecars: sidecars,
              expandObjectSelection: expandObjectSelection, dracoBits: dracoBits, gameAssets: gameAssets, joinsColors: joinsColors, unlit: unlit, eightBones: eightBones)
            .notingReferencePictures(in: snapshot)
            .notingHeldObjects(in: snapshot, selection: selection.map { Set($0.selectedObjectIDs) }, expands: expandObjectSelection)
            .notingInsideOutParts(in: snapshot, selection: selection.map { Set($0.selectedObjectIDs) }, expands: expandObjectSelection)
    }

    private static func check(_ format: ExchangeFormat, snapshot: DocumentSnapshot,
                              selection: SelectionState?, frame: Int?, sidecars: Bool, expandObjectSelection: Bool,
                              dracoBits: Int?, gameAssets: GameAssetConvention?, joinsColors: Bool, unlit: Bool, eightBones: Bool) -> ExchangeConversionReport {
        let conventions = GameAssetConvention.supported(by: format)
        if let gameAssets, !conventions.contains(gameAssets) {
            return .init(errors: [.init(code: "exchange.profile", severity: .error,
                message: "\(gameAssets.displayName) detail levels and collision are not available for \(format.rawValue.uppercased()).",
                suggestedAction: conventions.isEmpty ? "Use GLB, glTF or FBX." : "Choose \(conventions.map(\.displayName).formatted(.list(type: .or).locale(Locale(identifier: "en_US")))), or export GLB or glTF.")])
        }
        if dracoBits != nil, format != .glb, format != .gltf {
            return .init(errors: [.init(code: "exchange.profile", severity: .error,
                                         message: "Draco compression is only available for GLB and glTF.")])
        }
        if unlit, format != .glb, format != .gltf {
            return .init(errors: [.init(code: "exchange.profile", severity: .error,
                                         message: "Unlit materials are only available for GLB and glTF. Set an unlit material in the engine instead.")])
        }
        if eightBones, format != .glb, format != .gltf, format != .fbx {
            return .init(errors: [.init(code: "exchange.profile", severity: .error,
                                         message: "Eight bones for each point are only available for GLB, glTF and FBX.")])
        }
        let id = profile(format, direction: .write)
        if !id.available || (sidecars && format != .obj) || (frame.map { !(-10_000_000...10_000_000).contains($0) } ?? false) {
            let message = !id.available ? id.notes.joined(separator: " ") :
                (sidecars && format != .obj ? "The sidecars option is only valid for OBJ." : "Frame exceeds the supported range.")
            return .init(errors: [.init(code: "exchange.profile", severity: .error, message: message)])
        }
        let ids = selection.map { Set($0.selectedObjectIDs) }
        switch format {
        case .glb, .gltf:
            var options = GLBExportOptions(selectedObjectIDs: ids, currentPoseFrame: frame, dracoBits: dracoBits, gameAssets: gameAssets)
            options.expandObjectSelection = expandObjectSelection
            options.joinsColors = joinsColors
            options.unlit = unlit
            options.eightBones = eightBones
            return GLBExporter.preflightGLBExport(snapshot: snapshot, options: options)
        case .obj:
            var options = OBJExportOptions(currentPoseFrame: frame, selectedObjectIDs: ids)
            options.expandObjectSelection = expandObjectSelection
            return sidecars ? OBJExchange.preflightWithMaterials(snapshot: snapshot, options: options) :
                              OBJExchange.preflightOBJExport(snapshot: snapshot, options: options)
        case .usd, .usda, .usdc, .usdz:
            var options = USDExportOptions(selectedObjectIDs: ids, currentPoseFrame: frame)
            options.takesHeldObjects = expandObjectSelection
            return USDExporter.preflightUSDExport(snapshot: snapshot, options: options)
        default: return AdditionalExchange.preflight(format, snapshot: snapshot, selection: selection, frame: frame,
                                                     expandObjectSelection: expandObjectSelection, gameAssets: gameAssets, joinsColors: joinsColors, eightBones: eightBones)
        }
    }

    @discardableResult
    public static func write(_ format: ExchangeFormat, snapshot: DocumentSnapshot, to url: URL,
                             selection: SelectionState? = nil, frame: Int? = nil,
                             approved: Set<ExchangeLossCode> = [], sidecars: Bool = false,
                             overwrite: Bool = false, expandObjectSelection: Bool = true,
                             dracoBits: Int? = nil, gameAssets: GameAssetConvention? = nil, joinsColors: Bool = false, unlit: Bool = false,
                                 eightBones: Bool = false) throws -> ExchangeConversionReport {
        var result = try publish(format, snapshot: snapshot, to: url, selection: selection, frame: frame, approved: approved,
                    sidecars: sidecars, overwrite: overwrite, expandObjectSelection: expandObjectSelection,
                    dracoBits: dracoBits, gameAssets: gameAssets, joinsColors: joinsColors, unlit: unlit, eightBones: eightBones)
            .notingReferencePictures(in: snapshot)
            .notingHeldObjects(in: snapshot, selection: selection.map { Set($0.selectedObjectIDs) }, expands: expandObjectSelection)
        let included = selection.map { snapshot.exportScope(Set($0.selectedObjectIDs), expands: expandObjectSelection) }
        let credits = Set(snapshot.objects.values.compactMap { object -> String? in
            guard included?.contains(object.id) != false else { return nil }
            return object.importSource?.credit
        })
        if !credits.isEmpty {
            let text = credits.sorted().joined(separator: "\n\n") + "\n"
            let target = url.appendingPathExtension("credits.txt")
            do {
                // Overwriting a scene never grants permission to replace a neighbor's file.
                try ExchangeFiles(target).publish(Data(text.utf8), overwrite: false)
                result.informationalNotes.append("Include \(target.lastPathComponent) when sharing this file.")
            } catch {
                result.warnings.append(.init(code: "exchange.credits", severity: .warning,
                    message: "The model was exported. Could not create \(target.lastPathComponent). Include these credits when sharing it.\n\(text)"))
            }
        }
        return result
    }

    private static func publish(_ format: ExchangeFormat, snapshot: DocumentSnapshot, to url: URL,
                                selection: SelectionState?, frame: Int?, approved: Set<ExchangeLossCode>, sidecars: Bool,
                                overwrite: Bool, expandObjectSelection: Bool,
                                dracoBits: Int?, gameAssets: GameAssetConvention?, joinsColors: Bool, unlit: Bool, eightBones: Bool) throws -> ExchangeConversionReport {
        guard url.pathExtension.lowercased() == format.rawValue else {
            throw ExchangeError.invalidInput("The destination extension does not match the selected profile.")
        }
        let report = preflight(format, snapshot: snapshot, selection: selection, frame: frame, sidecars: sidecars,
                               expandObjectSelection: expandObjectSelection, dracoBits: dracoBits, gameAssets: gameAssets, joinsColors: joinsColors, unlit: unlit, eightBones: eightBones)
        guard !report.isBlocked else { throw ExchangeError.blocked(report) }
        let missing = report.requiredLossCodes.subtracting(approved)
        guard missing.isEmpty else { throw ExchangeError.unapprovedLosses(missing, report) }
        let ids = selection.map { Set($0.selectedObjectIDs) }
        switch format {
        case .glb,.gltf:
            var options = GLBExportOptions(selectedObjectIDs: ids, currentPoseFrame: frame, approvedLosses: approved,
                                           dracoBits: dracoBits, gameAssets: gameAssets)
            options.expandObjectSelection = expandObjectSelection
            options.joinsColors = joinsColors
            options.unlit = unlit
            options.eightBones = eightBones
            if format == .gltf { return try GLTFExchange.write(snapshot, to: url, options: options, overwrite: overwrite) }
            let result = try GLBExporter.exportGLB(snapshot: snapshot, options: options)
            try ExchangeFiles(url).publish(result.data, overwrite: overwrite)
            return result.report
        case .obj:
            var options = OBJExportOptions(currentPoseFrame: frame, selectedObjectIDs: ids, approvedLosses: approved)
            options.expandObjectSelection = expandObjectSelection
            if sidecars { return try OBJExchange.exportWithMaterials(snapshot: snapshot, to: url, options: options, overwrite: overwrite) }
            let result = try OBJExchange.exportOBJ(snapshot: snapshot, options: options)
            try ExchangeFiles(url).publish(result.data, overwrite: overwrite)
            return result.report
        case .usd, .usda, .usdc, .usdz:
            var options = USDExportOptions(selectedObjectIDs: ids, currentPoseFrame: frame, approvedLosses: approved)
            options.takesHeldObjects = expandObjectSelection
            return try USDLayerExchange.write(snapshot, to: url, options: options, overwrite: overwrite)
        default:
            return try AdditionalExchange.write(format, snapshot: snapshot, to: url, selection: selection,
                                                frame: frame, approved: approved, overwrite: overwrite,
                                                expandObjectSelection: expandObjectSelection, gameAssets: gameAssets, joinsColors: joinsColors, eightBones: eightBones)
        }
    }

    public static func read(_ format: ExchangeFormat, from url: URL,
                            authorizedRoot: URL? = nil, options: SceneReadOptions = .init()) throws -> ExchangeImportResult {
        let title = url.deletingPathExtension().lastPathComponent
        switch format {
        case .spz: return try SplatImport.read(url)
        case .glb:
            return try GLBImporter.importGLB(data: ExchangeFiles.read(url), name: title).applyingStaticOnly(options.staticOnly)
        case .gltf:
            return try GLTFExchange.read(from: url, authorizedRoot: authorizedRoot).applyingStaticOnly(options.staticOnly)
        case .obj:
            if let authorizedRoot { return try OBJMaterials.read(from: url, authorizedRoot: authorizedRoot) }
            return try OBJExchange.importOBJ(data: ExchangeFiles.read(url), name: title)
        case .usd, .usda, .usdc, .usdz:
            let value = try USDLayerExchange.read(from: url, authorizedRoot: authorizedRoot, variants: options.variants)
            let snapshot = options.staticOnly ? value.snapshot.withoutMotion() : value.snapshot
            guard !snapshot.objects.isEmpty else { throw ExchangeError.unsupportedFeature("USD contains no importable objects.") }
            var bounds = BoundingBox3d.empty
            for obj in snapshot.objects.values {
                guard let meshID = obj.kind.meshData?.meshID, let mesh = snapshot.meshes[meshID] else { continue }
                bounds = bounds.union(mesh.bounds.transformed(by: snapshot.worldMatrix(objectID: obj.id)))
            }
            var result = ExchangeImportResult(snapshot: snapshot, bounds: bounds,
                report: .init(informationalNotes: profile(format, direction: .read).notes,
                              warnings: value.warnings.map { .init(code:"exchange.usd.import", severity: .warning, message: $0) }), variants: value.variants)
            result.authoredNames = value.authoredNames
            result.authoredParents = value.authoredParents
            return result
        default: return try AdditionalExchange.read(format, from: url, authorizedRoot: authorizedRoot, options: options)
        }
    }
}

extension ExchangeImportResult {
    /// Strip motion after resolving bind space. The object IDs and their
    /// authored paths survive, even for meshes detached from moving parents.
    func applyingStaticOnly(_ requested: Bool) -> Self {
        guard requested, !isPartialPreview else { return self }
        var still = Self(snapshot: snapshot.withoutMotion(), bounds: bounds, report: report, variants: variants)
        still.authoredNames = authoredNames
        still.authoredParents = authoredParents
        return still
    }
}

extension ExchangeConversionReport {
    /// Reference pictures guide the artist and are not part of the model, so leaving them out needs a note, not an approval.
    public func notingReferencePictures(in snapshot: DocumentSnapshot) -> Self {
        let note = "Reference pictures stay in MacPoly."
        guard !snapshot.referencePictures.isEmpty, !isBlocked, !informationalNotes.contains(note) else { return self }
        var result = self
        result.informationalNotes.append(note)
        return result
    }
}
