import AppKit
import ImageIO
import Observation
import simd
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal

/// Pictures of files that are about to be imported. An animation gets several, which play in a loop.
@MainActor
@Observable
final class SceneImportPictures {
    struct Strip {
        var frames = [NSImage]()
        var isComplete = false
        /// How long one round takes.
        var seconds = 0.0
        var hasFailed = false
    }

    private(set) var strips = [URL: Strip]()
    @ObservationIgnored private var jobs = [URL: Task<Void, Never>]()
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private let artist = Artist()

    func forget(_ file: URL) {
        jobs.removeValue(forKey: file)?.cancel()
        strips[file] = nil
    }

    func stop() {
        jobs.values.forEach { $0.cancel() }
        jobs = [:]
    }

    func draw(_ scene: DocumentSnapshot, for file: URL) {
        forget(file)
        strips[file] = Strip()
        let before = last, artist = artist
        let task = Task { [weak self] in
            await before?.value
            guard !Task.isCancelled else { return }
            do {
                let plan = try await artist.plan(scene)
                self?.strips[file]?.seconds = plan.seconds
                for frame in plan.frames {
                    try Task.checkCancellation()
                    let image = try await artist.draw(scene, plan, frame: frame)
                    guard !Task.isCancelled, let self else { return }
                    strips[file]?.frames.append(NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2)))
                }
                self?.strips[file]?.isComplete = true
            } catch {
                if !Task.isCancelled { self?.strips[file]?.hasFailed = true }
            }
        }
        jobs[file] = task
        last = task
    }

    /// Draws away from the main thread, one picture at a time.
    private actor Artist {
        struct Plan: Sendable {
            let frames: [Int]
            let seconds: Double
            let eye: SIMD3<Double>
            let target: SIMD3<Double>
        }

        private static let size = (width: 640, height: 440), pictures = 16
        /// Scenes with more points than this get one picture, so that the window stays quick.
        private static let heavy = 400_000
        private static let lens = 60.0, toEye = simd_normalize(SIMD3(0.52, 0.34, 0.82))
        private var renderer: OffscreenRenderer?
        private let evaluator = SceneEvaluator()

        /// The camera stands still for the whole loop, so it needs room for every pose.
        func plan(_ scene: DocumentSnapshot) throws -> Plan {
            let clip = scene.renderSettings.activeClipID.flatMap { scene.clips[$0] }, points = scene.meshes.values.reduce(0) { $0 + $1.vertexCount }
            var frames = [clip?.startFrame ?? 0], seconds = 0.0
            if let clip, clip.endFrame > clip.startFrame, points < Self.heavy {
                let length = clip.endFrame - clip.startFrame, count = min(Self.pictures, length + 1)
                frames = (0..<count).map { clip.startFrame + (count > length ? $0 : length * $0 / count) }
                seconds = min(8, max(0.4, Double(length) / clip.preciseFPS))
            }
            var corners = [SIMD3<Double>]()
            for frame in frames {
                let packet = evaluator.evaluate(snapshot: scene, clipID: clip?.id, frame: frame)
                let repeated = Set(packet.instanceBatches.map(\.prototype.objectID))
                for instance in packet.instances where instance.renderVisible && instance.worldBounds.isValid {
                    let box = instance.worldBounds
                    // The box around a bent or turned shape can be much larger than the shape.
                    if !repeated.contains(instance.objectID), let mesh = packet.meshes[instance.contentKey]?.displayMesh, !mesh.vertices.isEmpty {
                        corners += Self.outermost(mesh, at: instance.worldMatrix)
                        continue
                    }
                    for corner in 0..<8 {
                        corners.append(SIMD3(corner & 1 == 0 ? box.min.x : box.max.x, corner & 2 == 0 ? box.min.y : box.max.y, corner & 4 == 0 ? box.min.z : box.max.z))
                    }
                }
            }
            guard let place = Self.place(seeing: corners) else { throw CocoaError(.featureUnsupported) }
            return Plan(frames: frames, seconds: seconds, eye: place.eye, target: place.target)
        }

        /// Across and up in the picture, and how fast the view widens each way, with a little room around everything.
        private static let view = {
            let right = simd_normalize(simd_cross(SIMD3(0, 1, 0), toEye)), aspect = Double(size.width) / Double(size.height)
            let tall = tan(CameraMath.verticalFOVRadians(focalLengthMM: lens, aspectRatio: aspect) / 2) * 0.93
            return (right: right, up: simd_cross(toEye, right), wide: tall * aspect, tall: tall)
        }()

        /// The points of a shape that decide where the camera stands: one for each side of the picture, and the nearest.
        private static func outermost(_ mesh: DisplayMeshHandle, at place: simd_double4x4) -> [SIMD3<Double>] {
            let (right, up, wide, tall) = view
            let ways = [toEye * wide + right, toEye * wide - right, toEye * tall + up, toEye * tall - up, toEye]
            // In the space of the mesh, so that each point is only looked at once.
            let turned = ways.map { way in
                let way = place.transpose * SIMD4(way, 0)
                return SIMD3(way.x, way.y, way.z)
            }
            var most = [Double](repeating: -.infinity, count: ways.count), found = [SIMD3<Double>](repeating: .zero, count: ways.count)
            withExtendedLifetime(mesh) {
                for vertex in mesh.vertices {
                    let p = SIMD3(Double(vertex.position.x), Double(vertex.position.y), Double(vertex.position.z))
                    for k in turned.indices { let reach = simd_dot(turned[k], p); if reach > most[k] { (most[k], found[k]) = (reach, p) } }
                }
            }
            return found.map(place.transformPoint)
        }

        /// The closest place that still sees every point.
        private static func place(seeing points: [SIMD3<Double>]) -> (eye: SIMD3<Double>, target: SIMD3<Double>)? {
            guard let first = points.first else { return nil }
            let (right, up, wide, tall) = view
            // Each point keeps the eye behind a line on either side. Where the two outermost lines meet is the closest place.
            func fit(_ axis: SIMD3<Double>, _ slope: Double) -> (offset: Double, distance: Double) {
                var high = -Double.infinity, low = -Double.infinity
                for point in points {
                    let across = simd_dot(point - first, axis), near = simd_dot(point - first, toEye) * slope
                    (high, low) = (max(high, near + across), max(low, near - across))
                }
                return ((high - low) / 2, (high + low) / 2 / slope)
            }
            let x = fit(right, wide), y = fit(up, tall), depth = points.reduce(0) { $0 + simd_dot($1 - first, toEye) } / Double(points.count)
            let nearest = points.map { simd_dot($0 - first, toEye) }.max() ?? 0
            let distance = max(x.distance, y.distance, nearest + 0.001), middle = first + right * x.offset + up * y.offset
            return (middle + toEye * distance, middle + toEye * min(depth, distance - 0.001))
        }

        func draw(_ scene: DocumentSnapshot, _ plan: Plan, frame: Int) throws -> CGImage {
            let renderer = try self.renderer ?? OffscreenRenderer()
            self.renderer = renderer
            let aspect = Double(Self.size.width) / Double(Self.size.height), distance = simd_distance(plan.eye, plan.target)
            let camera = CameraOverride.lookAt(eye: plan.eye, target: plan.target, projection: .perspective(focalLengthMM: Self.lens),
                                               near: max(distance * 0.01, 1e-4), far: distance * 10 + 1, aspectRatio: aspect)
            let packet = evaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: frame, quality: .full, cameraOverride: camera, aspectRatio: aspect)
            let output = try renderer.renderFrame(packet: packet, settings: RenderSettings(width: Self.size.width, height: Self.size.height, transparentBackground: true), shadingMode: .materialPreview)
            guard let source = CGImageSourceCreateWithData(output.pngData as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
            return image
        }
    }
}

/// The picture of a file. It moves once every frame is drawn, unless the Mac is set to reduce motion.
struct SceneImportPicture: View {
    let strip: SceneImportPictures.Strip?
    let isReading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioColors) private var colors

    var body: some View {
        ZStack {
            // White things need a darker ground in the light look.
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(colors.isLight ? 0.16 : 0.055))
            if let strip, let first = strip.frames.first {
                if strip.isComplete, strip.frames.count > 1, !reduceMotion {
                    TimelineView(.periodic(from: .now, by: strip.seconds / Double(strip.frames.count))) { context in
                        let round = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: strip.seconds) / strip.seconds
                        image(strip.frames[min(strip.frames.count - 1, Int(round * Double(strip.frames.count)))])
                    }
                } else { image(first) }
            } else if isReading || strip.map({ !$0.hasFailed }) == true {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "photo").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
            }
        }
        .frame(height: 214)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Picture of the file")
        .accessibilityIdentifier("macpoly.exchange.importPicture")
    }

    private func image(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(6)
        .shadow(color: .black.opacity(colors.isLight ? 0.28 : 0), radius: 5, y: 2)
    }
}
