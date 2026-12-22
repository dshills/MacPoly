import Foundation
import PolyCore
import PolyExchange

/// Native scenes for the render check. Plain is the app's own starter scene.
@main enum RenderAuthor {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let plain = DocumentSnapshot.makeDefault(name:"Plain")
        try save(plain,"Plain",root)

        var textured = plain
        let pixels = Data((0..<16).flatMap { _ in [UInt8(220),60,30,255] })
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:pixels,width:4,height:4).get()
        let image = ImageResource(name:"Paint",format:.png,width:4,height:4,encodedBytes:png)
        textured.images[image.id] = image
        for id in textured.materials.keys { textured.materials[id]?.baseColorTexture = .init(imageID:image.id) }
        try save(textured,"Textured",root)
    }

    static func save(_ doc: DocumentSnapshot, _ name: String, _ root: URL) throws {
        _ = try BlendSave.write(snapshot:doc,to:root.appendingPathComponent(name+".blend"),acceptLosses:true)
    }
}
