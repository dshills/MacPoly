import PolyCore

/// Turns imported relief pictures to MacPoly's direction, each one once.
struct ReliefTurner {
    private var made = [ImageID: ImageID]()
    /// Pictures that could not be read and stayed as they were.
    private(set) var unreadable = [String]()

    mutating func turned(_ binding: TextureBinding, in images: inout [ImageID: ImageResource]) -> TextureBinding {
        var binding = binding
        binding.imageID = turned(binding.imageID, in: &images)
        binding.udimTiles = binding.udimTiles?.mapValues { turned($0, in: &images) }
        return binding
    }

    private mutating func turned(_ id: ImageID, in images: inout [ImageID: ImageResource]) -> ImageID {
        if let known = made[id] { return known }
        guard let image = images[id], let result = try? image.turningRelief() else {
            unreadable.append(images[id]?.name ?? "Picture")
            made[id] = id
            return id
        }
        images[result.id] = result
        made[id] = result.id
        return result.id
    }

    /// Drops the originals that no material uses any more.
    func finish(_ materials: some Collection<MaterialResource>, in images: inout [ImageID: ImageResource]) {
        let used = Set(materials.flatMap(\.referencedImageIDs))
        for (old, new) in made where old != new && !used.contains(old) { images[old] = nil }
    }

    static func unreadable(_ name: String) -> String { "The relief picture ‘\(name)’ could not be read, so its bumps may look like dents." }
}

/// Turns the relief pictures of an export. One that cannot be read travels as it is, because the rest of the scene is still worth exporting.
struct ReliefExport {
    private var made = [ImageID: ImageResource]()
    private var unreadable = [String]()

    /// Nil when the picture cannot be read.
    mutating func turned(_ image: ImageResource) -> ImageResource? {
        if let known = made[image.id] { return known.sha256 == image.sha256 ? nil : known }
        let result = try? image.turningRelief()
        made[image.id] = result ?? image
        if result == nil { unreadable.append(image.name) }
        return result
    }

    var warnings: [DiagnosticItem] {
        guard !unreadable.isEmpty else { return [] }
        return [.init(code: "exchange.relief", severity: .warning,
                      message: "These relief pictures could not be read and were exported as they are, so their bumps may look like dents in other programs: \(FBXImporter.list(unreadable.sorted())).",
                      suggestedAction: "Relink or replace them under Materials.")]
    }
}
