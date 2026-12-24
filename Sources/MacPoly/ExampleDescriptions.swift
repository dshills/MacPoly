import Foundation

/// What the example projects show, in the words a person would search for. Each text describes the picture beside the project.
enum ExampleDescriptions {
    typealias Entry = (title: String, detail: String)

    static func entry(for name: String) -> Entry { all[name] ?? (name, "An example project") }

    static let all: [String: Entry] = [
        "AlhambraZelligeCourtyard": ("Alhambra Courtyard", "A Moorish palace courtyard at dusk, with a green dome, colorful tiles, orange trees and a red bridge over a pool"),
        "AlpineExpressViaduct": ("Steam Train on a Viaduct", "A steam locomotive with red carriages crosses a stone bridge over a lake at sunset"),
        "AlpineLandscape": ("Mountain Lake", "Snowy mountains, dark pine trees and grass around a clear blue lake"),
        "ArcticAirshipGalleon": ("Arctic Ship and Airship", "A sailing ship and a golden airship among icebergs, under green and purple northern lights"),
        "ArtDecoStarportNoir": ("Rocket in the City", "A shiny 1930s rocket on its launch pad, with skyscrapers and a small airship behind it"),
        "ArticulatedRobot": ("Waving Robot", "A friendly white robot waves from a round platform in a workshop"),
        "AtlantisBioluminescentTemple": ("Atlantis Temple", "A sunken marble temple with a golden dragon, jellyfish, clownfish and glowing coral"),
        "BoraBoraCoralAtollBungalows": ("Bora Bora Bungalows", "Thatched bungalows on stilts along a wooden pier, above a turquoise lagoon with a sailboat and a green island"),
        "BotanicalConservatory": ("Botanical Garden", "A marble fountain and potted orange trees under a glass dome"),
        "CappadociaSunriseBalloons": ("Balloons at Sunrise", "Colorful hot-air balloons float over the rock towers of Cappadocia and a quiet river"),
        "CinematicWatchMacro": ("Watch Close-Up", "A steel wristwatch with a leather strap, so close that you see its gears and jewels"),
        "CoastalLighthouseStorm": ("Lighthouse on the Rocks", "A red and white lighthouse and a small cottage on dark stone columns in the evening sea"),
        "ConcertGrandPiano": ("Grand Piano on Stage", "A black grand piano with an open lid on a wooden stage, in front of a red velvet curtain"),
        "CyberRainStormSkyline": ("City in the Rain", "A neon city at night in the rain, with a monorail, a hover bike and a small ramen shop"),
        "DeepSeaBathysphere": ("Yellow Submarine", "A small yellow submarine explores coral, jellyfish and an old stone window under the sea"),
        "DutchWindmillTulipCanals": ("Windmills and Tulips", "Dutch windmills beside a canal, with rows of red, yellow and purple tulips and a stone bridge"),
        "EmeraldForestVikingFjord": ("Viking Fjord", "A Viking longship with a dragon head and a striped sail lies beside a wooden hall in a green fjord"),
        "GatsbyJazzLounge": ("Jazz Bar", "A 1920s bar with a glowing jukebox, red stools, a coffee machine and green and gold wallpaper"),
        "GrandChessAtelier": ("Chess by Candlelight", "Golden and purple metal chess pieces on a marble board, with candles and a chess clock"),
        "HighlandCastleKeep": ("Highland Castle", "A stone castle with round towers on a rock in a Scottish lake, with a bridge to its gate"),
        "HypercarStudioReveal": ("Red Sports Car", "A shiny red sports car in a dark photo studio"),
        "JadeTeaCeremony": ("Jade Tea Set", "A green jade teapot with two cups of tea, candles and a cherry blossom twig on a wooden tray"),
        "KineticOrreryTrackedCameraStudio": ("Planets of Brass", "A room with a big brass model of the planets around a shining sun, under a ceiling of stars"),
        "KyotoAutumnTemple": ("Pagoda in Autumn", "A red Japanese pagoda with a torii gate and a bridge, mirrored in a pond among orange maple trees"),
        "KyotoSakuraTeahouseKoiBridge": ("Teahouse in Spring", "A Japanese teahouse and a red bridge between pink cherry trees, with stepping stones and koi in the pond"),
        "LowPolyIsland": ("Low-Poly Island in Three Seasons", "A little island with a house, trees and a sailboat. Its palette has a spring, an autumn and a winter look, ready for a game"),
        "LunarCraterOutpost": ("Moon Base", "An astronaut with a rover, a glass dome and a satellite on the Moon, with the Earth in the black sky"),
        "MachuPicchuAndeanCondorTemple": ("Temple in the Andes", "Stone terraces and a sun temple like Machu Picchu, with a rope bridge and a flying condor"),
        "MediterraneanSailingSunset": ("Sailing at Sunset", "A sailboat on calm water at sunset, with a wooden pier, a lighthouse and birds"),
        "MidCenturyLounge": ("Living Room from the Fifties", "An orange and a green armchair, a round rug, a brass lamp and an arched bookshelf"),
        "MistyLanternGarden": ("Torii Gates in the Mist", "Red Japanese gates in a misty pond with stone lanterns, water lilies and dark red trees"),
        "NeoTokyoCyberAlley": ("Neon Alley in Tokyo", "A narrow street at night with neon signs, a ramen bar, a red drinks machine and a hover bike"),
        "NeuschwansteinWinterFairytale": ("Fairytale Castle in Winter", "A white castle on a snowy rock under northern lights, with a stone bridge and a timbered house"),
        "NonDestructiveModifierAtelier": ("Sculptures in the Sun", "Five modern sculptures on white blocks in the sun: a cut cube, a wire ball, a twisted column, a green stone and a blue knot"),
        "NotreDamePipeOrgan": ("Church Organ", "A big pipe organ in a stone church, where round and tall stained-glass windows throw colored light on the floor"),
        "PetraRoseCityTreasuryCanyon": ("Petra in the Desert", "The Treasury of Petra carved into red canyon walls, with camels, an obelisk and a striped tent"),
        "PhysicsDominoDrop": ("Dominoes and Dice", "A row of dominoes falls on a wooden desk, with dice in the air and a green cloth over a silver ball"),
        "RedPlanetColonyOutpost": ("Mars Base", "An astronaut, a rover and a big orange walking robot beside a round house on Mars"),
        "SaharaOasisTwilight": ("Pyramid at the Oasis", "An Egyptian pyramid with two obelisks and painted columns, mirrored in a pond with reeds and torches"),
        "SamuraiDojoArmory": ("Samurai Room", "A samurai sword and armor in a Japanese room, with candles, a green teapot and an old globe"),
        "SantoriniSunsetVilla": ("Santorini at Sunset", "White Greek houses with a blue dome above the sea, flower pots and a red and golden carriage"),
        "SciFiSpacecraft": ("Spaceship in the Hangar", "A gray and orange spaceship with swept wings on a round landing pad"),
        "SculptedMandalaPorcelainAtelier": ("Pottery Workshop", "A green, a bronze and a white and gold vase on a workbench beside a veiled marble figure, with shelves full of pots"),
        "SculptedVaseStudio": ("Marble Vase", "A white marble vase with olive branches on a wooden stand, with golden letters in soft window light"),
        "StarterProp": ("Simple Box", "A plain box with two recessed panels, mirrored from one half. Good for a first try"),
        "StradivariusLuthierAtelier": ("Violin Maker’s Table", "A violin with its bow, a candle and sheet music on a wooden table, in front of a window with a mountain lake"),
        "SwissAlpineChaletMotorcycle": ("Chalet and Motorcycle", "A classic green motorcycle in front of a wooden Swiss chalet in the snow, under northern lights"),
        "TajMahalAlpenglowPalace": ("Taj Mahal", "The white marble Taj Mahal in pink evening light, with a long pool, cypress trees and a jeweled crown"),
        "VenetianCanalBridge": ("Bridge in Venice", "A gondola on a narrow canal in Venice, in front of a white stone bridge and a bell tower"),
        "VenetianCarnivalGondolaPiazza": ("Grand Canal in Venice", "Gondolas on a wide canal between colorful palaces, with striped poles, street lamps and a bell tower at sunset"),
        "VersaillesCrystalBallroom": ("Palace Room with Fireplace", "A blue and gold room with a chandelier, a marble fireplace, bookshelves, a grand piano and a red rug"),
        "VictorianClocktowerFog": ("London Tram", "A red tram on a wet cobbled street in front of Big Ben on a hazy evening"),
        "Windmill": ("Turning Windmill", "A small windmill whose four red, white and blue blades turn. Good for a first look at animation")
    ]
}
