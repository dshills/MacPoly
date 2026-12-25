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
