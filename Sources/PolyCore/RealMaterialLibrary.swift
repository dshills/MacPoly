import Foundation

/// The projects in the asset library that hold the materials that come with MacPoly.
public enum RealMaterialLibrary {
    public static var families: [String] {
        RealMaterial.all.reduce(into: []) { if !$0.contains($1.family) { $0.append($1.family) } }
    }

    /// The same names, identities and pictures every time.
    public static func project(_ family: String, pixels: Int? = nil, quality: Double = 0.88) throws -> DocumentSnapshot {
        let kinds = RealMaterial.all.filter { $0.family == family }
        guard !kinds.isEmpty else { throw PolyCoreError.invalidOperation("There is no family of materials called ‘\(family)’.") }
        let root = CollectionID(RealMaterial.identity("scene:\(family)"))
        var project = DocumentSnapshot(documentID: DocumentID(RealMaterial.identity("project:\(family)")), name: "\(family) Materials",
                                       displayUnit: .meters, rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene")])
        for kind in kinds {
            let made = try autoreleasepool { try kind.draw(pixels: pixels, quality: quality, picture: 384) }
            project.materials[made.material.id] = made.material
            for image in made.images where made.material.referencedImageIDs.contains(image.id) { project.images[image.id] = image }
            let mark = AssetMark(id: RealMaterial.identity("mark:\(kind.id)"), target: .material(made.material.id), catalog: kind.catalog,
                                 tags: kind.tags, author: "MacPoly", summary: kind.summary)
            let command = try AssetMark.set(mark, preview: made.picture, in: project)
            project = try DocumentReducer.apply(command: command, to: project, selection: SelectionState()).get().snapshot
        }
        return project
    }
}
