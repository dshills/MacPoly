import Foundation
import Observation

public enum SessionReportKind: String, Sendable {
    case operation = "Operation", undo = "Undo", redo = "Redo"
    case information = "Info", warning = "Warning", error = "Error"
}

public enum SessionReportFilter: String, CaseIterable, Sendable {
    case all = "All", operations = "Operations", replayable = "Replayable"
    case reports = "Reports", warnings = "Warnings", errors = "Errors"

    func includes(_ report: SessionReport) -> Bool {
        switch self {
        case .all: true
        case .operations: [.operation,.undo,.redo].contains(report.kind)
        case .replayable: report.supportsReplay
        case .reports: [.information,.warning,.error].contains(report.kind)
        case .warnings: report.kind == .warning
        case .errors: report.kind == .error
        }
    }
}

public struct SessionReport: Identifiable, Sendable {
    public let id = UUID()
    public let number: UInt64
    public let timestamp = Date()
    public let revision: UInt64
    public let kind: SessionReportKind
    public let title: String
    public let detail: String
    public let objectID: ObjectID?
    public let diagnosticID: UUID?
    fileprivate let diagnosticTarget: UUID?
    let recipe: SessionReplay?

    public var supportsReplay: Bool { recipe != nil }
    public var copyText: String {
        let target = objectID.map { " · object " + $0.uuidString } ?? ""
        return "#\(number)  \(timestamp.ISO8601Format())  r\(revision)  \(kind.rawValue)  \(title)\(target)\n\(detail)"
    }
}

/// One serialized history owner, opt-in, in memory only. Keep displayable
/// summaries separate from native error strings, command labels and raw payloads.
public final class SessionReportLog: Observable {
    private let registrar = ObservationRegistrar()
    private var rows = [SessionReport]()
    private var next: UInt64 = 1
    private var active = Set<DiagnosticKey>()
    private var overflow = 0
    private var pending: Operation?
    public let capacity: Int

    init(capacity: Int) { self.capacity = min(500,max(1,capacity)) }

    public var entries: [SessionReport] {
        registrar.access(self,keyPath:\.entries)
        return rows
    }

    public func entry(_ id: UUID) -> SessionReport? { entries.first { $0.id == id } }

    public func search(_ query: String, filter: SessionReportFilter = .all) -> [SessionReport] {
        let needle = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return entries.filter { filter.includes($0) && (needle.isEmpty || $0.copyText.localizedStandardContains(needle)) }
    }

    /// Resolve the current diagnostic only on demand. Match regenerated IDs
    /// by a known code, severity and canonical entity, never by message text.
    public func resolveDiagnostic(_ id: UUID, in current: [DiagnosticItem]) -> DiagnosticItem? {
        guard let row = entry(id), let diagnostic = row.diagnosticID else { return nil }
        if let exact = current.first(where:{ $0.id == diagnostic }) { return exact }
        guard let target = row.diagnosticTarget, Self.knownCodes.contains(row.title) else { return nil }
        return current.first {
            $0.code == row.title && $0.severity.rawValue == row.kind.rawValue.lowercased()
                && $0.targetEntity.flatMap { UUID(uuidString:$0) } == target
        }
    }

    public func clear() {
        registrar.withMutation(of:self,keyPath:\.entries) { rows.removeAll() }
        // Keep the de-duplication state until the live diagnostic resolves.
        pending = nil
    }

    private func append(_ kind: SessionReportKind, _ title: String, _ detail: String, revision: UInt64,
                        object: ObjectID? = nil, diagnostic: UUID? = nil, target: UUID? = nil, recipe: SessionReplay? = nil) {
        let row = SessionReport(number:next,revision:revision,kind:kind,title:title,detail:detail,
                                objectID:object,diagnosticID:diagnostic,diagnosticTarget:target,recipe:recipe)
        next &+= 1
        registrar.withMutation(of:self,keyPath:\.entries) {
            if rows.count >= capacity { rows.removeFirst() }
            rows.append(row)
        }
    }

    private struct Operation {
        let title: String
        let recipe: SessionReplay?
        init(_ command: DocumentCommand, _ outcome: TransactionOutcome) {
            let edit: DocumentCommand
            if case .batch(let commands,_) = command, commands.count == 2, case .requireRevision = commands[0] {
                edit = commands[1]
            } else { edit = command }
            title = edit.reportTitle
            recipe = SessionReplay(edit,outcome:outcome)
        }
    }

    func preview(_ command: DocumentCommand, _ outcome: TransactionOutcome) {
        pending = Operation(command,outcome)
    }

    func cancelPreview() { pending = nil }

    func completed(_ result: HistoryCommitResult, revision: UInt64, command: DocumentCommand? = nil, title: String? = nil) {
        switch result {
        case .committed(let newRevision,let evicted,let outcome):
            let value = command.map { Operation($0,outcome) } ?? pending
            let ids = outcome.inversePatch.affectedObjectIDs
            let source = command == nil && title == nil ? "Confirmed preview" : "Committed"
            let domains = outcome.changes.domains.map(\.rawValue).sorted().joined(separator:", ")
            var detail = "\(source) · \(ids.count) affected objects · r\(revision) → r\(newRevision)"
            if !domains.isEmpty { detail += "\nChanged " + domains }
            if let recipe = value?.recipe { detail += "\n" + recipe.parameters }
            append(.operation,title ?? value?.title ?? "Preview edit",detail,revision:newRevision,
                   object:ids.first,recipe:value?.recipe)
            pending = nil
            if evicted > 0 {
                append(.warning,"History budget","Removed \(evicted) older undo entries.",revision:newRevision)
            }
            for item in outcome.diagnostics.prefix(64) {
                diagnostic(item,scene:outcome.snapshot,key:DiagnosticKey(item))
            }
        case .requiresConfirmation:
            append(.warning,"Undo budget exceeded","The edit needs explicit approval to continue without undo.",revision:revision)
        case .failed(let error):
            rejected(error,revision:revision,title:command?.reportTitle ?? "Preview")
        }
    }

    func rejected(_ error: PolyCoreError, revision: UInt64, title: String) {
        let detail: String
        var object: ObjectID?
        switch error {
        case .objectNotFound(let id):
            object = id
            detail = "The targeted object no longer exists."
        case .objectLocked(let id):
            object = id
            detail = "Unlock the object or its collection before editing."
        case .invalidTransform: detail = "Check transform values and scale."
        case .invalidPreviewState: detail = "Apply or cancel the active preview first."
        case .readOnlyDocument: detail = "Save an editable copy first."
        case .staleRevision: detail = "The document changed. Review the latest revision."
        case .geometryFailure: detail = "Geometry validation failed. Check mesh diagnostics."
        case .hierarchyCycle: detail = "The requested parenting would create a cycle."
        case .materialNotFound: detail = "The recorded material is missing."
        case .collectionNotFound: detail = "The recorded collection is missing."
        case .meshNotFound: detail = "The recorded mesh is missing."
        default: detail = "The edit was rejected. Check the current selection and operator settings."
        }
        append(.error,title+" rejected",detail,revision:revision,object:object)
    }

    public func editorRejected(revision: UInt64) {
        append(.error,"Editor action rejected","See the status banner for details of the current error.",revision:revision)
    }

    func moved(undo: Bool, from: UInt64, to: UInt64) {
        let edit = rows.last { $0.kind == .operation && $0.revision == (undo ? from : to) }
        append(undo ? .undo : .redo,edit?.title ?? "History navigation","r\(from) → r\(to)",
               revision:to,object:edit?.objectID)
    }

    private struct DiagnosticKey: Hashable {
        let code: String
        let severity: DiagnosticSeverity
        let target: UUID?
        init(_ item: DiagnosticItem) {
            code = knownCodes.contains(item.code) ? item.code : "SCENE_DIAGNOSTIC"
            severity = item.severity
            target = item.targetEntity.flatMap { UUID(uuidString:$0) }
        }
    }

    /// Called by the editor for committed scene evaluation. Evaluators issue
    /// fresh diagnostic UUIDs every frame, so de-duplicate by stable fields.
    public func observeDiagnostics(_ items: [DiagnosticItem], scene: DocumentSnapshot) {
        if items.isEmpty && active.isEmpty && overflow == 0 { return }
        var seen = Set<DiagnosticKey>()
        for item in items.prefix(128) {
            let key = DiagnosticKey(item)
            if seen.insert(key).inserted && !active.contains(key) { diagnostic(item,scene:scene,key:key) }
        }
        active = seen
        let excess = max(0,items.count-128)
        if excess > 0 && excess != overflow {
            append(.warning,"More diagnostics","\(excess) additional items in Scene Diagnostics.",revision:scene.revision)
        }
        overflow = excess
    }

    private func diagnostic(_ item: DiagnosticItem, scene: DocumentSnapshot, key: DiagnosticKey) {
        let target = key.target.flatMap { ObjectID(uuidString:$0.uuidString) }
        let object = target.flatMap { scene.objects[$0] == nil ? nil : $0 }
        let kind: SessionReportKind = switch item.severity {
        case .info: .information
        case .warning: .warning
        case .error: .error
        }
        let action: String
        switch key.code {
        case "DOC_RECOVERY_UNPROTECTED": action = "Check disk space and permissions for recovery."
        case "SCENE_DIAGNOSTIC": action = "Inspect Scene Diagnostics. Unrecognized codes and raw details are private."
        default:
            let title = key.code.split(separator:"_").dropFirst().joined(separator:" ").capitalized
            action = title + ". Check Scene Diagnostics for the current details."
        }
        append(kind,key.code,action,revision:scene.revision,object:object,diagnostic:item.id,target:key.target)
    }

    private static let knownCodes: Set<String> = [
        "DOC_RECOVERY_UNPROTECTED",
        "ANIM_ACTION_MISSING", "ANIM_CLIP_NOT_FOUND", "ANIM_INVALID_FOCAL_LENGTH",
        "ANIM_NEGATIVE_LIGHT_INTENSITY", "ANIM_NONFINITE_VALUE", "ANIM_PROPERTY_DRIVER",
        "ANIM_SCALE_NONFINITE", "ANIM_SCALE_ZERO_CROSSING", "ANIM_UNSUPPORTED_QUAT_CUBIC",
        "EVAL_CORRUPT_IMAGE", "EVAL_INVALID_CONSTRAINT", "EVAL_MISSING_IMAGE", "EVAL_MISSING_MATERIAL",
        "EVAL_MISSING_MESH", "EVAL_PLACEMENT_LIMIT", "EVAL_TRIANGULATION_FAILED",
        "GEOMETRY_FONT_SUBSTITUTION", "GEONODE_EVAL_FAILED", "GROOM_EVALUATION_FAILED",
        "GROOM_MISSING_SURFACE", "GROOM_SURFACE_DELETED", "MODIFIER_RESOURCE_LIMIT",
        "MOD_ARRAY_DEGENERATE_SCALE", "MOD_ARRAY_INVALID_COUNT", "MOD_ARRAY_LIMIT_EXCEEDED",
        "MOD_ARRAY_NONFINITE", "MOD_BEVEL_INVALID_ANGLE", "MOD_BEVEL_INVALID_SEGMENTS",
        "MOD_BEVEL_INVALID_WIDTH", "MOD_DEFORM_INVALID_PARAMS", "MOD_DISPLACE_INVALID_PARAMS",
        "MOD_MIRROR_INVALID_TOLERANCE", "MOD_READ_ONLY_BASE", "MOD_SCREW_ERR", "MOD_SCREW_LIMIT",
        "MOD_SOLIDIFY_INVALID_OFFSET", "MOD_SOLIDIFY_INVALID_THICKNESS", "MOD_SUBDIVIDE_INVALID_LEVELS",
        "MOD_SUBDIVIDE_INVALID_VIEWPORT_LEVELS", "MOD_SURFACE_TARGET", "MOD_WIREFRAME_ERR",
        "MOD_WIREFRAME_LIMIT", "SURFACE_PARTIAL"
    ]
}

// Do not reuse undoLabel. Labels can contain object names, scripts and file paths.
// This exhaustive switch forces a privacy decision when adding a command.
private extension DocumentCommand {
    var reportTitle: String {
        switch self {
        case .addGeometry: return "Add Geometry"
        case .reviseGeometry: return "Edit Geometry Source"
        case .convertGeometry(_, let duplicate): return duplicate ? "Convert Copy to Mesh" : "Convert to Mesh"
        case .addObject: return "Add Object"
        case .addPrimitive(_,let kind,_,_,_,_,_): return "Add \(kind.defaultName)"
        case .renameObject: return "Rename Object"
        case .deleteObjects: return "Delete Objects"
        case .duplicateObjects(_, let linked, _): return linked ? "Duplicate Linked" : "Duplicate Objects"
        case .setTransform: return "Transform Object"
        case .transformObjects: return "Transform Objects"
        case .reparentObject: return "Reparent Object"
        case .setOrigin: return "Set Origin"
        case .applyObjectTransform: return "Apply Transform"
        case .makeMeshUnique: return "Make Mesh Unique"
        case .setVisibility(_, let v): return v ? "Show Objects" : "Hide Objects"
        case .setIsolation(let ids): return ids == nil ? "Show All Objects" : "Isolate Objects"
        case .setRenderIncluded(_, let r): return r ? "Include in Render" : "Exclude from Render"
        case .setLocked(_, let l): return l ? "Lock Objects" : "Unlock Objects"
        case .createCollection: return "Create Collection"
        case .moveObjectToCollection: return "Move to Collection"
        case .arrangeScene: return "Arrange Scene List"
        case .setCollectionFlags: return "Update Collection"
        case .applyLibrary: return "Update Library"
        case .setSceneLayout: return "Update Scenes and View Layers"
        case .setTextBlocks: return "Edit Text Blocks"
        case .setReferencePictures: return "Edit Reference Pictures"
        case .setAssets: return "Edit Assets"
        case .setDrawing: return "Edit Drawing"
        case .setFilmColor: return "Set Film Color"
        case .setShaderAOVs: return "Change Separate Layers"
        case .setCalibratedLighting: return "Change Lighting Units"
        case .setRealisticSurfaces: return "Change Realistic Surfaces"
        case .setCompositeGraph: return "Edit Compositor"
        case .setPropertyAnimation: return "Edit Properties and Drivers"
        case .setTracking: return "Edit Tracking and Masks"
        case .setGroom: return "Edit Groom"
        case .reparentCollection: return "Move Collection"
        case .renameCollection: return "Rename Collection"
        case .setDisplayUnit: return "Change Display Unit"
        case .createMaterial: return "Create Material"
        case .updateMaterial: return "Edit Material"
        case .renameMaterial: return "Rename Material"
        case .duplicateMaterial: return "Duplicate Material"
        case .deleteMaterial: return "Delete Material"
        case .assignMaterial: return "Assign Material"
        case .addImage: return "Add Image"
        case .relinkImage: return "Relink Image"
        case .paintTiles: return "Paint Texture"
        case .setPaintLayers(let change): return change.label
        case .applyMaterialTexture: return "Update Material Texture"
        case .removeUnusedResources: return "Remove Unused Resources"
        case .setImageLinks: return "Edit Image Links"
        case .addModifier: return "Add Modifier"
        case .updateModifier: return "Edit Modifier"
        case .reorderModifier: return "Reorder Modifier"
        case .duplicateModifier: return "Duplicate Modifier"
        case .removeModifier: return "Remove Modifier"
        case .applyModifiersThrough: return "Apply Modifiers"
        case .setMultires: return "Edit Sculpt Levels"
        case .replaceMesh: return "Edit Mesh"
        case .updateCamera: return "Edit Camera"
        case .updateLight: return "Edit Light"
        case .updateEnvironment: return "Edit Environment"
        case .setSequenceTimeline: return "Edit Sequence"
        case .updateRenderSettings: return "Edit Render Settings"
        case .setActiveCamera: return "Set Active Camera"
        case .setAction: return "Edit Action Layers"
        case .editCurves(_, let edit): return edit.undoLabel
        case .setMarkers: return "Edit Markers"
        case .createClip: return "Create Animation Clip"
        case .deleteClip: return "Delete Animation Clip"
        case .updateClipRange: return "Update Clip Range"
        case .insertKeyframe: return "Insert Keyframe"
        case .deleteKeyframes: return "Delete Keyframes"
        case .moveKeyframes: return "Move Keyframes"
        case .scaleKeyframes: return "Scale Keyframes"
        case .updateKeyframeTangents: return "Edit Keyframe Tangents"
        case .addConstraint: return "Add Constraint"
        case .updateConstraint: return "Update Constraint"
        case .removeConstraint: return "Remove Constraint"
        case .changeAttachments(let change): return change.label
        case .setGameAsset: return "Edit Game Asset"
        case .setHairStyle: return "Edit Hair"
        case .setRuffle: return "Edit Ruffle"
        case .setGarment: return "Edit Clothes"
        case .setStrap: return "Edit Strap"
        case .setFigure: return "Shape Face"
        case .setSurfaceWear: return "Wear and Dirt"
        case .setObjectPhysics: return "Edit Physics"
        case .setScenePhysics: return "Edit Physics Scene"
        case .setMeshCaches: return "Set Motion Cache"
        case .setPhysicsResult: return "Simulate Physics"
        case .setParticles: return "Edit Particles"
        case .setForceField: return "Edit Force"
        case .shatter: return "Shatter"
        case .setShatterStrength: return "Edit Shatter Strength"
        case .setShatterMass: return "Set Mass of Pieces"
        case .setVolume: return "Edit Volume"
        case .setVolumeBake: return "Bake Smoke"
        case .applyTrackEasing: return "Apply F-Curve Easing"
        case .setMotionKeys: return "Set Motion Keys"
        case .setTrackExtrapolation: return "Set Track Extrapolation"
        case .createSkeleton: return "Create Armature"
        case .updateSkeleton: return "Update Armature"
        case .deleteSkeleton: return "Delete Armature"
        case .bindMeshToSkeleton: return "Bind Mesh to Armature"
        case .removeBones: return "Use Fewer Bones"
        case .setVertexGroups(_, _, let label): return label
        case .poseJoint: return "Pose Joint"
        case .setIKConstraint: return "Set IK Constraint"
        case .removeIKConstraint: return "Remove IK Constraint"
        case .addShapeKey: return "Add Shape Key"
        case .setShapeKeyWeight: return "Adjust Shape Key"
        case .removeShapeKey: return "Remove Shape Key"
        case .setShapeKeys: return "Edit Shape Keys"
        case .setFaceControls: return "Edit Face Sliders"
        case .setBlinking(_, let blinking): return blinking == nil ? "Stop Blinking" : "Blink by Itself"
        case .setGeometryGraph(_, let g): return g == nil ? "Remove Geometry Nodes" : "Edit Geometry Nodes"
        case .setShaderGraph(_, let g): return g == nil ? "Remove Shader Nodes" : "Edit Shader Nodes"
        case .setMaterialNodes: return "Edit Material Nodes"
        case .selectObjects: return "Select Objects"
        case .requireRevision: return "Verify Document Revision"
        case .batch(let commands,_): return "Batch of \(commands.count) commands"
        }
    }
}
