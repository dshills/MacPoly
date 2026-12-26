import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

/// A pack is a selection of individually addressable assets. Multiple clips may
/// come from one archive. Each successful conversion remains usable after cancel.
public struct OnlineAssetPack: Sendable {
    public let name: String
    public let assets: [OnlineAsset]
    public let bytes: Int64

    public init?(provider: any OnlineAssetProvider, name: String, excluding cached: Set<String> = []) {
        let members = provider.catalog.filter { $0.pack == name }
        guard !members.isEmpty else { return nil }
        self.name = name
        assets = members.filter { !cached.contains($0.id) }
        var seen = Set<String>(), total: Int64 = 0
        for item in assets {
            if let key = item.transferKey, !seen.insert(key).inserted { continue }
            let size = item.byteCount(at: nil)
            guard size > 0, size <= Int64.max - total else { return nil }
            total += size
        }
        bytes = total
    }

    public func install(from provider: any OnlineAssetProvider, store: OnlineAssetStore = .shared,
                        progress: @escaping @Sendable (Int, Double) -> Void,
                        completed: @escaping @Sendable (OnlineAsset, AssetEntry) async -> Void) async throws {
        guard assets.allSatisfy(provider.catalog.contains) else { throw LibraryError("Choose a pack from this provider.") }
        for (index, member) in assets.enumerated() {
            try Task.checkCancellation()
            progress(index, 0)
            let ready = try await store.prepare(member, from: provider) { value in progress(index, value) }
            await completed(member, ready.entry)
        }
    }
}

public enum OnlineAnimation {
    /// Reuse the same pose sampling and body matching as Bring Motion. A clip is
    /// transferred independently of the preview mesh and the original rig.
    public static func transfer(_ entry: AssetEntry, to skeleton: SkeletonID, in snapshot: DocumentSnapshot) throws -> BroughtMove {
        guard let url = entry.url, snapshot.skeletons[skeleton] != nil else {
            throw LibraryError("Choose a downloaded motion and an armature in this scene.")
        }
        let source = try LibraryArchive.read(url)
        guard let rig = source.skeletons.values.first, source.skeletons.count == 1,
              let clip = source.clips.values.first, source.clips.count == 1 else {
            throw LibraryError("This motion needs a single source armature and clip.")
        }
        let motion = try SkeletonMotion(clip, of: rig.id, in: source, cancelled: { Task.isCancelled })
        return try snapshot.bringMove(motion, to: skeleton, name: entry.name, cancelled: { Task.isCancelled })
    }
}
