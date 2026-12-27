// Run against a local M1 portrait package. All variants keep the same cameras.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

guard CommandLine.arguments.count == 3 else { fatalError("skin Head-4096.macpoly output-directory") }
let source = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
let output = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
guard source.materials.count == 1, let original = source.materials.values.first else {
    fatalError("Expected a single portrait surface")
}
func save(_ name: String, _ material: MaterialResource, rim: Bool = false,
          images: [ImageResource]? = nil) throws {
    var doc = source
    doc.materials[original.id] = material
    if let images { doc.images = Dictionary(uniqueKeysWithValues: images.map { ($0.id, $0) }) }
    if rim {
        for id in doc.objectOrder {
            guard var object = doc.objects[id], case .light(var lamp) = object.kind else { continue }
            if object.name == "Rim" {
                object.transform = CameraMath.cameraWorldTransform(eye: [-0.17, 0.01, -0.48], target: [-0.08, -0.04, -0.07])
                lamp.intensity = 9
            } else { lamp.intensity *= 0.08 }
            object.kind = .light(lamp)
            doc.objects[id] = object
        }
    }
    let url = output.appending(path: name + ".macpoly")
    _ = try PackageWriter().write(snapshot: doc, to: url)
    let copy = try PackageReader().read(at: url).snapshot
    precondition(!copy.isReadOnly, "Read only")
    precondition(copy.materials == doc.materials, "Material changed")
    precondition(copy.objects == doc.objects, "Rig changed")
    precondition(copy.environment == doc.environment && copy.renderSettings == doc.renderSettings)
    precondition(copy.images.mapValues(\.encodedBytes) == doc.images.mapValues(\.encodedBytes))
    precondition(copy.meshes.values.first?.contentHashHex == doc.meshes.values.first?.contentHashHex)
    print("Reopened", name)
}
var surface = original
surface.subsurfaceFactor = 0
try save("Plain", surface)
try save("RimPlain", surface, rim: true)
surface.subsurfaceColor = [1, 0.38, 0.22]
surface.subsurfaceFactor = 0.45
try save("Legacy", surface)
try save("RimLegacy", surface, rim: true)
try surface.setSkin(radiusMM: SkinProfile.standard.radiusMM, mask: false, detail: 1)
try save("Skin", surface)
try save("RimSkin", surface, rim: true)
surface.subsurfaceFactor = 0
try save("Zero", surface)
for preset in RealMaterial.all where preset.id.hasPrefix("skin-") {
    let (value, images) = try preset.make(pixels: 1024)
    var material = value.copy(id: original.id, name: value.name)
    try save(preset.id, material, images: images)
    material.skinProfile = .standard
    try save(preset.id + "-profile", material, images: images)
}
