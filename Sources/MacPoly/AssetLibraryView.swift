import SwiftUI
import AppKit
import ImageIO
import simd
import PolyCore
import PolyEvaluation
import PolyJobs

/// Curated Asset, Material, Procedural Shader, and Look-Dev Studio Library (`V1.7`).
@MainActor
struct AssetLibraryView: View {
    @Bindable var editorState: DocumentEditorState
    @Bindable var chrome: StudioChrome
    @Environment(\.studioColors) private var colors
    @State private var search = ""

    enum LibraryTab: String, CaseIterable, Identifiable {
        case examples = "Examples"
        case assets = "Assets"
        case online = "Online"
        case props = "Models"
        case materials = "Materials"
        case studios = "Studios"
        case linked = "Linked Files"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .examples: "photo.on.rectangle"
            case .assets: "shippingbox"
            case .online: "icloud"
            case .props: "cube"
            case .materials: "paintpalette"
            case .studios: "light.panel"
            case .linked: "link"
            }
        }
        var hint: String {
            switch self {
            case .examples: "Finished projects. Click one to open it in a new window."
            case .assets: "Your own things and MacPoly’s, ready for every project. Click or drag one."
            case .online: "Download an asset, then click or drag it into the scene."
            case .props: "Click a model to add it, or drag it to where it should stand."
            case .materials: "Click a material for the selected object, or drag it onto any object."
            case .studios: "Click a set to light and stage your scene."
            case .linked: "Reuse objects and materials from other projects."
            }
        }
    }

    init(editorState: DocumentEditorState, chrome: StudioChrome) {
        self.editorState = editorState
        self.chrome = chrome
    }

    private func close() { chrome.panel = nil }

    private func matches(_ text: String...) -> Bool {
        text.joined(separator: " ").hasWords(of: search)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Library").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 9).padding(.bottom, 10)
                    .accessibilityAddTraits(.isHeader)
                ForEach(LibraryTab.allCases) { page in
                    let chosen = chrome.libraryPage == page
                    Button { chrome.libraryPage = page } label: {
                        let title = page == .online && OnlineAssets.providers.count == 1 ? OnlineAssets.providers.first?.name : nil
                        Label(title ?? page.rawValue, systemImage: page.symbol)
                            .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                            .foregroundStyle(chosen ? colors.onAccent : .primary)
                            .padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading).frame(height: 30)
                            .background(chosen ? colors.accent : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 16)
            .frame(width: 158)
            .background(Color.primary.opacity(0.035))

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(chrome.libraryPage.hint).font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if chrome.libraryPage != .linked {
                        StudioSearchField(prompt: "Search", label: "Search the Library", text: $search).frame(width: 200)
                    }
                }
                if chrome.libraryPage == .online {
                    OnlineAssetsPage(editor: editorState, chrome: chrome, search: search)
                } else if chrome.libraryPage == .assets {
                    AssetsPage(editor: editorState, chrome: chrome, search: search)
                } else {
                    ScrollView {
                        Group {
                            switch chrome.libraryPage {
                            case .linked: LibraryBrowserView(editor: editorState)
                            case .assets, .online: EmptyView()
                            case .props: propsGrid
                            case .materials: materialsGrid
                            case .studios: studiosGrid
                            case .examples: examplesGalleryGrid
                            }
                        }
                        .padding(2)
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 860, height: 600)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.assetLibrary")
    }

    private var propsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], spacing: 14) {
            assetCard(title: "Beveled Crate", subtitle: "A box with softly rounded edges that you can still adjust", icon: "shippingbox.fill", picture: { .cube() }) { editor in
                spawnBeveledCrate(in: editor)
            }
            assetCard(title: "Lathe Chalice", subtitle: "A smooth cup, made by turning an outline around its middle", icon: "wineglass.fill") { editor in
                editor.addDefaultLatheVase()
            }
            assetCard(title: "Curved Pipe", subtitle: "A round pipe that follows a curve", icon: "scribble.variable") { editor in
                editor.addDefaultCurveSweep()
            }
            assetCard(title: "Sculpt Stone", subtitle: "A round stone, ready to sculpt", icon: "circle.hexagongrid.fill", picture: { .uvSphere(segments: 24, rings: 16) }) { editor in
                spawnSculptStone(in: editor)
            }
            assetCard(title: "3D Logo Text", subtitle: "Thick letters with rounded edges", icon: "textformat.size") { editor in
                editor.add3DText(text: "MACPOLY", fontName: "HelveticaNeue-Bold", heightMeters: 0.8, depth: 0.22, bevelSize: 0.02)
            }
            assetCard(title: "Scatter Terrain", subtitle: "Hills with a forest. Change how many trees there are", icon: "sparkles") { editor in
                spawnScatterTerrain(in: editor)
            }
            assetCard(title: "Arm with Two Bones", subtitle: "A simple arm with two bones, ready to bend", icon: "figure.arms.open") { editor in
                spawnRiggedArm(in: editor)
            }
            assetCard(title: "Rounded Box", subtitle: "A box with round edges and corners, like the case of a gadget", icon: "cube.fill", picture: { try ParametricMeshGenerators.roundedBox() }) { editor in
                editor.addRoundedBox()
            }
            assetCard(title: "Mechanical Gear", subtitle: "A gear wheel with 16 teeth and a hole in the middle", icon: "gearshape.fill", picture: { try ParametricMeshGenerators.mechanicalGear() }) { editor in
                editor.addMechanicalGear()
            }
            assetCard(title: "Helix Spring", subtitle: "A coiled metal spring", icon: "tornado", picture: { try ParametricMeshGenerators.helixSpring() }) { editor in
                editor.addHelixSpring()
            }
            assetCard(title: "Fluted Column", subtitle: "A classical column with grooves, a base and a top", icon: "building.columns.fill", picture: { try ArchitecturalGenerators.flutedColumn() }) { editor in
                editor.addFlutedColumn()
            }
            assetCard(title: "Spiral Staircase", subtitle: "Stairs that wind around a pole, with a handrail", icon: "stairs", picture: { try ArchitecturalGenerators.spiralStaircase() }) { editor in
                editor.addSpiralStaircase()
            }
            assetCard(title: "Procedural Tree", subtitle: "A tree with a branching trunk and green leaves", icon: "tree.fill", picture: { try ArchitecturalGenerators.proceduralTree(seed: 421) }) { editor in
                editor.addProceduralTree()
            }
            assetCard(title: "Alpine Terrain", subtitle: "Mountains with meadows, rock and snow", icon: "mountain.2.fill", picture: { try TerrainGenerator.generate(style: .alpinePeaks, seed: 421) }) { editor in
                editor.addProceduralTerrain(style: .alpinePeaks)
            }
            assetCard(title: "Robot with Bones", subtitle: "A waving robot with 15 joints that you can pose", icon: "figure.wave") { editor in
                editor.addArticulatedCharacter(pose: .heroWave)
            }
            generator("Concert Grand Piano", "A grand piano with an open lid, golden inside", "pianokeys", name: "ConcertGrandPiano") { try AcousticInstrumentGenerators.concertGrandPiano() }
            assetCard(title: "Luxury Chess Set", subtitle: "A marble board with all 32 chess pieces in the middle of a game", icon: "checkerboard.rectangle") { editor in
                if let (cmd, _) = try? ChessSetBuilder.makeAtomicCommand(for: editor.snapshot, style: .luxuryGoldObsidian, midGamePose: true) {
                    _ = editor.commit(cmd)
                }
            }
            generator("Brilliant Diamond", "A sparkling cut diamond", "diamond.fill", name: "BrilliantDiamond") { try PrecisionStructuralGenerators.facetedGemstone(cut: .brilliant, radius: 0.45, restOnY0: true) }
            generator("Gothic Archway", "A pointed stone arch, as in an old church", "door.french.open", name: "GothicArch") { try PrecisionStructuralGenerators.archway(style: .gothic) }
            generator("Crystal Geodesic Dome", "A glass dome made of triangles", "globe", name: "GeodesicDome") { try PrecisionStructuralGenerators.geodesicDome(radius: 1.1, subdivisions: 2, hemisphere: true) }
            generator("Venetian Bridge", "An arched stone footbridge over a canal", "bridge", name: "VenetianBridge") { try ArchitecturalBridgeGenerator.archedBridge() }
            generator("Mid-Century Chair", "A 1950s armchair with walnut legs and soft cushions", "chair.lounge.fill", name: "MidCenturyChair") { try ProductDesignGenerators.midCenturyChair() }
            generator("Brass Pendant Lamp", "A hanging brass lamp with a warm bulb", "lamp.ceiling.fill", name: "BrassPendant") { try ProductDesignGenerators.pendantLamp() }
            generator("Coastal Lighthouse", "A striped lighthouse with a glowing lamp on top", "light.beacon.max.fill", name: "CoastalLighthouse") { try CoastalLighthouseGenerator.lighthouseTower() }
            generator("Courtyard Fountain", "A marble fountain with several bowls and running water", "drop.circle.fill", name: "TieredFountain") { try BotanicalConservatoryGenerators.tieredFountain() }
            generator("Botanical Urn Planter", "A classical stone urn filled with soil for plants", "leaf.circle.fill", name: "OrnatePlanter") { try BotanicalConservatoryGenerators.ornatePlanter() }
            generator("Curved Pagoda Roof", "A Japanese roof with corners that curve upward", "house.lodge.fill", name: "PagodaRoof") { try JapaneseArchitectureGenerators.pagodaRoof() }
            generator("Shinto Torii Gate", "A red Japanese shrine gate on stone feet", "archway", name: "ToriiGate") { try JapaneseArchitectureGenerators.toriiGate() }
            generator("Teapot", "A round teapot with a curved spout and a lid", "cup.and.saucer.fill", name: "CeramicTeapot") { try SculpturalAtelierGenerators.ceramicTeapot() }
            generator("Candle", "A thick candle with melted wax and a glowing flame", "flame.fill", name: "PillarCandle") { try SculpturalAtelierGenerators.pillarCandle() }
            generator("Sports Car", "A low, fast sports car with bright lights and a rear wing", "car.side.fill", name: "ConceptSupercar") { try AutomotiveDesignGenerators.conceptSupercar() }
            generator("Car Wheel", "A car wheel with metal spokes, a tire and a brake", "circle.circle.fill", name: "AlloyWheel") { try AutomotiveDesignGenerators.alloyWheel() }
            generator("Castle Keep Tower", "A round castle tower with battlements and a pointed roof", "building.2.fill", name: "CastleTower") { try MedievalArchitectureGenerators.castleTower() }
            generator("Battlement Wall", "A stone castle wall with battlements", "rectangle.split.3x1.fill", name: "BattlementWall") { try MedievalArchitectureGenerators.battlementWall() }
            generator("Rangefinder Camera", "A classic film camera with dials and a viewfinder", "camera.fill", name: "RangefinderCamera") { try OpticalEquipmentGenerators.vintageCamera() }
            generator("Prime Cinema Lens", "A camera lens with rings and shimmering front glass", "camera.aperture", name: "PrimeCinemaLens") { try OpticalEquipmentGenerators.cameraLens() }
            generator("Concert Violin", "A violin with a carved scroll and four strings", "music.note", name: "StradivariusViolin") { try StringInstrumentGenerators.classicalViolin() }
            generator("Violin Bow", "A wooden violin bow with horsehair", "line.diagonal", name: "ViolinBow") { try StringInstrumentGenerators.violinBow() }
            generator("Luxury Sailing Yacht", "A sailing yacht with a tall mast and full sails", "sailboat.fill", name: "SailingYacht") { try MaritimeVesselGenerators.sailingYacht() }
            generator("Timber Harbor Pier", "A wooden pier on posts, with iron bollards for the ropes", "ferry.fill", name: "HarborPier") { try MaritimeVesselGenerators.harborPier() }
            generator("Art-Deco Skyscraper", "A 1930s stone skyscraper that narrows in steps to a spire", "building.columns.fill", name: "ArtDecoTower") { try ArtDecoMetropolisGenerators.artDecoSkyscraper() }
            generator("Chrome Retro Rocket", "A shiny 1930s rocket with three fins and round windows", "airplane.departure", name: "RetroRocket") { try ArtDecoMetropolisGenerators.retroRocketShip() }
            generator("Express Steam Engine", "A steam locomotive with brass bands, big wheels and a headlamp", "tram.fill", name: "SteamLocomotive") { try RailwayHeritageGenerators.steamLocomotive() }
            generator("Alpine Stone Viaduct", "A stone railway bridge with many arches and tracks", "bridge", name: "StoneViaduct") { try RailwayHeritageGenerators.stoneViaduct() }
            generator("Monumental Pyramid", "A stepped stone pyramid with a stairway and a golden top", "triangle.fill", name: "GreatPyramid") { try AncientMonumentGenerators.steppedPyramid() }
            generator("Granite Obelisk", "A tall stone obelisk with a golden tip", "building.columns", name: "AncientObelisk") { try AncientMonumentGenerators.ancientObelisk() }
            generator("Montgolfier Balloon", "A hot-air balloon with a wicker basket and a flame", "balloon.fill", name: "HotAirBalloon") { try SteampunkAviationGenerators.hotAirBalloon() }
            generator("Crystal Chandelier", "A golden chandelier with candles and crystal drops", "lightbulb.max.fill", name: "CrystalChandelier") { try SteampunkAviationGenerators.ornateChandelier() }
            generator("Grand Bookshelf", "A carved walnut bookcase full of leather books, with a brass ladder", "books.vertical.fill", name: "GrandBookshelf") { try PalaceAtelierGenerators.grandBookshelf() }
            generator("Marble Fireplace", "A carved marble fireplace with a burning fire", "fireplace.fill", name: "OrnateFireplace") { try PalaceAtelierGenerators.ornateFireplace() }
            generator("Deep-Sea Submersible", "A small round submarine with a big window, claw arms and floodlights", "ferry.fill", name: "DeepSeaSubmersible") { try DeepSeaExplorationGenerators.bathysphereSubmersible() }
            generator("Bioluminescent Reef", "Branching coral and glowing sea anemones", "water.waves", name: "CoralReefCluster") { try DeepSeaExplorationGenerators.coralReefCluster() }
            generator("Damascus Katana", "A curved Japanese sword on a lacquered stand", "wand.and.rays", name: "DamascusKatana") { try MasterCraftGenerators.katanaSword() }
            generator("Antique Brass Globe", "An old globe on a wooden tripod with a brass ring", "globe.americas.fill", name: "AntiqueGlobe") { try MasterCraftGenerators.antiqueGlobe() }
            generator("Orbital Satellite", "A golden satellite with a dish and solar wings", "antenna.radiowaves.left.and.right", name: "OrbitalSatellite") { try OrbitalAerospaceGenerators.orbitalSatellite() }
            generator("Lunar Rover", "A Moon car with mesh wheels and a dish", "car.2.fill", name: "LunarRover") { try OrbitalAerospaceGenerators.lunarRover() }
            generator("Gothic Clock Tower", "A tall clock tower like Big Ben, with four lit clock faces", "clock.fill", name: "GrandClockTower") { try VictorianHeritageGenerators.clockTower() }
            generator("Heritage Streetcar", "A 1920s electric tram with a warmly lit cabin", "tram.fill", name: "VintageStreetcar") { try VictorianHeritageGenerators.vintageStreetcar() }
            generator("Vintage Biplane", "A 1920s airplane with two pairs of wings and a propeller", "airplane", name: "VintageBiplane") { try GoldenAgeAtelierGenerators.vintageBiplane() }
            generator("Tiffany Stained Lamp", "A bronze table lamp with a stained-glass shade", "lamp.table.fill", name: "TiffanyLamp") { try GoldenAgeAtelierGenerators.tiffanyLamp() }
            generator("Concert Grand Harp", "A golden harp with 24 strings", "music.quarternote.3", name: "ConcertGrandHarp") { try SymphonyAtelierGenerators.concertHarp() }
            generator("Observatory Dome", "An observatory with an open copper dome and a telescope", "sparkles", name: "ObservatoryDome") { try SymphonyAtelierGenerators.observatoryDome() }
            generator("Steampunk Airship", "An airship with brass struts, a cabin and two propellers", "wind", name: "SteampunkAirship") { try MaritimeFantasyGenerators.steampunkAirship() }
            generator("Treasure Galleon", "An old three-masted sailing ship with a golden stern", "sailboat.fill", name: "TreasureGalleon") { try MaritimeFantasyGenerators.medievalGalleon() }
            generator("Grand Pipe Organ", "A church organ with 35 pipes and three keyboards", "music.note.house.fill", name: "GrandPipeOrgan") { try CathedralHeritageGenerators.grandPipeOrgan() }
            generator("Gothic Rose Window", "A round church window of stone and colored glass", "sun.max.fill", name: "GothicRoseWindow") { try CathedralHeritageGenerators.gothicRoseWindow() }
            generator("Art-Nouveau Gazebo", "A garden pavilion with curly iron arches and a dome", "building.columns.fill", name: "ArtNouveauGazebo") { try RoyalPavilionGenerators.artNouveauGazebo() }
            generator("Imperial Moon Bridge", "A high-arched Japanese wooden bridge with red railings", "bridge", name: "ImperialMoonBridge") { try RoyalPavilionGenerators.japanesePagodaBridge() }
            generator("Mayan Temple Pyramid", "A seven-step pyramid with four stairways and fire bowls", "pyramid.fill", name: "MayanTemplePyramid") { try AncientCivilizationsGenerators.mayanTemplePyramid() }
            generator("Brass Gramophone", "An old record player with a big brass horn", "hifispeaker.fill", name: "VintageGramophone") { try AncientCivilizationsGenerators.vintageGramophone() }
            generator("Jukebox", "A 1940s jukebox with glowing tubes and chrome", "music.note.tv.fill", name: "WurlitzerJukebox") { try JazzAgeAtelierGenerators.vintageJukebox() }
            generator("Espresso Machine", "A shiny 1950s coffee machine with two levers", "cup.and.saucer.fill", name: "ItalianEspressoMachine") { try JazzAgeAtelierGenerators.classicEspressoMachine() }
            generator("Cyber Hover-Bike", "A futuristic motorcycle that floats on glowing thrusters", "bolt.car.fill", name: "CyberHoverBike") { try CyberpunkMetropolisGenerators.hoverBike() }
            generator("Neo-Tokyo Kiosk", "A ramen stall with neon signs and chrome stools", "storefront.fill", name: "NeoTokyoKiosk") { try CyberpunkMetropolisGenerators.cyberKiosk() }
            generator("Mars Habitat Dome", "A round house for Mars, with an airlock and a dish", "globe.americas.fill", name: "MarsHabitatDome") { try MarsFrontierGenerators.marsHabitatDome() }
            generator("Exo-Mech Walker", "An armored two-legged walking robot", "figure.walk.motion", name: "ExoMechWalker") { try MarsFrontierGenerators.mechWalker() }
            generator("Viking Longship", "A Viking ship with a dragon head, shields, oars and a striped sail", "ferry.fill", name: "VikingLongship") { try NordicFantasyGenerators.vikingLongship() }
            generator("Nordic Mead Hall", "A tall wooden Viking hall with dragon heads on the roof", "house.lodge.fill", name: "NordicMeadHall") { try NordicFantasyGenerators.nordicMeadHall() }
            generator("Celestial Astrolabe", "Brass rings around a sun and a planet", "globe.desk.fill", name: "CelestialAstrolabe") { try MythicRelicGenerators.celestialAstrolabe() }
            generator("Parisian Carousel", "A carousel with eight horses and many light bulbs", "sparkles", name: "ParisianCarousel") { try MythicRelicGenerators.victorianCarousel() }
            generator("Santorini Villa", "A white Greek house with a blue dome and a bell", "building.columns.fill", name: "SantoriniVilla") { try MediterraneanHeritageGenerators.mediterraneanVilla() }
            generator("Baroque Carriage", "A golden royal carriage with lanterns", "crown.fill", name: "BaroqueCarriage") { try MediterraneanHeritageGenerators.baroqueCarriage() }
            generator("Atlantis Temple", "A round Greek temple with ten columns and a trident on its altar", "building.columns", name: "AtlantisTemple") { try AtlantisSanctuaryGenerators.atlantisTridentTemple() }
            generator("Guardian Dragon", "A statue of a winged dragon on a stone base", "flame.fill", name: "GuardianDragon") { try AtlantisSanctuaryGenerators.guardianDragonStatue() }
            generator("Café Racer Moto", "A 1950s motorcycle with chrome and spoked wheels", "bicycle", name: "VintageMotorcycle") { try GoldenAgeTransportGenerators.vintageMotorcycle() }
            generator("Swiss Chalet", "A wooden mountain house with a balcony and snow on the roof", "house.fill", name: "SwissChalet") { try GoldenAgeTransportGenerators.swissChalet() }
            generator("Taj Mahal Pavilion", "The white marble Taj Mahal with its dome and four towers", "building.columns.circle.fill", name: "TajMahalPavilion") { try GrandWondersGenerators.tajMahalPavilion() }
            generator("Suspension Bridge", "A big bridge hanging from two towers", "road.lanes", name: "SuspensionBridge") { try GrandWondersGenerators.suspensionBridge() }
            generator("Imperial Gate", "A Chinese gate with three roofs and silk lanterns", "archway.fill", name: "ImperialGate") { try GrandWondersGenerators.imperialLanternGate() }
            generator("Royal Crown Jewel", "A golden crown on a velvet cushion", "crown.fill", name: "RoyalCrown") { try GrandWondersGenerators.royalCrownJewel() }
            generator("Dutch Windmill", "A tall Dutch windmill with a wooden gallery and four sails", "wind.circle.fill", name: "DutchWindmill") { try MonumentalEngineeringGenerators.dutchWindmill() }
            generator("Crystal Fountain", "A stone fountain with crystal bowls and arcs of water", "drop.halffull", name: "CrystalFountain") { try MonumentalEngineeringGenerators.crystalFountain() }
            generator("Dutch Tulip Bed", "Rows of blooming tulips with green leaves", "camera.macro", name: "TulipFlowerBed") { try PastoralWondersGenerators.tulipFlowerBed() }
            generator("Roman Aqueduct", "A Roman stone water bridge with two rows of arches", "bridge", name: "RomanAqueduct") { try PastoralWondersGenerators.romanAqueduct() }
            generator("Cyber Monorail", "A futuristic train on a raised rail with neon lights", "tram.fill", name: "CyberMonorail") { try CyberMetropolisGenerators.cyberMonorailTrain() }
            generator("Holo Billboard Tower", "A steel tower with glowing neon screens", "antenna.radiowaves.left.and.right", name: "HoloBillboardTower") { try CyberMetropolisGenerators.holoBillboardTower() }
            generator("Venetian Palazzo", "The front of a Venetian palace, with arches and a marble balcony", "building.columns.fill", name: "VenetianPalazzo") { try VenetianHeritageGenerators.venetianPalazzoFacade() }
            generator("San Marco Campanile", "The brick bell tower of Venice, with a pointed copper roof", "bell.fill", name: "BellCampanile") { try VenetianHeritageGenerators.grandBellCampanile() }
            generator("Parisian Eiffel Tower", "The Eiffel Tower, with iron arches and a light on top", "building.2.crop.circle.fill", name: "EiffelIronTower") { try MythicLandmarkGenerators.eiffelIronTower() }
            generator("Astral Portal Gate", "A carved stone ring with a glowing, swirling portal", "circle.dashed.inset.filled", name: "AstralPortal") { try MythicLandmarkGenerators.crystalAstralPortal() }
            generator("Inca Sun Temple", "A curved Inca temple with terraces and a golden sun disc", "sun.max.circle.fill", name: "IncaSunTemple") { try AndeanSanctuaryGenerators.incaSunTemple() }
            generator("Andean Rope Bridge", "A woven rope bridge between two stone towers", "bridge", name: "SuspensionRopeBridge") { try AndeanSanctuaryGenerators.suspensionRopeBridge() }
            generator("Petra Treasury", "The temple of Petra, carved from red rock", "building.columns.fill", name: "PetraTreasury") { try DesertWondersGenerators.petraTreasuryFacade() }
            generator("Silk-Road Tent", "A desert tent with colorful cloth, wooden poles and a lantern", "tent.fill", name: "DesertCaravanTent") { try DesertWondersGenerators.desertCaravanTent() }
            generator("Kyoto Teahouse", "A Japanese teahouse with a wooden deck and glowing paper doors", "house.lodge.fill", name: "JapaneseTeaHouse") { try JapaneseGardenGenerators.japaneseTeaHouse() }
            generator("Sakura Cherry Tree", "A Japanese cherry tree with pink blossoms", "tree.fill", name: "SakuraCherryTree") { try JapaneseGardenGenerators.sakuraCherryTree() }
        }
    }

    private var materialsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 14) {
            ForEach(StudioMaterialPreset.allCases.filter { matches($0.rawValue) }) { preset in
                let apply: @MainActor (DocumentEditorState) -> Void = { $0.applyMaterialPreset(preset) }
                StudioMaterialTile(preset: preset, height: 88) { use(apply) }
                    .accessibilityHidden(true)
                    .overlay { drag(preset.rawValue, "material.\(preset.rawValue)", .builtIn(apply), apply) }
            }
            let nodes = [("Marble Nodes", "marble"), ("Voronoi Nodes", "voronoi"), ("Wood Nodes", "wood"),
                         ("Brushed Metal Nodes", "brushedMetal"), ("Checker Nodes", "checker")].filter { matches($0.0) }
            ForEach(nodes.indices, id: \.self) { index in
                let item = nodes[index]
                let apply: @MainActor (DocumentEditorState) -> Void = { $0.applyShaderNodePreset(item.1) }
                StudioSymbolTile(title: item.0, symbol: "point.3.connected.trianglepath.dotted", height: 88,
                                 help: "A material built from nodes that you can change in the node editor") { use(apply) }
                    .accessibilityHidden(true)
                    .overlay { drag(item.0, "", .nodes(apply), apply) }
            }
        }
    }

    @State private var portraitHead: ObjectID?
    @State private var portraitLeft: ObjectID?
    @State private var portraitRight: ObjectID?
    @State private var portraitView: PortraitView = .threeQuarter
    @State private var portraitRim = true
    @State private var muteLights = false

    @ViewBuilder private var portraitControls: some View {
        let snapshot = editorState.snapshot
        let objects = snapshot.objectOrder.compactMap { snapshot.objects[$0] }
        let mesh = objects.filter { $0.kind.meshData != nil }
        VStack(alignment: .leading, spacing: 8) {
            StudioCaption("Portrait Studio")
            Text("Choose a head mesh and two iris centers. The new camera sets the picture to 1600 × 2000.")
                .font(.caption).foregroundStyle(.secondary)
            portraitTarget("Head", $portraitHead, mesh)
            portraitTarget("Left eye", $portraitLeft, objects)
            portraitTarget("Right eye", $portraitRight, objects)
            Picker("View", selection: $portraitView) {
                ForEach(PortraitView.allCases, id: \.self) { view in Text(view.title).tag(view) }
            }
            Picker("Lighting", selection: $portraitRim) {
                Text("Neutral").tag(false)
                Text("Rim-lit").tag(true)
            }
            Toggle("Exclude other lights from renders", isOn: $muteLights)
            Text(PortraitStagePlan.lensNote).font(.caption).foregroundStyle(.secondary)
            Button("Set Up Portrait Studio") {
                guard let head = portraitHead, let left = portraitLeft, let right = portraitRight else { return }
                if editorState.applyPortraitStage(subject: head, leftEye: left, rightEye: right, view: portraitView,
                                                  rimLit: portraitRim, muteOtherLights: muteLights) { close() }
            }.disabled(portraitHead == nil || portraitLeft == nil || portraitRight == nil || portraitLeft == portraitRight
                       || portraitHead == portraitLeft || portraitHead == portraitRight)
        }
        .onAppear {
            if portraitHead == nil {
                portraitHead = mesh.first { $0.id == editorState.selection.activeObjectID }?.id
                    ?? mesh.first { $0.name.localizedCaseInsensitiveCompare("Head") == .orderedSame }?.id
                    ?? (mesh.count == 1 ? mesh.first?.id : nil)
            }
            if portraitLeft == nil { portraitLeft = objects.first { $0.name == "Left iris" }?.id }
            if portraitRight == nil { portraitRight = objects.first { $0.name == "Right iris" }?.id }
        }
    }

    private func portraitTarget(_ title: String, _ choice: Binding<ObjectID?>, _ objects: [SceneObject]) -> some View {
        Picker(title, selection: choice) {
            Text("Choose an object").tag(nil as ObjectID?)
            ForEach(objects) { obj in Text(obj.name).tag(Optional(obj.id)) }
        }
    }

    private var studiosGrid: some View {
        VStack(alignment: .leading, spacing: 18) {
            if matches("Portrait Studio", "Head, eyes, camera, focus, neutral and rim lighting") { portraitControls }
            VStack(alignment: .leading, spacing: 4) {
                StudioCaption("Complete Sets")
                stage("Bright Product", "White backdrop, three soft lights and a camera", "camera.metering.center.weighted", .brightProduct)
                stage("Dark Dramatic", "Charcoal backdrop, warm key light and a cool edge", "sparkles.tv", .darkDramatic)
                stage("Warm Gallery", "Stone backdrop and golden museum light", "photo.artframe", .warmGallery)
            }
            VStack(alignment: .leading, spacing: 8) {
                StudioCaption("Skies")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 14) {
                    let skies = LightingPanel.skies.filter { matches($0.title) }
                    ForEach(skies.indices, id: \.self) { index in
                        let sky = skies[index]
                        StudioTile(title: sky.title, key: "sky.\(sky.preset.rawValue)", symbol: "sun.horizon", height: 84, fills: true,
                                   chosen: editorState.snapshot.environment.preset == sky.preset) { .sky(sky.preset) } action: {
                            var env = editorState.snapshot.environment
                            env.choose(sky.preset)
                            _ = editorState.commit(editorState.snapshot.settingEnvironment(env))
                            close()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func stage(_ title: String, _ detail: String, _ symbol: String, _ style: StudioStageStyle) -> some View {
        if matches(title, detail) {
            StudioActionRow(title: title, detail: detail, symbol: symbol) {
                editorState.applyAutoStudioStage(style: style)
                close()
            }
        }
    }

    // MARK: - Examples

    private struct ExampleGalleryEntry: Identifiable {
        let id: String
        let title: String
        let detail: String
        let packageURL: URL
        let previewURL: URL?
    }

    /// The bundled scenes do not change while the app runs, so searching never rescans the folder.
    private static let installedExamples = discoverExamples()

    private static func discoverExamples() -> [ExampleGalleryEntry] {
        let fm = FileManager.default
        var candidateDirs: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidateDirs.append(resURL.appendingPathComponent("Examples", isDirectory: true))
        }
        candidateDirs.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Examples", isDirectory: true))

        var seen = Set<String>()
        var results: [ExampleGalleryEntry] = []
        for dir in candidateDirs where fm.fileExists(atPath: dir.path) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for url in items where url.pathExtension == "macpoly" {
                let stem = url.deletingPathExtension().lastPathComponent
                guard seen.insert(stem).inserted else { continue }
                // The app has small copies. The repository has the full pictures.
                let preview = ["jpg", "png"].map { dir.appendingPathComponent("\(stem).\($0)") }.first { fm.fileExists(atPath: $0.path) }
                let meta = ExampleDescriptions.entry(for: stem)
                results.append(ExampleGalleryEntry(id: stem, title: meta.title, detail: meta.detail, packageURL: url, previewURL: preview))
            }
        }
        let preferredOrder = [
            "LeafKnight", "CrystalDungeonKit", "RuneArmory", "MossGolem", "CanyonBuggy", "TurtleReef", "SkyWhale", "EmberDragon", "MoonlitDuel", "Hummingbird", "LanternExplorer", "PirateCoveGameSet", "VillageGameSet", "GoldenHourStreet", "SnowFox", "RainyLibrary", "BlacksmithForge", "SlowMorning", "PerfumeBottle", "MarbleRun",
            "BoraBoraCoralAtollBungalows", "NeuschwansteinWinterFairytale", "KyotoSakuraTeahouseKoiBridge", "PetraRoseCityTreasuryCanyon", "MachuPicchuAndeanCondorTemple", "VenetianCarnivalGondolaPiazza", "CyberRainStormSkyline", "DutchWindmillTulipCanals", "TajMahalAlpenglowPalace", "SwissAlpineChaletMotorcycle", "AtlantisBioluminescentTemple", "SantoriniSunsetVilla", "EmeraldForestVikingFjord", "RedPlanetColonyOutpost", "NeoTokyoCyberAlley", "GatsbyJazzLounge", "AlhambraZelligeCourtyard", "NotreDamePipeOrgan", "ArcticAirshipGalleon", "VictorianClocktowerFog", "LunarCraterOutpost", "SamuraiDojoArmory", "DeepSeaBathysphere", "VersaillesCrystalBallroom", "CappadociaSunriseBalloons", "SaharaOasisTwilight", "AlpineExpressViaduct", "ArtDecoStarportNoir", "MediterraneanSailingSunset", "StradivariusLuthierAtelier", "HighlandCastleKeep", "HypercarStudioReveal", "JadeTeaCeremony", "KyotoAutumnTemple", "BotanicalConservatory", "CoastalLighthouseStorm", "ConcertGrandPiano", "GrandChessAtelier", "MidCenturyLounge", "VenetianCanalBridge", "MistyLanternGarden", "CinematicWatchMacro", "SciFiSpacecraft", 
            "LowPolyIsland", "AlpineLandscape", "ArticulatedRobot", "SculptedVaseStudio",
            "PhysicsDominoDrop", "Windmill", "StarterProp"
        ]
        return results.sorted { a, b in
            let ia = preferredOrder.firstIndex(of: a.id) ?? 999
            let ib = preferredOrder.firstIndex(of: b.id) ?? 999
            return ia != ib ? ia < ib : a.title < b.title
        }
    }

    private var examplesGalleryGrid: some View {
        let entries = Self.installedExamples.filter { matches($0.title, $0.detail) }
        return Group {
            if entries.isEmpty {
                Text(search.isEmpty ? "No example projects are installed." : "No example matches “\(search)”.")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 16) {
                    ForEach(entries) { entry in
                        ExampleCard(title: entry.title, detail: entry.detail, picture: entry.previewURL) {
                            NSDocumentController.shared.openDocument(withContentsOf: entry.packageURL, display: true) { _, _, _ in }
                            close()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Cards

    @ViewBuilder
    private func generator(_ title: String, _ subtitle: String, _ icon: String, name: String,
                           make: @escaping @Sendable () throws -> MeshHandle) -> some View {
        if matches(title, subtitle) {
            let add: @MainActor (DocumentEditorState) -> Void = { spawnMeshAsset(in: $0, name: name, build: make) }
            StudioTile(title: title, key: "mesh.\(name)", symbol: icon, height: 92, help: subtitle) { .scene { .model(name, mesh: try make()) } } action: { use(title, add) }
                .accessibilityHidden(true)
                .overlay { model(title, "mesh.\(name)", add) }
        }
    }

    @ViewBuilder
    private func assetCard(title: String, subtitle: String, icon: String, picture: (@Sendable () throws -> MeshHandle)? = nil,
                           add: @escaping @MainActor (DocumentEditorState) -> Void) -> some View {
        if matches(title, subtitle) {
            StudioTile(title: title, key: "mesh.\(title)", symbol: icon, height: 92, help: subtitle) {
                if let picture {
                    let name = title.filter { $0 != " " }
                    return ModelLooks.covers(name) ? .scene { .model(name, mesh: try picture()) } : .mesh(picture)
                }
                // Models made of several objects are drawn from what their card adds.
                let scratch = DocumentEditorState(initialSnapshot: .makeEmpty(name: title))
                add(scratch)
                var scene = scratch.snapshot
                scene.dressModels()
                return .scene { [scene] in scene }
            } action: { use(title, add) }
            .accessibilityHidden(true)
            .overlay { model(title, "mesh.\(title)", add) }
        }
    }

    private func use(_ add: @MainActor (DocumentEditorState) -> Void) {
        add(editorState)
        close()
    }

    /// A model comes in the same way whether it is clicked or dragged: dressed, standing on something, in one undo step.
    private func use(_ title: String, _ add: @escaping @MainActor (DocumentEditorState) -> Void) {
        editorState.add(LibraryItem(title: title, kind: .object, origin: .builtIn(add)))
        close()
    }

    private func model(_ title: String, _ key: String, _ add: @escaping @MainActor (DocumentEditorState) -> Void) -> some View {
        AssetDragSource(item: LibraryItem(title: title, kind: .object, origin: .builtIn(add)),
                        picture: { StudioThumbnails.shared.picture(key) }, editor: editorState, chrome: chrome) { use(title, add) }
    }

    /// Lets a card be dragged onto the canvas. A click does what the card always did.
    private func drag(_ title: String, _ key: String, _ origin: LibraryItem.Origin,
                      _ add: @escaping @MainActor (DocumentEditorState) -> Void) -> some View {
        AssetDragSource(item: LibraryItem(title: title, kind: .material, origin: origin),
                        picture: { StudioThumbnails.shared.picture(key) }, editor: editorState, chrome: chrome) { use(add) }
    }

    // MARK: - Prop Spawners

    private func spawnMeshAsset(in editorState: DocumentEditorState, name: String, build: () throws -> MeshHandle) {
        if let mesh = try? build() {
            let obj = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: editorState.snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [nil, nil, nil]))
            )
            _ = editorState.commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        }
    }

    private func spawnBeveledCrate(in editorState: DocumentEditorState) {
        let meshID = MeshID()
        let objID = ObjectID()
        let mesh = MeshHandle.cube(id: meshID, size: SIMD3<Double>(2, 2, 2))
        let bevelMod = ModifierSpec(name: "Crate Bevel", kind: .bevel(width: 0.08, segments: 2, filter: .all, angleDegrees: 30))
        let obj = SceneObject(
            id: objID,
            name: "BeveledCrate",
            collectionID: editorState.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, 1, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil], modifiers: [bevelMod]))
        )
        _ = editorState.commit(.addObject(object: obj, mesh: mesh, meshName: "BeveledCrateMesh"))
    }

    private func spawnSculptStone(in editorState: DocumentEditorState) {
        let meshID = MeshID()
        let objID = ObjectID()
        let rawSphere = MeshHandle.uvSphere(id: meshID, radius: 1.0, segments: 24, rings: 16)
        let triMesh: MeshHandle
        if case .success(let res) = rawSphere.commitTriangulate() {
            triMesh = res.mesh
        } else {
            triMesh = rawSphere
        }
        let obj = SceneObject(
            id: objID,
            name: "SculptStone",
            collectionID: editorState.snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, 1, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil]))
        )
        _ = editorState.commit(.addObject(object: obj, mesh: triMesh, meshName: "SculptStoneMesh"))
    }

    private func spawnScatterTerrain(in editorState: DocumentEditorState) {
        let meshID = MeshID()
        let objID = ObjectID()
        let mesh = MeshHandle.plane(id: meshID, width: 6.0, depth: 6.0, segX: 8, segZ: 8)
        let scatterGraph = GeometryNodeGraph.makeForestPreset(seed: 421, count: 256)
        let obj = SceneObject(
            id: objID,
            name: "ScatterTerrain",
            collectionID: editorState.snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil], geometryGraph: scatterGraph))
        )
        _ = editorState.commit(.addObject(object: obj, mesh: mesh, meshName: "ScatterTerrainMesh"))
    }

    private func spawnRiggedArm(in editorState: DocumentEditorState) {
        let skel = SkeletonResource.makeTwoBoneRig(name: "ArmRig", origin: .zero, upperLength: 1.0, lowerLength: 1.0)
        _ = editorState.commit(.createSkeleton(skeleton: skel))
        let meshID = MeshID()
        let objID = ObjectID()
        let cyl = MeshHandle.cylinder(id: meshID, radius: 0.22, height: 2.0, segments: 16, capEnds: true)
        let worldTransform = Transform(translation: SIMD3<Double>(0, 1.0, 0))
        let binding = MeshSkinBinding.computeAutomaticWeights(
            mesh: cyl,
            meshWorldMatrix: worldTransform.matrix,
            skeleton: skel,
            useDualQuaternion: true
        )
        let obj = SceneObject(
            id: objID,
            name: "RiggedArm",
            collectionID: editorState.snapshot.rootCollectionID,
            transform: worldTransform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [nil], skinBinding: binding))
        )
        _ = editorState.commit(.addObject(object: obj, mesh: cyl, meshName: "RiggedArmMesh"))
    }
}

private struct ExampleCard: View {
    let title: String
    let detail: String
    let picture: URL?
    let open: () -> Void
    @State private var image: NSImage?
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                Color.primary.opacity(0.06)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
                        else { Image(systemName: "cube.transparent").font(.title).foregroundStyle(.tertiary) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(hovering ? 0.35 : 0.08)))
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(detail)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .task(id: picture) {
            guard let picture else { return }
            let small = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(picture as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 520
                ] as CFDictionary)
            }.value
            if let small { image = NSImage(cgImage: small, size: .zero) }
        }
    }
}
