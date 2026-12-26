import CryptoKit
import Foundation
import PolyGeometry

/// The materials that come with MacPoly. Every picture is drawn from arithmetic
/// by the kernel, at true size, so nothing here comes from a photo or a pack.
public struct RealMaterial: Sendable, Identifiable {
    /// The kernel's name for the surface. Never change one: material and image identities come from it.
    public let id: String
    public let name: String
    /// Folder in the asset library, such as "Wood/Oak".
    public let catalog: String
    public let tags: [String]
    public let summary: String
    /// Pixels across each picture. Plain surfaces need fewer.
    public let pixels: Int
    let tune: @Sendable (inout MaterialResource) -> Void

    init(_ id: String, _ name: String, _ catalog: String, _ tags: String, _ summary: String, pixels: Int = 2048,
         tune: @escaping @Sendable (inout MaterialResource) -> Void = { _ in }) {
        self.id = id
        self.name = name
        self.catalog = catalog
        self.tags = tags.split(separator: " ").map(String.init)
        self.summary = summary
        self.pixels = pixels
        self.tune = tune
    }

    /// The project that holds this material, one for each family.
    public var family: String { String(catalog.prefix { $0 != "/" }) }

    public var materialID: MaterialID { MaterialID(Self.identity("material:\(id)")) }

    public static func identity(_ text: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("macpoly.real-materials:\(text)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// Draws the pictures and returns a finished material that uses them.
    public func make(pixels wanted: Int? = nil, quality: Double = 92) throws -> (material: MaterialResource, images: [ImageResource]) {
        let made = try draw(pixels: wanted, quality: quality)
        return (made.material, made.images)
    }

    /// The same surface without a color of its own, to lie under any color. Multiply that color by `gain`, and it keeps its
    /// average brightness although the grain in the picture only darkens.
    /// `roughness` is the average of the picture of the shine.
    public func colorless(pixels wanted: Int? = nil, quality: Double = 92) throws
        -> (material: MaterialResource, images: [ImageResource], gain: Double, roughness: Double) {
        var gain = 1.0, roughness = 0.0
        let made = try draw(pixels: wanted, quality: quality) { color, packed in
            gain = Self.removeColor(&color, spread: family == "Stone" ? 0.08 : 0.15)
            var sum = 0
            for i in stride(from: 1, to: packed.count, by: 4) { sum += Int(packed[i]) }
            roughness = Double(sum) / Double(max(packed.count / 4, 1)) / 255
        }
        return (made.material, made.images, gain, roughness)
    }

    /// Leaves only light and dark, with the brightest places at white. `spread` is how far from the average the grain may go
    /// on the whole, as a share of it. More would be a pattern of its own and no longer the color that somebody chose.
    static func removeColor(_ pixels: inout [UInt8], spread: Double) -> Double {
        let linear = (0..<256).map { value -> Double in
            let v = Double(value) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let count = pixels.count / 4
        guard count > 0 else { return 1 }
        var light = [Double](repeating: 0, count: count), steps = [Int](repeating: 0, count: 1024), total = 0.0, squares = 0.0
        for i in 0..<count {
            let value = 0.2126 * linear[Int(pixels[i * 4])] + 0.7152 * linear[Int(pixels[i * 4 + 1])] + 0.0722 * linear[Int(pixels[i * 4 + 2])]
            light[i] = value
            total += value
            squares += value * value
        }
        let mean = max(total / Double(count), 1e-4), varies = max(squares / Double(count) - mean * mean, 0).squareRoot() / mean
        let calm = varies > spread ? spread / varies : 1
        for i in 0..<count {
            // Around 0.5 on average, so that bright spots have room.
            light[i] = min(max(0.5 * (1 + (light[i] / mean - 1) * calm), 0.01), 1)
            steps[min(Int(light[i] * 1023), 1023)] += 1
        }
        // A few glints must not decide how dark everything else gets.
        var above = 0, top = 1023
        while top > 0, above + steps[top] <= count / 50 { above += steps[top]; top -= 1 }
        let white = max(Double(top + 1) / 1024, 0.001)
        var sum = 0.0
        // Asked for every point, so the curve is worked out once.
        let shown = (0...16_384).map { step -> UInt8 in
            let value = Double(step) / 16_384
            let shown = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return UInt8(min(max(shown * 255 + 0.5, 0), 255))
        }
        for i in 0..<count {
            let value = min(light[i] / white, 1)
            sum += value
            let byte = shown[Int(value * 16_384 + 0.5)]
            (pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2]) = (byte, byte, byte)
        }
        return Double(count) / max(sum, Double(count) * 0.05)
    }

    /// `picture` also draws the material on a ball that many pixels wide, for the library.
    /// `sketch` keeps small copies that are at most that wide.
    func draw(pixels wanted: Int?, quality: Double, picture: Int? = nil, sketch: Int? = nil,
              recolor: ((inout [UInt8], [UInt8]) -> Void)? = nil) throws -> (material: MaterialResource, images: [ImageResource], picture: ImageResource?) {
        let index = try (0..<pg_synth_count()).first { index in
            var info = PGSynthInfo()
            guard pg_synth_info(index, &info) == PG_OK, let name = info.name else { return false }
            return String(cString: name) == id
        }.unwrapped("No surface is called ‘\(id)’.")
        var info = PGSynthInfo()
        _ = pg_synth_info(index, &info)
        let n = wanted ?? pixels, bytes = n * n * 4
        var color = [UInt8](repeating: 0, count: bytes), packed = color, normal = color
        guard pg_synth_make(index, UInt32(n), &color, &packed, &normal) == PG_OK else {
            throw PolyCoreError.invalidOperation("Could not draw ‘\(name)’.")
        }
        func image(_ part: String, _ pixels: [UInt8], _ n: Int) throws -> ImageResource {
            var pixels = pixels, n = n
            while let sketch, n > sketch, n.isMultiple(of: 2) { (pixels, n) = (Self.halved(pixels, size: n), n / 2) }
            return ImageResource(id: ImageID(Self.identity("image:\(id):\(part)")), name: "\(name) \(part)", format: .jpeg,
                          width: n, height: n, encodedBytes: try Self.jpeg(pixels, size: n, quality: quality))
        }
        recolor?(&color, packed)
        // Shine changes slowly beside color and relief. Half the width looks the same and saves a fifth of the library.
        let images = try [image(recolor == nil ? "Color" : "Grain", color, n), image("Surface", Self.halved(packed, size: n), n / 2), image("Relief", normal, n)]
        func binding(_ i: Int) -> TextureBinding { TextureBinding(imageID: images[i].id) }
        var material = MaterialResource(id: materialID, name: name, baseColorFactor: .one, metallicFactor: 1, roughnessFactor: 1,
                                        baseColorTexture: binding(0), metallicRoughnessTexture: binding(1), normalTexture: binding(2))
        let spread: RealSize.Spread = switch info.placement {
        case 1: .scatter
        case 2: .boards
        case 3: .rows
        default: .repeat
        }
        material.realSize = RealSize(meters: (Double(info.size) * 10_000).rounded() / 10_000, spread: spread,
                                     count: max(Int(info.count), 1), along: max(Int(info.along), 1), followsLength: spread == .boards)
        tune(&material)
        try material.validateSurface()
        return (material, images, try picture.map { try ball(material, color, packed, normal, pixels: n, size: $0) })
    }

    private func ball(_ material: MaterialResource, _ color: [UInt8], _ packed: [UInt8], _ normal: [UInt8], pixels: Int, size: Int) throws -> ImageResource {
        var out = [UInt8](repeating: 0, count: size * size * 4)
        let plain = material.baseColorTexture == nil ? [UInt8](repeating: 255, count: color.count) : color
        let status = plain.withUnsafeBufferPointer { color in packed.withUnsafeBufferPointer { packed in normal.withUnsafeBufferPointer { normal in
            var surface = PGSynthBall()
            surface.color = color.baseAddress
            surface.packed = packed.baseAddress
            surface.normal = normal.baseAddress
            surface.size = UInt32(pixels)
            surface.meters = Float(material.realSize?.meters ?? 1)
            surface.tint = (Float(material.baseColorFactor.x), Float(material.baseColorFactor.y), Float(material.baseColorFactor.z))
            surface.metal = Float(material.metallicFactor)
            surface.sheen = (Float(material.sheenColor.x), Float(material.sheenColor.y), Float(material.sheenColor.z))
            surface.coat = Float(material.clearcoatFactor)
            surface.clear = Float(material.transmissionFactor)
            return pg_synth_ball(&surface, UInt32(size), &out)
        } } }
        guard status == PG_OK else { throw PolyCoreError.invalidOperation("Could not draw a picture of ‘\(name)’.") }
        return ImageResource(id: ImageID(Self.identity("picture:\(id)")), name: "\(name) Picture", format: .jpeg, width: size, height: size,
                             encodedBytes: try Self.jpeg(out, size: size, quality: 92))
    }

    private static func halved(_ pixels: [UInt8], size: Int) -> [UInt8] {
        let half = size / 2, row = size * 4
        return [UInt8](unsafeUninitializedCapacity: half * half * 4) { out, count in
            pixels.withUnsafeBufferPointer { pixels in
                for y in 0..<half {
                    for x in 0..<half {
                        for c in 0..<4 {
                            let i = y * 2 * row + x * 8 + c
                            out[(y * half + x) * 4 + c] = UInt8((Int(pixels[i]) + Int(pixels[i + 4]) + Int(pixels[i + row]) + Int(pixels[i + row + 4]) + 2) / 4)
                        }
                    }
                }
            }
            count = half * half * 4
        }
    }

    private static func jpeg(_ pixels: [UInt8], size: Int, quality: Double) throws -> Data {
        var file = PGByteBuffer()
        defer { pg_byte_buffer_free(&file) }
        guard pixels.count == size * size * 4, pg_jpeg_write(pixels, UInt32(size), UInt32(size), Float(quality), &file) == PG_OK, let data = file.data else {
            throw PolyCoreError.invalidOperation("Could not write a material picture.")
        }
        return Data(bytes: data, count: file.size)
    }
}

private extension Optional {
    func unwrapped(_ message: String) throws -> Wrapped {
        guard let self else { throw PolyCoreError.invalidOperation(message) }
        return self
    }
}

extension RealMaterial {
    private static func coat(_ amount: Double, _ roughness: Double) -> @Sendable (inout MaterialResource) -> Void {
        { $0.clearcoatFactor = amount; $0.clearcoatRoughness = roughness }
    }

    /// Light runs along the fibers of wood, so its shine is a soft band across them.
    private static func grain(_ amount: Double, coat: Double = 0, _ coatRoughness: Double = 0.2) -> @Sendable (inout MaterialResource) -> Void {
        { $0.anisotropy = amount; $0.clearcoatFactor = coat; $0.clearcoatRoughness = coatRoughness }
    }

    private static func sheen(_ color: SIMD3<Double>, _ roughness: Double) -> @Sendable (inout MaterialResource) -> Void {
        { $0.sheenColor = color; $0.sheenRoughness = roughness }
    }

    private static func soft(_ amount: Double, _ color: SIMD3<Double>, coat: Double = 0) -> @Sendable (inout MaterialResource) -> Void {
        { $0.subsurfaceFactor = amount; $0.subsurfaceColor = color; $0.clearcoatFactor = coat; $0.clearcoatRoughness = 0.05 }
    }

    /// Glass and water take their tint from the plain color, so light can pass without reading a picture.
    private static func clear(_ color: SIMD3<Double>, ior: Double) -> @Sendable (inout MaterialResource) -> Void {
        {
            $0.transmissionFactor = 1
            $0.ior = ior
            $0.metallicFactor = 0
            $0.baseColorTexture = nil
            $0.baseColorFactor = SIMD4(color, 1)
        }
    }

    /// Thick and slow. `depth` is how many meters light travels until it has `color`, `cloud` how much of it is scattered back.
    private static func syrup(_ color: SIMD3<Double>, depth: Double, cloud: Double, _ glow: SIMD3<Double>, ior: Double) -> @Sendable (inout MaterialResource) -> Void {
        {
            clear(color, ior: ior)(&$0)
            $0.tintDepth = depth
            $0.transmissionFactor = 1 - cloud
            $0.subsurfaceFactor = min(1, cloud * 4)
            $0.subsurfaceColor = glow
        }
    }

    public static let all: [RealMaterial] = [
        .init("oak-natural", "Natural Oak", "Wood/Oak", "wood oak light furniture floor", "Oiled oak boards with open pores and fine rays.", tune: grain(0.5)),
        .init("oak-planks-worn", "Worn Oak Planks", "Wood/Oak", "wood oak floor old rustic planks", "An old oak floor with gaps, dents and dark joints.", tune: grain(0.4)),
        .init("walnut", "Walnut", "Wood/Walnut", "wood walnut dark furniture", "Dark walnut boards with a soft satin finish.", tune: grain(0.5)),
        .init("pine-knotty", "Knotty Pine", "Wood/Pine", "wood pine knots light cabin", "Pale pine boards with resin lines and knots.", tune: grain(0.4)),
        .init("cherry", "Cherry", "Wood/Fine", "wood cherry red furniture", "Warm red cherry with fine flecks.", tune: grain(0.55)),
        .init("maple", "Maple", "Wood/Fine", "wood maple pale furniture kitchen", "Pale, quiet maple with a silky shine.", tune: grain(0.55)),
        .init("mahogany", "Mahogany", "Wood/Fine", "wood mahogany red dark furniture", "Deep red mahogany under a thin varnish.", tune: grain(0.5, coat: 0.35, 0.22)),
        .init("ebony", "Ebony", "Wood/Fine", "wood ebony black piano", "Nearly black ebony with faint brown grain.", tune: grain(0.5)),
        .init("teak-deck", "Teak Deck", "Wood/Outdoor", "wood teak deck boat garden", "Teak strips with dark caulked joints.", tune: grain(0.4)),
        .init("barn-wood", "Barn Wood", "Wood/Outdoor", "wood barn old weathered fence", "Weathered boards, split and silvered by the sun.", tune: grain(0.3)),
        .init("bark-oak", "Oak Bark", "Nature/Bark", "bark oak tree trunk nature", "Deep ridges with moss in the cracks."),
        .init("bark-pine", "Pine Bark", "Nature/Bark", "bark pine tree trunk nature", "Thick orange plates that flake at the edges."),
        .init("bark-birch", "Birch Bark", "Nature/Bark", "bark birch tree white nature", "White paper bark with dark scars."),
        .init("leaf-green", "Green Leaf", "Nature/Leaves", "leaf green plant veins", "A fresh leaf seen close, with veins and cells.", tune: { $0.realSize?.spread = .repeat; soft(0.35, [0.55, 0.85, 0.2])(&$0) }),
        .init("leaf-autumn", "Autumn Leaf", "Nature/Leaves", "leaf autumn orange plant veins", "A dry leaf in orange and brown.", tune: { $0.realSize?.spread = .repeat; soft(0.25, [1, 0.55, 0.15])(&$0) }),
        .init("fallen-leaves", "Fallen Leaves", "Nature/Ground", "leaves ground autumn forest", "A forest floor deep in autumn leaves."),
        .init("moss", "Moss", "Nature/Ground", "moss green ground forest", "Thick, springy moss.", tune: sheen([0.10, 0.14, 0.04], 0.8)),
        .init("grass-short", "Short Grass", "Nature/Ground", "grass lawn green ground", "A mown lawn, for ground seen from a few steps away.", tune: sheen([0.06, 0.09, 0.02], 0.8)),
        .init("soil", "Garden Soil", "Nature/Ground", "soil earth dirt ground garden", "Dark, crumbly earth."),
        .init("mud-cracked", "Cracked Mud", "Nature/Ground", "mud dry cracked desert ground", "A dry lake bed with curled plates."),
        .init("sand-beach", "Beach Sand", "Nature/Ground", "sand beach ground", "Fine pale sand with single dark grains."),
        .init("sand-rippled", "Rippled Sand", "Nature/Ground", "sand desert dune ground", "Dune sand with ripples from the wind."),
        .init("snow", "Fresh Snow", "Nature/Ground", "snow winter white ground", "Soft new snow with tiny crystals.", tune: soft(0.4, [0.75, 0.88, 1])),
        .init("marble-white", "White Marble", "Stone/Polished", "marble white stone polished kitchen", "Polished white marble with gray veins.", tune: soft(0.15, [1, 0.95, 0.88])),
        .init("marble-black", "Black Marble", "Stone/Polished", "marble black stone polished", "Polished black marble with bright veins."),
        .init("marble-green", "Green Marble", "Stone/Polished", "marble green stone polished", "Deep green marble with pale veins."),
        .init("granite-gray", "Gray Granite", "Stone/Polished", "granite gray stone polished counter", "Polished granite with mica that catches the light."),
        .init("terrazzo", "Terrazzo", "Stone/Polished", "terrazzo stone floor chips", "Marble chips set in pale cement."),
        .init("travertine", "Travertine", "Stone/Natural", "travertine stone beige pits", "Layered beige stone with open pits."),
        .init("limestone", "Limestone", "Stone/Natural", "limestone stone wall pale", "Soft pale stone with small fossils and pits."),
        .init("sandstone", "Sandstone", "Stone/Natural", "sandstone stone warm wall", "Warm, grainy stone in faint layers."),
        .init("slate", "Slate", "Stone/Natural", "slate stone dark roof floor", "Split dark slate with thin steps."),
        .init("granite-rough", "Rough Granite", "Stone/Natural", "granite rough rock stone", "Broken granite as it comes from the quarry."),
        .init("cobblestone", "Cobblestone", "Stone/Paving", "cobblestone street paving stone", "Old street stones worn round, with sand between."),
        .init("pebbles", "River Pebbles", "Stone/Paving", "pebbles river beach stone ground", "Smooth pebbles in many colors."),
        .init("gravel", "Gravel", "Stone/Paving", "gravel path stone ground", "Crushed stone for paths and yards."),
        .init("brick-red", "Red Brick", "Walls/Brick", "brick red wall house", "Clean red bricks with pale mortar."),
        .init("brick-old", "Old Brick", "Walls/Brick", "brick old wall loft", "Handmade bricks, chipped and uneven."),
        .init("brick-whitewashed", "Whitewashed Brick", "Walls/Brick", "brick white wall loft", "Old bricks under worn white paint."),
        .init("tile-subway", "Subway Tile", "Walls/Tile", "tile white kitchen bath glaze", "Glazed white tiles that each lean a little.", tune: coat(0.6, 0.04)),
        .init("tile-zellige", "Zellige Tile", "Walls/Tile", "tile green handmade glaze moroccan", "Handmade glazed tiles, no two alike.", tune: coat(0.8, 0.04)),
        .init("tile-terracotta", "Terracotta Tile", "Walls/Tile", "tile terracotta clay floor", "Warm clay floor tiles."),
        .init("plaster-smooth", "Smooth Plaster", "Walls/Plaster", "plaster white wall smooth", "A hand-smoothed white wall.", pixels: 1024),
        .init("plaster-venetian", "Venetian Plaster", "Walls/Plaster", "plaster venetian warm wall polished", "Polished warm plaster with trowel marks."),
        .init("plaster-old", "Old Plaster", "Walls/Plaster", "plaster old cracked wall", "Cracked, stained plaster."),
        .init("stucco", "Stucco", "Walls/Plaster", "stucco wall outside rough", "Rough outside plaster."),
        .init("concrete-smooth", "Smooth Concrete", "Walls/Concrete", "concrete smooth gray wall", "Cast concrete with fine bubbles and soft stains."),
        .init("concrete-rough", "Rough Concrete", "Walls/Concrete", "concrete rough gray old", "Worn concrete with open pores."),
        .init("asphalt", "Asphalt", "Walls/Concrete", "asphalt road street", "Road surface with stones and tar."),
        .init("paint-wall", "Wall Paint", "Paint/Wall", "paint wall white roller", "Matte paint with the texture of the roller.", pixels: 1024),
        .init("paint-peeling", "Peeling Paint", "Paint/Worn", "paint peeling old wood", "Old paint lifting off the wood in flakes."),
        .init("paint-rusted", "Rusting Paint", "Paint/Worn", "paint rust metal old", "Painted steel with rust breaking through."),
        .init("car-paint-red", "Red Car Paint", "Paint/Car", "paint car red metallic gloss", "Metallic flakes under a deep clear coat.", pixels: 1024, tune: coat(1, 0.02)),
        .init("car-paint-blue", "Blue Car Paint", "Paint/Car", "paint car blue metallic gloss", "Metallic flakes under a deep clear coat.", pixels: 1024, tune: coat(1, 0.02)),
        .init("lacquer-black", "Black Lacquer", "Paint/Car", "lacquer black piano gloss", "Mirror-smooth black lacquer with hairline swirls.", pixels: 1024, tune: coat(1, 0.02)),
        .init("steel-brushed", "Brushed Steel", "Metal/Steel", "metal steel brushed kitchen", "Stainless steel brushed in one direction.", tune: { $0.anisotropy = 0.6 }),
        .init("steel-galvanized", "Galvanized Steel", "Metal/Steel", "metal steel zinc galvanized", "Zinc crystals on sheet steel."),
        .init("chrome", "Chrome", "Metal/Steel", "metal chrome mirror polished", "Mirror chrome with faint wipe marks.", pixels: 1024),
        .init("iron-cast", "Cast Iron", "Metal/Iron", "metal iron cast dark pan", "Dark, grainy cast iron."),
        .init("iron-rusty", "Rusty Iron", "Metal/Iron", "metal iron rust old", "Iron with thick, layered rust."),
        .init("aluminum-blasted", "Blasted Aluminum", "Metal/Light", "metal aluminum matte", "Fine matte aluminum.", pixels: 1024),
        .init("titanium", "Titanium", "Metal/Light", "metal titanium satin", "Satin titanium with a warm cast.", pixels: 1024),
        .init("gold-polished", "Polished Gold", "Metal/Precious", "metal gold polished jewelry", "Bright gold with fine hairlines.", pixels: 1024),
        .init("silver-worn", "Worn Silver", "Metal/Precious", "metal silver old jewelry", "Old silver, scratched and lightly tarnished."),
        .init("brass-satin", "Satin Brass", "Metal/Copper", "metal brass satin warm", "Warm brass with a soft finish."),
        .init("copper-hammered", "Hammered Copper", "Metal/Copper", "metal copper hammered pot", "Copper shaped by hand with a round hammer."),
        .init("copper-verdigris", "Weathered Copper", "Metal/Copper", "metal copper green roof old", "Copper turned green by rain."),
        .init("linen", "Linen", "Fabric/Woven", "fabric linen natural cloth", "Natural linen with uneven threads.", tune: sheen([0.10, 0.09, 0.07], 0.8)),
        .init("denim", "Denim", "Fabric/Woven", "fabric denim blue jeans", "Blue denim with its slanted weave.", tune: sheen([0.05, 0.06, 0.08], 0.8)),
        .init("tweed", "Tweed", "Fabric/Woven", "fabric tweed wool brown", "Coarse wool in mixed browns.", tune: sheen([0.08, 0.07, 0.05], 0.8)),
        .init("burlap", "Burlap", "Fabric/Woven", "fabric burlap sack rough", "Rough sackcloth with loose threads."),
        .init("silk", "Red Silk", "Fabric/Woven", "fabric silk red satin", "Smooth silk with a flowing shine.", tune: { $0.anisotropy = 0.5; $0.sheenColor = [0.12, 0.03, 0.04]; $0.sheenRoughness = 0.3 }),
        .init("wool-knit", "Knitted Wool", "Fabric/Soft", "fabric wool knit sweater", "Thick knitted yarn with stray fibers.", tune: sheen([0.14, 0.13, 0.11], 0.8)),
        .init("velvet", "Green Velvet", "Fabric/Soft", "fabric velvet green", "Deep velvet, brushed in changing directions.", tune: sheen([0.10, 0.30, 0.18], 0.5)),
        .init("suede", "Suede", "Fabric/Soft", "suede leather soft brown", "Soft brushed leather.", tune: sheen([0.14, 0.10, 0.07], 0.85)),
        .init("leather-brown", "Brown Leather", "Leather", "leather brown sofa bag", "Full-grain leather with pores and creases."),
        .init("leather-black", "Black Leather", "Leather", "leather black jacket", "Fine black leather."),
        .init("leather-old", "Old Leather", "Leather", "leather old worn brown", "Cracked leather, rubbed pale by use."),
        .init("porcelain", "Porcelain", "Ceramic", "ceramic porcelain white glaze", "White porcelain under clear glaze.", pixels: 1024, tune: soft(0.2, [1, 0.94, 0.86], coat: 1)),
        .init("celadon", "Celadon", "Ceramic", "ceramic green glaze crackle", "Green glaze with a fine net of cracks.", tune: coat(1, 0.03)),
        .init("stoneware", "Speckled Stoneware", "Ceramic", "ceramic stoneware speckled pottery", "Cream glaze with iron speckles.", tune: coat(0.7, 0.06)),
        .init("plastic-gloss", "Glossy Plastic", "Plastic", "plastic red gloss toy", "Shiny molded plastic with light scratches.", pixels: 1024),
        .init("plastic-textured", "Textured Plastic", "Plastic", "plastic black matte electronics", "Fine-grained plastic as used for electronics.", pixels: 1024),
        .init("rubber", "Rubber", "Plastic", "rubber black tire matte", "Matte black rubber with dust in the scuffs.", pixels: 1024),
        .init("carbon-fiber", "Carbon Fiber", "Plastic", "carbon fiber weave car", "Woven carbon under clear resin.", tune: coat(1, 0.02)),
        .init("glass-clear", "Clear Glass", "Glass", "glass clear window", "Window glass with a slight wave.", pixels: 1024, tune: clear([0.97, 0.99, 0.98], ior: 1.52)),
        .init("glass-frosted", "Frosted Glass", "Glass", "glass frosted bath", "Etched glass that blurs what is behind it.", pixels: 1024, tune: clear([0.95, 0.98, 0.97], ior: 1.52)),
        .init("glass-reeded", "Reeded Glass", "Glass", "glass reeded ribbed", "Glass with upright ribs.", pixels: 1024, tune: clear([0.95, 0.98, 0.97], ior: 1.52)),
        .init("glass-bottle", "Bottle Glass", "Glass", "glass bottle green", "Green glass with an uneven surface.", pixels: 1024, tune: clear([0.30, 0.52, 0.28], ior: 1.52)),
        .init("water-calm", "Calm Water", "Water", "water calm pool lake", "Still water with small ripples.", pixels: 1024, tune: clear([0.86, 0.95, 0.95], ior: 1.333)),
        .init("water-sea", "Sea Water", "Water", "water sea ocean waves", "Open water with crossing waves."),
        .init("ice", "Ice", "Water", "ice winter frozen", "Clear ice with cracks and trapped air.", tune: { $0.transmissionFactor = 0.35; $0.ior = 1.31; $0.subsurfaceFactor = 0.3; $0.subsurfaceColor = [0.6, 0.85, 1] }),
        .init("honey", "Honey", "Food/Sweet", "honey food amber jar breakfast sweet clear", "Clear honey, golden where it is thin and amber where it is deep, with tiny bubbles.", pixels: 1024,
              tune: syrup([0.86, 0.40, 0.03], depth: 0.05, cloud: 0.08, [1, 0.55, 0.08], ior: 1.49)),
        .init("honey-creamy", "Creamy Honey", "Food/Sweet", "honey food cream jar breakfast sweet", "Stirred honey, pale and thick with fine sugar.", pixels: 1024, tune: soft(0.6, [1, 0.78, 0.36])),
        .init("syrup", "Maple Syrup", "Food/Sweet", "syrup maple food pancake sweet clear", "Thin brown syrup that is golden in a thin film.", pixels: 1024,
              tune: syrup([0.64, 0.24, 0.03], depth: 0.05, cloud: 0, [1, 0.4, 0.05], ior: 1.46)),
        .init("caramel", "Caramel", "Food/Sweet", "caramel toffee food sauce sweet", "Glossy, creamy caramel that glows at its edges.", pixels: 1024, tune: soft(0.55, [1, 0.45, 0.12], coat: 0.6)),
        .init("wax", "Candle Wax", "Soft/Wax", "wax candle soft", "Cream wax that glows at thin edges.", pixels: 1024, tune: soft(0.7, [1, 0.72, 0.38])),
        .init("skin-light", "Light Skin", "Soft/Skin", "skin light character", "Skin with pores, fine lines and freckles.", tune: soft(0.45, [1, 0.38, 0.22])),
        .init("skin-tan", "Tan Skin", "Soft/Skin", "skin tan character", "Skin with pores and fine lines.", tune: soft(0.4, [1, 0.35, 0.18])),
        .init("skin-dark", "Dark Skin", "Soft/Skin", "skin dark character", "Skin with pores and fine lines.", tune: soft(0.35, [0.95, 0.28, 0.13])),
        .init("paper", "Paper", "Soft/Paper", "paper cream sheet", "Uncoated paper with soft fibers.", pixels: 1024),
        .init("cardboard", "Cardboard", "Soft/Paper", "cardboard box brown", "Brown board with faint ribs."),
        .init("cork", "Cork", "Soft/Paper", "cork board brown", "Pressed cork granules."),
    ]
}
