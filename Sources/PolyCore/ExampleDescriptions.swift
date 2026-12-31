import Foundation

/// What the example projects show, in the words a person would search for. Each text describes the picture beside the project.
public enum ExampleDescriptions {
    public typealias Entry = (title: String, detail: String)

    public static func entry(for name: String) -> Entry { all[name] ?? (name, ExampleGallery.localDetails[name] ?? "An example project") }

    private static let small: Set<String> = ["the", "a", "an", "of", "in", "on", "at", "with", "and", "my", "example", "project", "scene", "macpoly"]
    private static func parts(_ text: String) -> [String] {
        // Apostrophes belong to their word: blacksmith's is blacksmiths. BlacksmithForge is two words.
        var spaced = ""
        for letter in text.filter({ !"'’‘".contains($0) }) {
            if letter.isUppercase, spaced.last?.isLowercase == true { spaced.append(" ") }
            spaced.append(letter)
        }
        return spaced.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !small.contains($0) }
    }

    private static let known = all.keys.sorted().map { (name: $0, title: parts(all[$0]!.title), file: parts($0)) }

    /// The file names of the examples that a person or an agent may mean by a few words, such as "the blacksmith's forge".
    /// One name when it is clear, several when the words fit more than one, and none when they fit nothing.
    public static func names(for words: String) -> [String] {
        let wanted = parts(words)
        guard !wanted.isEmpty else { return [] }
        let joined = wanted.joined()
        // Keep old partial-name matches stable when an optional pack is added.
        let local = ExampleGallery.localDetails.keys.filter { parts($0) == wanted || parts($0).joined() == joined }
        if !local.isEmpty { return local.sorted() }
        let same = known.filter { $0.title == wanted || $0.file == wanted || $0.file.joined() == joined }
        if !same.isEmpty { return same.map(\.name) }
        func fits(_ word: String, _ other: String) -> Bool { word == other || word + "s" == other || word == other + "s" }
        return known.filter { example in wanted.allSatisfy { word in (example.title + example.file).contains { fits(word, $0) } } }.map(\.name)
    }

    public static let all: [String: Entry] = [
        "AlhambraZelligeCourtyard": ("Alhambra Courtyard", "A Moorish palace courtyard at dusk, with a green dome, colorful tiles, orange trees and a red bridge over a pool"),
        "AlpineExpressViaduct": ("Steam Train on a Viaduct", "A steam locomotive with red carriages crosses a stone bridge over a lake at sunset"),
        "AlpineLandscape": ("Mountain Lake", "Snowy mountains, dark pine trees and grass around a clear blue lake"),
        "ArcticAirshipGalleon": ("Arctic Ship and Airship", "A sailing ship and a golden airship among icebergs, under green and purple northern lights"),
        "ArtDecoStarportNoir": ("Rocket in the City", "A shiny 1930s rocket on its launch pad, with skyscrapers and a small airship behind it"),
        "ArticulatedRobot": ("Waving Robot", "A friendly white robot waves from a round platform in a workshop"),
        "AtlantisBioluminescentTemple": ("Atlantis Temple", "A sunken marble temple with a golden dragon, jellyfish, clownfish and glowing coral"),
        "BlacksmithForge": ("Blacksmith’s Forge", "A glowing sword on an anvil with flying sparks, in front of a brick hearth with a real fire"),
        "BoraBoraCoralAtollBungalows": ("Bora Bora Bungalows", "Thatched bungalows on stilts along a wooden pier, above a turquoise lagoon with a sailboat and a green island"),
        "BotanicalConservatory": ("Botanical Garden", "A marble fountain and potted orange trees under a glass dome"),
        "CanyonBuggy": ("Canyon Buggy, Low Poly", "A desert buggy with wheels that turn and steer and springs that work, on a dune in a red canyon. Ready for a game"),
        "CappadociaSunriseBalloons": ("Balloons at Sunrise", "Colorful hot-air balloons float over the rock towers of Cappadocia and a quiet river"),
        "CinematicWatchMacro": ("Watch Close-Up", "A steel wristwatch with a leather strap, so close that you see its gears and jewels"),
        "CoastalLighthouseStorm": ("Lighthouse on the Rocks", "A red and white lighthouse and a small cottage on dark stone columns in the evening sea"),
        "ConcertGrandPiano": ("Grand Piano on Stage", "A black grand piano with an open lid on a wooden stage, in front of a red velvet curtain"),
        "CrystalDungeonKit": ("Crystal Dungeon, Low Poly", "A treasure hall between glowing crystals, built from 24 parts that snap together, with a door and a chest that open"),
        "CyberRainStormSkyline": ("City in the Rain", "A neon city at night in the rain, with a monorail, a hover bike and a small ramen shop"),
        "DeepSeaBathysphere": ("Yellow Submarine", "A small yellow submarine explores coral, jellyfish and an old stone window under the sea"),
        "DutchWindmillTulipCanals": ("Windmills and Tulips", "Dutch windmills beside a canal, with rows of red, yellow and purple tulips and a stone bridge"),
        "EmberDragon": ("Fire-Breathing Dragon", "A green dragon with red wings sits on a broken tower and breathes fire over a town at dusk"),
        "EmeraldForestVikingFjord": ("Viking Fjord", "A Viking longship with a dragon head and a striped sail lies beside a wooden hall in a green fjord"),
        "GatsbyJazzLounge": ("Jazz Bar", "A 1920s bar with a glowing jukebox, red stools, a coffee machine and green and gold wallpaper"),
        "GoldenHourStreet": ("Old Street at Golden Hour", "A cobbled Italian street after the rain, with a small cafe, flowers, laundry and a bicycle in low evening sun"),
        "GrandChessAtelier": ("Chess by Candlelight", "Golden and purple metal chess pieces on a marble board, with candles and a chess clock"),
        "HighlandCastleKeep": ("Highland Castle", "A stone castle with round towers on a rock in a Scottish lake, with a bridge to its gate"),
        "Hummingbird": ("Hummingbird at a Flower", "A hummingbird with shiny green feathers drinks from a red trumpet flower, close up in soft light"),
        "HypercarStudioReveal": ("Red Sports Car", "A shiny red sports car in a dark photo studio"),
        "JadeTeaCeremony": ("Jade Tea Set", "A green jade teapot with two cups of tea, candles and a cherry blossom twig on a wooden tray"),
        "KineticOrreryTrackedCameraStudio": ("Planets of Brass", "A room with a big brass model of the planets around a shining sun, under a ceiling of stars"),
        "KyotoAutumnTemple": ("Pagoda in Autumn", "A red Japanese pagoda with a torii gate and a bridge, mirrored in a pond among orange maple trees"),
        "KyotoSakuraTeahouseKoiBridge": ("Teahouse in Spring", "A Japanese teahouse and a red bridge between pink cherry trees, with stepping stones and koi in the pond"),
        "LanternExplorer": ("Girl with a Lantern", "A girl in a yellow coat walks through an old mossy forest with her lantern. She can also stand still and run"),
        "LeafKnight": ("Leaf Knight, Low Poly", "A small forest hero in bronze armor and a cloak of leaves, who can stand, walk, run and swing his sword. Ready for a game"),
        "LowPolyIsland": ("Low-Poly Island in Three Seasons", "A little island with a house, trees and a sailboat. Its palette has a spring, an autumn and a winter look, ready for a game"),
        "LunarCraterOutpost": ("Moon Base", "An astronaut with a rover, a glass dome and a satellite on the Moon, with the Earth in the black sky"),
        "MachuPicchuAndeanCondorTemple": ("Temple in the Andes", "Stone terraces and a sun temple like Machu Picchu, with a rope bridge and a flying condor"),
        "MarbleRun": ("Marble Run", "Glass marbles roll down a wooden track, through a brass funnel and past small bells. Press Play to watch"),
        "MediterraneanSailingSunset": ("Sailing at Sunset", "A sailboat on calm water at sunset, with a wooden pier, a lighthouse and birds"),
        "MidCenturyLounge": ("Living Room from the Fifties", "An orange and a green armchair, a round rug, a brass lamp and an arched bookshelf"),
        "MistyLanternGarden": ("Torii Gates in the Mist", "Red Japanese gates in a misty pond with stone lanterns, water lilies and dark red trees"),
        "MoonlitDuel": ("Duel under the Moon", "Two sword fighters in flowing robes cross their blades in tall grass, in front of a huge full moon"),
        "MossGolem": ("Moss Golem, Low Poly", "A gentle giant of river stones and moss with a snail for a friend. He can walk, and he is ready for a game"),
        "NeoTokyoCyberAlley": ("Neon Alley in Tokyo", "A narrow street at night with neon signs, a ramen bar, a red drinks machine and a hover bike"),
        "NeuschwansteinWinterFairytale": ("Fairytale Castle in Winter", "A white castle on a snowy rock under northern lights, with a stone bridge and a timbered house"),
        "NonDestructiveModifierAtelier": ("Sculptures in the Sun", "Five modern sculptures on white blocks in the sun: a cut cube, a wire ball, a twisted column, a green stone and a blue knot"),
        "NotreDamePipeOrgan": ("Church Organ", "A big pipe organ in a stone church, where round and tall stained-glass windows throw colored light on the floor"),
        "PerfumeBottle": ("Perfume Bottle and Rose", "A glass perfume bottle on a wet stone with a pink rose and a silk ribbon, like a photo in a magazine"),
        "PetraRoseCityTreasuryCanyon": ("Petra in the Desert", "The Treasury of Petra carved into red canyon walls, with camels, an obelisk and a striped tent"),
        "PhysicsDominoDrop": ("Dominoes and Dice", "A row of dominoes falls on a wooden desk, with dice in the air and a green cloth over a silver ball"),
        "PirateCoveGameSet": ("Pirate Cove, Low Poly", "A pirate ship, a harbor hut, palms, a cannon and a treasure chest on a sunny beach, all made as separate game parts"),
        "RainyLibrary": ("Cat in the Library", "A ginger cat sleeps on a window seat between bookshelves while rain runs down the window"),
        "RedPlanetColonyOutpost": ("Mars Base", "An astronaut, a rover and a big orange walking robot beside a round house on Mars"),
        "RuneArmory": ("Rune Weapons, Low Poly", "Eight weapons with glowing signs, a quiver and a shield on a wooden rack beside a forge. Each one is its own game part"),
        "SaharaOasisTwilight": ("Pyramid at the Oasis", "An Egyptian pyramid with two obelisks and painted columns, mirrored in a pond with reeds and torches"),
        "SamuraiDojoArmory": ("Samurai Room", "A samurai sword and armor in a Japanese room, with candles, a green teapot and an old globe"),
        "SantoriniSunsetVilla": ("Santorini at Sunset", "White Greek houses with a blue dome above the sea, flower pots and a red and golden carriage"),
        "SciFiSpacecraft": ("Spaceship in the Hangar", "A gray and orange spaceship with swept wings on a round landing pad"),
        "SculptedMandalaPorcelainAtelier": ("Pottery Workshop", "A green, a bronze and a white and gold vase on a workbench beside a veiled marble figure, with shelves full of pots"),
        "SculptedVaseStudio": ("Marble Vase", "A white marble vase with olive branches on a wooden stand, with golden letters in soft window light"),
        "SkyWhale": ("Whale in the Clouds", "A humpback whale flies through golden clouds and carries a village, a lighthouse and a waterfall on its back"),
        "SlowMorning": ("Breakfast by the Window", "A croissant, figs, blueberries, honey and coffee beside wildflowers on a wooden table in morning sun"),
        "SnowFox": ("Red Fox in the Snow", "A red fox with thick fur walks through fresh snow between birch trees in warm winter light"),
        "StarterProp": ("Simple Box", "A plain box with two recessed panels, mirrored from one half. Good for a first try"),
        "StradivariusLuthierAtelier": ("Violin Maker’s Table", "A violin with its bow, a candle and sheet music on a wooden table, in front of a window with a mountain lake"),
        "SwissAlpineChaletMotorcycle": ("Chalet and Motorcycle", "A classic green motorcycle in front of a wooden Swiss chalet in the snow, under northern lights"),
        "TajMahalAlpenglowPalace": ("Taj Mahal", "The white marble Taj Mahal in pink evening light, with a long pool, cypress trees and a jeweled crown"),
        "TurtleReef": ("Sea Turtle over a Reef", "A green sea turtle glides over colorful coral, with small fish and sun rays falling through clear blue water"),
        "VenetianCanalBridge": ("Bridge in Venice", "A gondola on a narrow canal in Venice, in front of a white stone bridge and a bell tower"),
        "VenetianCarnivalGondolaPiazza": ("Grand Canal in Venice", "Gondolas on a wide canal between colorful palaces, with striped poles, street lamps and a bell tower at sunset"),
        "VersaillesCrystalBallroom": ("Palace Room with Fireplace", "A blue and gold room with a chandelier, a marble fireplace, bookshelves, a grand piano and a red rug"),
        "VictorianClocktowerFog": ("London Tram", "A red tram on a wet cobbled street in front of Big Ben on a hazy evening"),
        "VillageGameSet": ("Floating Village, Low Poly", "Timbered houses, a windmill, a well and a stone bridge on a small floating island, all made as separate game parts"),
        "Windmill": ("Turning Windmill", "A small windmill whose four red, white and blue blades turn. Good for a first look at animation")
    ]
}

/// Gallery membership is independent of legacy project lookup. The guide generator
/// reads these ordered lists as well. Only explicitly named local projects are shown.
public enum ExampleGallery {
    public enum Shelf: String, CaseIterable, Sendable {
        case featured, learn, studies

        public var title: String { rawValue.capitalized }
        public var names: [String] {
            switch self {
            case .featured: ExampleGallery.featured
            case .learn: ExampleGallery.learn
            case .studies: ExampleGallery.studies
            }
        }
    }

    public static let featured = [
        "Last Train", "Tidal Mechanics", "The Red Thread", "RainyLibrary",
        "HypercarStudioReveal", "The Last Crossing", "Hummingbird", "PerfumeBottle",
        "LeafKnight", "TurtleReef", "SlowMorning", "CanyonBuggy"
    ]
    public static let learn = [
        "Windmill", "StarterProp", "LowPolyIsland", "SculptedVaseStudio",
        "ArticulatedRobot", "MarbleRun", "LanternExplorer", "EmberDragon",
        "BlacksmithForge", "CinematicWatchMacro", "MidCenturyLounge", "KineticOrreryTrackedCameraStudio",
        "NonDestructiveModifierAtelier", "PhysicsDominoDrop", "CrystalDungeonKit", "MoonlitDuel"
    ]
    public static let studies = [
        "The Watchmaker", "The Glasshouse", "The Observatory",
        "The Last Bee", "The Cathedral Below", "The Dragon's Library"
    ]
    public static let localDetails = [
        "Last Train": "A red umbrella under neon signs in a rain-soaked street at night",
        "Tidal Mechanics": "Two clockwork koi circle a pearl in blue enamel and gold",
        "The Red Thread": "Two dancers woven from red and ivory fibers",
        "The Last Crossing": "A traveler carries a lantern across a misty gorge",
        "The Watchmaker": "Steel tweezers guide a tiny fastener into a pocket watch under repair",
        "The Glasshouse": "A red maple, butterflies and a fountain in an overgrown Victorian conservatory",
        "The Observatory": "A lone astronomer watches a solar eclipse inside a monumental brass instrument",
        "The Last Bee": "A splash rises beside a honeybee as a raindrop hits a leaf",
        "The Cathedral Below": "A diver finds a gilded reliquary and a moray beneath a submerged stained glass window",
        "The Dragon's Library": "A reader keeps a sleeping dragon company among the books",
        // Retired studies still open by name and retain their Save As protection.
        "After the Storm": "Sunlight breaks through over a Scandinavian fishing village",
        "Velocity": "A racing motorcycle with exposed mechanical details",
        "Midnight Express": "A railway carriage at night"
    ]

    public struct Entry: Identifiable, Sendable {
        public let id: String
        public let shelf: Shelf
        public let title: String
        public let detail: String
        public let packageURL: URL
        public let previewURL: URL?

        public func matches(_ query: String) -> Bool {
            "\(title) \(detail) \(id)".hasWords(of: query)
        }
    }

    public static var localFolder: URL {
        URL.applicationSupportDirectory.appending(path: "MacPoly/Gallery", directoryHint: .isDirectory)
    }

    /// Where the examples can be: in the application this code runs in or belongs to, or in the folder it was started from.
    public static func folders(of program: URL? = Bundle.main.executableURL, startedIn folder: String = FileManager.default.currentDirectoryPath) -> [URL] {
        var places: [URL] = []
        var place = program?.resolvingSymlinksInPath()
        while let now = place, now.pathComponents.count > 1 {
            if now.pathExtension == "app" { places.append(now.appending(path: "Contents/Resources/Examples")) }
            place = now.deletingLastPathComponent()
        }
        return places + [URL(fileURLWithPath: folder).appending(path: "Examples")]
    }

    private static func package(_ name: String, in folder: URL) -> URL? {
        let package = folder.appending(path: name + ".macpoly", directoryHint: .isDirectory)
        guard FileManager.default.isReadableFile(atPath: package.appending(path: "manifest.json").path),
              FileManager.default.isReadableFile(atPath: package.appending(path: "scene.json").path) else { return nil }
        return package
    }

    /// Older scripts may still refer to a study after it leaves the curated shelves.
    public static func localPackage(named name: String, in folder: URL = localFolder) -> URL? {
        guard localDetails[name] != nil else { return nil }
        return package(name, in: folder)
    }

    /// A local pack never shadows a bundled example or exposes unrelated files.
    public static func entries(folders: [URL] = folders(), local: URL = localFolder) -> [Entry] {
        let fm = FileManager.default
        return Shelf.allCases.flatMap { shelf in
            shelf.names.compactMap { name -> Entry? in
                let detail = localDetails[name]
                let roots = detail == nil ? folders : [local]
                for folder in roots {
                    guard let package = package(name, in: folder) else { continue }
                    let preview = ["jpg", "png"].map { folder.appending(path: name + "." + $0) }
                        .first { fm.isReadableFile(atPath: $0.path) }
                    let info = ExampleDescriptions.entry(for: name)
                    return Entry(id: name, shelf: shelf, title: detail == nil ? info.title : name,
                                 detail: detail ?? info.detail, packageURL: package, previewURL: preview)
                }
                return nil
            }
        }
    }
}
