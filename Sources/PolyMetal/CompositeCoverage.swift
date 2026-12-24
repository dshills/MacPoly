import Foundation
import PolyCore
import PolyEvaluation

extension MetalPathTracer {
    static let coverageSamples = 16

    /// How much of each pixel the chosen objects or materials cover, from 0 to 1, for each mask.
    /// Traces only what the camera sees first, with the lens of the picture. `scene` receives the moment of the shutter from 0 to 1.
    func coverage(_ masks: Set<CompositeMaskRequest>, width: Int, height: Int, region: FilmRegion?, lens: PathTracerSettings,
                  cancelled: @Sendable () -> Bool, scene: (Double) throws -> RenderPacket) throws -> [String: [Float]] {
        let area = region ?? FilmRegion(x: 0, y: 0, width: width, height: height)
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, apertureFStop: lens.apertureFStop,
                                          focusDistance: lens.focusDistance, enableAOVExport: true)
        let masks = Array(masks)
        var result = masks.map { _ in [Float](repeating: 0, count: width * height) }
        for sample in 0..<Self.coverageSamples {
            guard !cancelled() else { throw CancellationError() }
            let packet = try scene((Double(sample) + 0.5) / Double(Self.coverageSamples))
            // Slots of the tracer are the sorted materials, counted from 1.
            let slots = packet.materials.keys.sorted()
            var chosen = masks.map { _ in [UInt32: Bool]() }
            let shown = masks.map { packet.materials(showing: $0.materials) }
            // Identities belong to the first sample of a run. Each run starts at another sample, which moves the ray inside the pixel.
            let plan = PathTraceTilePlan(width: width, height: height, tileSize: 512, cropX: area.x, cropY: area.y, cropWidth: area.width, cropHeight: area.height,
                                         sampleStart: sample, transparentBackground: true, memoryLimitBytes: 1 << 30)
            _ = try renderTiles(packet: packet, settings: settings, plan: plan, isCancelled: cancelled) { tile in
                guard let objects = tile.passes["ObjectID"], let materials = tile.passes["MaterialID"] else { throw CompositeError("The renderer returned no identities for a mask.") }
                for (m, mask) in masks.enumerated() {
                    let ids = mask.objects.isEmpty ? materials : objects
                    for i in ids.indices {
                        let id = ids[i].x.bitPattern
                        guard id != 0 else { continue }
                        let hit = chosen[m][id] ?? {
                            let hit = mask.objects.isEmpty ? Int(id) <= slots.count && shown[m].contains(slots[Int(id) - 1])
                                : packet.objectID(forPickID: id).map(mask.objects.contains) ?? false
                            chosen[m][id] = hit
                            return hit
                        }()
                        if hit { result[m][(area.y + tile.y + i / tile.width) * width + area.x + tile.x + i % tile.width] += 1 / Float(Self.coverageSamples) }
                    }
                }
            }
        }
        // Names are hashes, so chosen identities could make two of them equal.
        guard Set(masks.map(\.pass)).count == masks.count else { throw CompositeError("Two masks cannot be told apart. Choose their objects or materials again.") }
        return Dictionary(uniqueKeysWithValues: zip(masks.map(\.pass), result))
    }
}
