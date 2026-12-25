import Foundation

/// The projects in the asset library that hold the materials that come with MacPoly.
/// They carry small pictures. The full ones are drawn when a material is first used, which keeps the app small.
public enum RealMaterialLibrary {
    /// Pixels across the pictures in the app.
    static let sketch = 256

    public static var families: [String] {
        RealMaterial.all.reduce(into: []) { if !$0.contains($1.family) { $0.append($1.family) } }
    }

    static func projectID(_ family: String) -> DocumentID { DocumentID(RealMaterial.identity("project:\(family)")) }

    /// The same names, identities and pictures every time.
    public static func project(_ family: String, pixels: Int? = nil) throws -> DocumentSnapshot {
        let kinds = RealMaterial.all.filter { $0.family == family }
        guard !kinds.isEmpty else { throw PolyCoreError.invalidOperation("There is no family of materials called ‘\(family)’.") }
        let root = CollectionID(RealMaterial.identity("scene:\(family)"))
        var project = DocumentSnapshot(documentID: projectID(family), name: "\(family) Materials",
                                       displayUnit: .meters, rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene")])
        for kind in kinds {
            let made = try autoreleasepool { try kind.draw(pixels: pixels, quality: 85, picture: 384, sketch: sketch) }
            project.materials[made.material.id] = made.material
            for image in made.images where made.material.referencedImageIDs.contains(image.id) { project.images[image.id] = image }
            let mark = AssetMark(id: RealMaterial.identity("mark:\(kind.id)"), target: .material(made.material.id), catalog: kind.catalog,
                                 tags: kind.tags, author: "MacPoly", summary: kind.summary)
            let command = try AssetMark.set(mark, preview: made.picture, in: project)
            project = try DocumentReducer.apply(command: command, to: project, selection: SelectionState()).get().snapshot
        }
        return project
    }

    /// Picking up a material and dropping it both need its pictures, so the latest ones are kept.
    private final class Drawn: @unchecked Sendable {
        private let lock = NSLock()
        private var latest: [(id: String, images: [ImageResource])] = []

        /// One at a time: a drawing already uses all processors, and a second request for the same one can wait for it.
        func images(of kind: RealMaterial) throws -> [ImageResource] {
            try lock.withLock {
                if let i = latest.firstIndex(where: { $0.id == kind.id }) {
                    latest.append(latest.remove(at: i))
                } else {
                    latest.append((kind.id, try autoreleasepool { try kind.make().images }))
                    if latest.count > 12 { latest.removeFirst() }
                }
                return latest[latest.count - 1].images
            }
        }
    }

    private static let drawn = Drawn()

    /// Replaces the small pictures of a library that comes with MacPoly. Any other project stays as it is.
    static func finish(_ project: DocumentSnapshot) throws -> DocumentSnapshot {
        guard let family = families.first(where: { projectID($0) == project.documentID }) else { return project }
        var result = project
        for kind in RealMaterial.all where kind.family == family {
            let own = result.materials[kind.materialID]?.referencedImageIDs ?? []
            guard own.contains(where: { result.images[$0].map { $0.width <= sketch } == true }) else { continue }
            for image in try drawn.images(of: kind) where own.contains(image.id) && result.images[image.id].map({ $0.width <= sketch }) == true {
                result.images[image.id] = image
            }
        }
        return result
    }
}
