import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

/// Evaluates a saved shot list on the coordinator. Hold one exporter for the duration of
/// a batch so edits to the source package cannot mix different revisions in one job.
public struct DistributedExport {
    public let schedule: DeliverySchedule
    private let composite: DeliveryCompositing
    private let snapshot: DocumentSnapshot
    private let evaluator = SceneEvaluator()
    private let shots: [String: DeliveryShot]

    public init(plan: DeliveryPlan, root: URL) throws {
        try Task.checkCancellation()
        try plan.validate()
        let files = DeliveryFiles(root: root, plan: plan)
        let package = try files.input(plan.package)
        let source = try PackageReader().read(at: package).snapshot
        guard !source.isReadOnly, source.repairIssues.isEmpty else {
            throw DeliveryError("Repair missing or unsupported source data before distributing a frame.")
        }
        let preparation = try DeliveryCompositing(files: files, filmColor: source.filmColor, planningOnly: true)
        self.init(snapshot: source, preparation: preparation)
    }

    init(snapshot source: DocumentSnapshot, preparation: DeliveryCompositing) {
        let plan = preparation.files.plan
        snapshot = source
        composite = preparation
        schedule = preparation.schedule
        shots = Dictionary(uniqueKeysWithValues: plan.shots.map { ($0.name, $0) })
    }

    /// A single use export. No output directory, local renderer or worker connection is opened.
    public static func frame(plan: DeliveryPlan, root: URL, shot: String, frame: Int) throws -> DistributedPackage {
        try Self(plan: plan, root: root).frame(.init(shot: shot, frame: frame))
    }

    /// Only independent path-traced sources can leave this Mac. Composite, overlay and
    /// movie outputs require local finishing and never become worker input paths.
    public func frame(_ task: DeliveryTaskID) throws -> DistributedPackage {
        try prepare(task).package
    }

    struct Frame {
        let package: DistributedPackage
        let packet: RenderPacket
    }

    func prepare(_ task: DeliveryTaskID) throws -> Frame {
        try Task.checkCancellation()
        let files = composite.files, plan = files.plan
        guard let shot = shots[task.shot], let dependencies = schedule.dependencies[task] else {
            throw DeliveryError("Unknown shot or frame outside the delivery range: \(task).")
        }
        guard shot.graph == nil, dependencies.isEmpty, plan.engine == .pathTracer || shot.image == .exr else {
            throw DeliveryError("UNSUPPORTED_FEATURE: Select a Realistic source or a source EXR for \(task).")
        }
        let tracing = plan.traceSettings()
        guard shot.passes != true, plan.tracing?.enableAOVExport != true, shot.includeDrawing != true,
              !tracing.enableDenoiser, tracing.apertureFStop == 0, tracing.motionBlurShutter == 0,
              tracing.bounceLimit == 0 else {
            throw DeliveryError("UNSUPPORTED_FEATURE: \(task) requires raw beauty with no extra passes, drawing, denoising, depth of field, shutter or bounce clamp.")
        }
        var source = try DeliveryRunner.selected(snapshot, shot, rate: plan.rate)
        if !plan.usesProjectGraph(shot) { source.compositeGraph?.isActive = nil }
        guard source.compositeGraph?.isActive != true else {
            throw DeliveryError("UNSUPPORTED_FEATURE: Render \(task) without a project graph and composite the result locally.")
        }
        if let simulation = composite.simulations[shot.name] {
            source = try simulation.apply(frame: task.frame, to: source, files: files, dependencies: composite.dependencies)
        }
        let tick = plan.rate.ticks(at: Int64(task.frame))
        let clip = shot.clip ?? source.renderSettings.activeClipID
        let camera = shot.camera(at: task.frame) ?? source.shotCamera(clipID: clip, tick: tick)
        let packet = evaluator.evaluate(snapshot: source, clipID: clip, tick: tick, quality: .full,
                                        cameraObjectID: camera, aspectRatio: Double(plan.width) / Double(plan.height))
        try Task.checkCancellation()
        guard !packet.hasBlockingErrors else { throw RenderJobError.blockingEvaluationError(packet.diagnostics) }
        guard let camera, packet.activeCamera.objectID == camera else {
            throw DeliveryError("The selected camera is unavailable for \(task).")
        }
        let env = packet.environment
        if shot.image != .exr, tracing.sceneGlow,
           SceneGlow(env.postProcess, exposureStops: env.exposureStops) != nil {
            throw DeliveryError("UNSUPPORTED_FEATURE: Disable scene glow before distributing \(shot.name).")
        }
        let package = try DistributedMetal.export(packet, shot: task.shot, frame: task.frame,
                                                  fps: [plan.rate.numerator, plan.rate.denominator],
                                                  width: plan.width, height: plan.height,
                                                  samples: tracing.samplesPerPixel, bounces: tracing.maxBounces,
                                                  transparent: plan.transparent == true)
        return Frame(package: package, packet: packet)
    }
}
