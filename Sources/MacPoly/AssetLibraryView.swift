import SwiftUI
import AppKit
import ImageIO
import simd
import PolyCore
import PolyEvaluation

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
        case props = "Models"
        case materials = "Materials"
        case studios = "Studios"
        case linked = "Linked Files"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .examples: "photo.on.rectangle"
            case .assets: "shippingbox"
            case .props: "cube"
            case .materials: "paintpalette"
            case .studios: "light.panel"
            case .linked: "link"
            }
        }
        var hint: String {
            switch self {
            case .examples: "Finished projects. Click one to open it in a new window."
            case .assets: "Things you made, ready for every project. Click or drag one."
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
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || text.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Library").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 9).padding(.bottom, 10)
                    .accessibilityAddTraits(.isHeader)
                ForEach(LibraryTab.allCases) { page in
                    let chosen = chrome.libraryPage == page
                    Button { chrome.libraryPage = page } label: {
                        Label(page.rawValue, systemImage: page.symbol)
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
                if chrome.libraryPage == .assets { AssetsPage(editor: editorState, chrome: chrome, search: search) } else {
                    ScrollView {
                        Group {
                            switch chrome.libraryPage {
                            case .linked: LibraryBrowserView(editor: editorState)
                            case .assets: EmptyView()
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
            assetCard(title: "Beveled Crate", subtitle: "2m cube + live Bevel stack", icon: "shippingbox.fill", picture: { .cube() }) { editor in
                spawnBeveledCrate(in: editor)
            }
            assetCard(title: "Lathe Chalice", subtitle: "Revolved smooth vessel", icon: "wineglass.fill") { editor in
                editor.addDefaultLatheVase()
            }
            assetCard(title: "Curved Pipe", subtitle: "Parallel-transport 3D sweep", icon: "scribble.variable") { editor in
                editor.addDefaultCurveSweep()
            }
            assetCard(title: "Sculpt Stone", subtitle: "Triangulated sphere base", icon: "circle.hexagongrid.fill", picture: { .uvSphere(segments: 24, rings: 16) }) { editor in
                spawnSculptStone(in: editor)
            }
            assetCard(title: "3D Logo Text", subtitle: "Extruded beveled CoreText", icon: "textformat.size") { editor in
                editor.add3DText(text: "MACPOLY", fontName: "HelveticaNeue-Bold", heightMeters: 0.8, depth: 0.22, bevelSize: 0.02)
            }
            assetCard(title: "Scatter Terrain", subtitle: "Seeded forest with editable density and shared trees", icon: "sparkles") { editor in
                spawnScatterTerrain(in: editor)
            }
            assetCard(title: "2-Bone Rigged Arm", subtitle: "Cylinder + Armature + Auto Weights", icon: "figure.arms.open") { editor in
                spawnRiggedArm(in: editor)
            }
            assetCard(title: "Rounded Box", subtitle: "Manifold filleted hardware enclosure", icon: "cube.fill", picture: { try ParametricMeshGenerators.roundedBox() }) { editor in
                editor.addRoundedBox()
            }
            assetCard(title: "Mechanical Gear", subtitle: "Parametric 16-tooth spur gear + bore", icon: "gearshape.fill", picture: { try ParametricMeshGenerators.mechanicalGear() }) { editor in
                editor.addMechanicalGear()
            }
            assetCard(title: "Helix Spring", subtitle: "Parallel-transport swept 3D coil", icon: "tornado", picture: { try ParametricMeshGenerators.helixSpring() }) { editor in
                editor.addHelixSpring()
            }
            assetCard(title: "Fluted Column", subtitle: "Classical Doric plinth, flutes & capital", icon: "building.columns.fill", picture: { try ArchitecturalGenerators.flutedColumn() }) { editor in
                editor.addFlutedColumn()
            }
            assetCard(title: "Spiral Staircase", subtitle: "Helical treads, column & handrail", icon: "stairs", picture: { try ArchitecturalGenerators.spiralStaircase() }) { editor in
                editor.addSpiralStaircase()
            }
            assetCard(title: "Procedural Tree", subtitle: "Branching bark trunk + foliage crown", icon: "tree.fill", picture: { try ArchitecturalGenerators.proceduralTree(seed: 421) }) { editor in
                editor.addProceduralTree()
            }
            assetCard(title: "Alpine Terrain", subtitle: "3-biome eroded mountain landscape", icon: "mountain.2.fill", picture: { try TerrainGenerator.generate(style: .alpinePeaks, seed: 421) }) { editor in
                editor.addProceduralTerrain(style: .alpinePeaks)
            }
            assetCard(title: "IK Studio Robot", subtitle: "15-joint DQ-skinned figure + 2-Bone IK", icon: "figure.wave") { editor in
                editor.addArticulatedCharacter(pose: .heroWave)
            }
            generator("Concert Grand Piano", "Steinway rim, gold harp, open lid & keys", "pianokeys", name: "ConcertGrandPiano") { try AcousticInstrumentGenerators.concertGrandPiano() }
            assetCard(title: "Luxury Chess Set", subtitle: "8×8 Marble/Obsidian board + 32 Staunton pieces", icon: "checkerboard.rectangle") { editor in
                if let (cmd, _) = try? ChessSetBuilder.makeAtomicCommand(for: editor.snapshot, style: .luxuryGoldObsidian, midGamePose: true) {
                    _ = editor.commit(cmd)
                }
            }
            generator("Brilliant Diamond", "Watertight 57-facet crystal (IOR 2.42)", "diamond.fill", name: "BrilliantDiamond") { try PrecisionStructuralGenerators.facetedGemstone(cut: .brilliant, radius: 0.45, restOnY0: true) }
            generator("Gothic Archway", "Watertight pointed stone architectural arch", "door.french.open", name: "GothicArch") { try PrecisionStructuralGenerators.archway(style: .gothic) }
            generator("Crystal Geodesic Dome", "Thin-walled icosahedral cloche dome", "globe", name: "GeodesicDome") { try PrecisionStructuralGenerators.geodesicDome(radius: 1.1, subdivisions: 2, hemisphere: true) }
            generator("Venetian Bridge", "Arched stone canal footbridge + parapets", "bridge", name: "VenetianBridge") { try ArchitecturalBridgeGenerator.archedBridge() }
            generator("Mid-Century Chair", "Walnut legs, armrests & plush cushions", "chair.lounge.fill", name: "MidCenturyChair") { try ProductDesignGenerators.midCenturyChair() }
            generator("Spun-Brass Pendant", "Designer dome shade + warm Edison bulb", "lamp.ceiling.fill", name: "BrassPendant") { try ProductDesignGenerators.pendantLamp() }
            generator("Coastal Lighthouse", "Striped tower, gallery & glowing Fresnel beacon", "light.beacon.max.fill", name: "CoastalLighthouse") { try CoastalLighthouseGenerator.lighthouseTower() }
            generator("Courtyard Fountain", "Tiered carved marble basin, bowls & water plume", "drop.circle.fill", name: "TieredFountain") { try BotanicalConservatoryGenerators.tieredFountain() }
            generator("Botanical Urn Planter", "Neoclassical rolled-lip urn + soil bed", "leaf.circle.fill", name: "OrnatePlanter") { try BotanicalConservatoryGenerators.ornatePlanter() }
            generator("Curved Pagoda Roof", "Swept upturned Japanese eaves + ridge beam", "house.lodge.fill", name: "PagodaRoof") { try JapaneseArchitectureGenerators.pagodaRoof() }
            generator("Shinto Torii Gate", "Vermilion pillars, curved kasagi lintel & stone bases", "archway", name: "ToriiGate") { try JapaneseArchitectureGenerators.toriiGate() }
            generator("Artisanal Teapot", "Bulbous vessel, S-spout, handle & domed lid", "cup.and.saucer.fill", name: "CeramicTeapot") { try SculpturalAtelierGenerators.ceramicTeapot() }
            generator("Beeswax Candle", "Melted wax cup, wick & glowing flame (SSS ready)", "flame.fill", name: "PillarCandle") { try SculpturalAtelierGenerators.pillarCandle() }
            generator("Concept Hypercar", "Lofted aerodynamic coupe, canopy, LEDs & GT wing", "car.side.fill", name: "ConceptSupercar") { try AutomotiveDesignGenerators.conceptSupercar() }
            generator("Forged Alloy Wheel", "Split-spoke brushed rim, tire & brake caliper", "circle.circle.fill", name: "AlloyWheel") { try AutomotiveDesignGenerators.alloyWheel() }
            generator("Castle Keep Tower", "Crenelated stone turret + conical slate spire", "building.2.fill", name: "CastleTower") { try MedievalArchitectureGenerators.castleTower() }
            generator("Battlement Wall", "Crenelated stone curtain wall + merlons", "rectangle.split.3x1.fill", name: "BattlementWall") { try MedievalArchitectureGenerators.battlementWall() }
            generator("Rangefinder Camera", "Leica-style machined plates, dials & viewfinder", "camera.fill", name: "RangefinderCamera") { try OpticalEquipmentGenerators.vintageCamera() }
            generator("Prime Cinema Lens", "Multi-ring barrel + iridescent coated front glass", "camera.aperture", name: "PrimeCinemaLens") { try OpticalEquipmentGenerators.cameraLens() }
            generator("Concert Violin", "Arched Stradivarius body, scroll, ebony & 4 strings", "music.note", name: "StradivariusViolin") { try StringInstrumentGenerators.classicalViolin() }
            generator("Pernambuco Bow", "Cambered wood stick, frog, winding & horsehair", "line.diagonal", name: "ViolinBow") { try StringInstrumentGenerators.violinBow() }
            generator("Luxury Sailing Yacht", "Sculpted hull, carbon mast & billowing 3D sails", "sailboat.fill", name: "SailingYacht") { try MaritimeVesselGenerators.sailingYacht() }
            generator("Timber Harbor Pier", "Planked dock, pilings & cast-iron bollards", "ferry.fill", name: "HarborPier") { try MaritimeVesselGenerators.harborPier() }
            generator("Art-Deco Skyscraper", "Stepped limestone setbacks, window strips & spire", "building.columns.fill", name: "ArtDecoTower") { try ArtDecoMetropolisGenerators.artDecoSkyscraper() }
            generator("Chrome Retro Rocket", "1930s streamliner fuselage, 3 tail fins & portholes", "airplane.departure", name: "RetroRocket") { try ArtDecoMetropolisGenerators.retroRocketShip() }
            generator("Express Steam Engine", "4-6-0 boiler, brass bands, driving wheels & headlamp", "tram.fill", name: "SteamLocomotive") { try RailwayHeritageGenerators.steamLocomotive() }
            generator("Alpine Stone Viaduct", "Multi-arch masonry railway bridge & steel tracks", "bridge", name: "StoneViaduct") { try RailwayHeritageGenerators.stoneViaduct() }
            generator("Monumental Pyramid", "Terraced limestone courses, stairway & gold capstone", "triangle.fill", name: "GreatPyramid") { try AncientMonumentGenerators.steppedPyramid() }
            generator("Granite Obelisk", "Stepped pedestal, tapered shaft & 24k gold apex", "building.columns", name: "AncientObelisk") { try AncientMonumentGenerators.ancientObelisk() }
            generator("Montgolfier Balloon", "16-gore scalloped silk envelope, wicker basket & flame", "balloon.fill", name: "HotAirBalloon") { try SteampunkAviationGenerators.hotAirBalloon() }
            generator("Crystal Chandelier", "Gilt-brass candle arms, spectral crystal drops & flames", "lightbulb.max.fill", name: "CrystalChandelier") { try SteampunkAviationGenerators.ornateChandelier() }
            generator("Grand Bookshelf", "Carved walnut library case, leather tomes & brass ladder", "books.vertical.fill", name: "GrandBookshelf") { try PalaceAtelierGenerators.grandBookshelf() }
            generator("Marble Fireplace", "Carved Carrara hearth, iron grate & blazing firelight", "fireplace.fill", name: "OrnateFireplace") { try PalaceAtelierGenerators.ornateFireplace() }
            generator("Deep-Sea Submersible", "Pressure hull, acrylic viewport, claw arms & floodlights", "ferry.fill", name: "DeepSeaSubmersible") { try DeepSeaExplorationGenerators.bathysphereSubmersible() }
            generator("Bioluminescent Reef", "Staghorn coral branches & glowing sea-anemone polyps", "water.waves", name: "CoralReefCluster") { try DeepSeaExplorationGenerators.coralReefCluster() }
            generator("Damascus Katana", "Curved shinogi-zukuri blade, gilt tsuba & lacquer stand", "wand.and.rays", name: "DamascusKatana") { try MasterCraftGenerators.katanaSword() }
            generator("Antique Brass Globe", "Turned walnut tripod, brass meridian & 23.5° tilted sphere", "globe.americas.fill", name: "AntiqueGlobe") { try MasterCraftGenerators.antiqueGlobe() }
            generator("Orbital Satellite", "Gold-foil bus, parabolic dish & circuit solar wings", "antenna.radiowaves.left.and.right", name: "OrbitalSatellite") { try OrbitalAerospaceGenerators.orbitalSatellite() }
            generator("Lunar Rover", "Artemis exploration rover, mesh wheels & umbrella dish", "car.2.fill", name: "LunarRover") { try OrbitalAerospaceGenerators.lunarRover() }
            generator("Gothic Clock Tower", "Big Ben spire, 4 illuminated dials & 10:10 bronze hands", "clock.fill", name: "GrandClockTower") { try VictorianHeritageGenerators.clockTower() }
            generator("Heritage Streetcar", "1920s electric cable tram, trolley pole & warm cabin", "tram.fill", name: "VintageStreetcar") { try VictorianHeritageGenerators.vintageStreetcar() }
            generator("Vintage Biplane", "1920s aerobatic biplane, radial engine & propeller", "airplane", name: "VintageBiplane") { try GoldenAgeAtelierGenerators.vintageBiplane() }
            generator("Tiffany Stained Lamp", "Art-Nouveau bronze lily base & leaded stained-glass dome", "lamp.table.fill", name: "TiffanyLamp") { try GoldenAgeAtelierGenerators.tiffanyLamp() }
            generator("Concert Grand Harp", "Gilded fluted pillar, S-curve neck, soundboard & 24 strings", "music.quarternote.3", name: "ConcertGrandHarp") { try SymphonyAtelierGenerators.concertHarp() }
            generator("Observatory Dome", "Neoclassical drum, split copper dome & refracting telescope", "sparkles", name: "ObservatoryDome") { try SymphonyAtelierGenerators.observatoryDome() }
            generator("Steampunk Airship", "Ribbed dirigible hull, brass struts, gondola & twin props", "wind", name: "SteampunkAirship") { try MaritimeFantasyGenerators.steampunkAirship() }
            generator("Treasure Galleon", "3-masted Renaissance ship, billowing sails & gilded stern", "sailboat.fill", name: "TreasureGalleon") { try MaritimeFantasyGenerators.medievalGalleon() }
            generator("Grand Pipe Organ", "35 cathedral pipes, Gothic spire towers & 3-manual console", "music.note.house.fill", name: "GrandPipeOrgan") { try CathedralHeritageGenerators.grandPipeOrgan() }
            generator("Gothic Rose Window", "Molded stone wheel tracery & caustic stained-glass disc", "sun.max.fill", name: "GothicRoseWindow") { try CathedralHeritageGenerators.gothicRoseWindow() }
            generator("Art-Nouveau Gazebo", "Octagonal marble dais, scrolled iron arches & ribbed cupola", "building.columns.fill", name: "ArtNouveauGazebo") { try RoyalPavilionGenerators.artNouveauGazebo() }
            generator("Imperial Moon Bridge", "Arched Taiko-bashi timber deck, vermilion rails & Giboshi caps", "bridge", name: "ImperialMoonBridge") { try RoyalPavilionGenerators.japanesePagodaBridge() }
            generator("Mayan Temple Pyramid", "7-tier Chichen Itza pyramid, 4 staircases & sacred braziers", "pyramid.fill", name: "MayanTemplePyramid") { try AncientCivilizationsGenerators.mayanTemplePyramid() }
            generator("Brass Gramophone", "1910s mahogany cabinet & 12-petal morning-glory brass horn", "hifispeaker.fill", name: "VintageGramophone") { try AncientCivilizationsGenerators.vintageGramophone() }
            generator("Wurlitzer Jukebox", "1946 cathedral-arch neon bubbler jukebox & chrome grille", "music.note.tv.fill", name: "WurlitzerJukebox") { try JazzAgeAtelierGenerators.vintageJukebox() }
            generator("Italian Espresso", "1950s mirror-chrome twin lever café espresso machine", "cup.and.saucer.fill", name: "ItalianEspressoMachine") { try JazzAgeAtelierGenerators.classicEspressoMachine() }
            generator("Cyber Hover-Bike", "Akira-style anti-grav speeder moto & plasma thrusters", "bolt.car.fill", name: "CyberHoverBike") { try CyberpunkMetropolisGenerators.hoverBike() }
            generator("Neo-Tokyo Kiosk", "Cyberpunk street ramen stall, neon signs & chrome stools", "storefront.fill", name: "NeoTokyoKiosk") { try CyberpunkMetropolisGenerators.cyberKiosk() }
            generator("Mars Habitat Dome", "Pressurized geodesic colony base, airlock & comms dish", "globe.americas.fill", name: "MarsHabitatDome") { try MarsFrontierGenerators.marsHabitatDome() }
            generator("Exo-Mech Walker", "Armored reverse-joint planetary walker & twin pods", "figure.walk.motion", name: "ExoMechWalker") { try MarsFrontierGenerators.mechWalker() }
            generator("Viking Longship", "Norse dragon-prow Drakkar, shields, oars & striped sail", "ferry.fill", name: "VikingLongship") { try NordicFantasyGenerators.vikingLongship() }
            generator("Nordic Mead Hall", "Multi-tier stave-church hall with dragon gable finials", "house.lodge.fill", name: "NordicMeadHall") { try NordicFantasyGenerators.nordicMeadHall() }
            generator("Celestial Astrolabe", "Graduated brass ecliptic rings, sun core & ringed planet", "globe.desk.fill", name: "CelestialAstrolabe") { try MythicRelicGenerators.celestialAstrolabe() }
            generator("Parisian Carousel", "Belle-Époque pavilion, 24 marquee bulbs & 8 steeds", "sparkles", name: "ParisianCarousel") { try MythicRelicGenerators.victorianCarousel() }
            generator("Santorini Villa", "Cycladic whitewashed villa, cobalt dome & bell-gable", "building.columns.fill", name: "SantoriniVilla") { try MediterraneanHeritageGenerators.mediterraneanVilla() }
            generator("Baroque Carriage", "Royal gilded state coach, spoked wheels & side lanterns", "crown.fill", name: "BaroqueCarriage") { try MediterraneanHeritageGenerators.baroqueCarriage() }
            generator("Atlantis Temple", "Sunken Greco-Atlantean tholos, 10 columns & trident altar", "building.columns", name: "AtlantisTemple") { try AtlantisSanctuaryGenerators.atlantisTridentTemple() }
            generator("Guardian Dragon", "Winged sculpted monument dragon on octagonal plinth", "flame.fill", name: "GuardianDragon") { try AtlantisSanctuaryGenerators.guardianDragonStatue() }
            generator("Café Racer Moto", "1950s chrome twin-cylinder motorcycle & spoked wheels", "bicycle", name: "VintageMotorcycle") { try GoldenAgeTransportGenerators.vintageMotorcycle() }
            generator("Swiss Chalet", "Carved-timber mountain chalet, balcony & snow eaves", "house.fill", name: "SwissChalet") { try GoldenAgeTransportGenerators.swissChalet() }
            generator("Taj Mahal Pavilion", "Mughal marble onion dome, 4 minarets & chhatri cupolas", "building.columns.circle.fill", name: "TajMahalPavilion") { try GrandWondersGenerators.tajMahalPavilion() }
            generator("Suspension Bridge", "Art-Deco twin-tower catenary suspension bridge span", "road.lanes", name: "SuspensionBridge") { try GrandWondersGenerators.suspensionBridge() }
            generator("Imperial Gate", "Forbidden-City triple-roof Paifang gate & silk lanterns", "archway.fill", name: "ImperialGate") { try GrandWondersGenerators.imperialLanternGate() }
            generator("Royal Crown Jewel", "24k gold sovereign coronation crown on velvet cushion", "crown.fill", name: "RoyalCrown") { try GrandWondersGenerators.royalCrownJewel() }
            generator("Dutch Windmill", "Octagonal smock tower, timber gallery & 4 lattice sails", "wind.circle.fill", name: "DutchWindmill") { try MonumentalEngineeringGenerators.dutchWindmill() }
            generator("Crystal Fountain", "Octagonal stone basin, tiered crystal bowls & water arcs", "drop.halffull", name: "CrystalFountain") { try MonumentalEngineeringGenerators.crystalFountain() }
            generator("Dutch Tulip Bed", "Multi-row flowering tulip garden bed & foliage stems", "camera.macro", name: "TulipFlowerBed") { try PastoralWondersGenerators.tulipFlowerBed() }
            generator("Roman Aqueduct", "Two-tier Pont-du-Gard arched stone aqueduct & canal", "bridge", name: "RomanAqueduct") { try PastoralWondersGenerators.romanAqueduct() }
            generator("Cyber Monorail", "Elevated maglev bullet train, guideway & neon rails", "tram.fill", name: "CyberMonorail") { try CyberMetropolisGenerators.cyberMonorailTrain() }
            generator("Holo Billboard Tower", "Steel truss cyber communications tower & neon screens", "antenna.radiowaves.left.and.right", name: "HoloBillboardTower") { try CyberMetropolisGenerators.holoBillboardTower() }
            generator("Venetian Palazzo", "Gothic Grand Canal facade, loggia arcade & marble balcony", "building.columns.fill", name: "VenetianPalazzo") { try VenetianHeritageGenerators.venetianPalazzoFacade() }
            generator("San Marco Campanile", "Venetian brick bell tower, marble belfry & copper spire", "bell.fill", name: "BellCampanile") { try VenetianHeritageGenerators.grandBellCampanile() }
            generator("Parisian Eiffel Tower", "Sweeping wrought-iron lattice tower, arches & summit beacon", "building.2.crop.circle.fill", name: "EiffelIronTower") { try MythicLandmarkGenerators.eiffelIronTower() }
            generator("Astral Portal Gate", "Carved 9-chevron Stargate ring & quantum aurora vortex", "circle.dashed.inset.filled", name: "AstralPortal") { try MythicLandmarkGenerators.crystalAstralPortal() }
            generator("Inca Sun Temple", "Curved Machu Picchu Torreon, terraces & 24k Inti sun disc", "sun.max.circle.fill", name: "IncaSunTemple") { try AndeanSanctuaryGenerators.incaSunTemple() }
            generator("Andean Rope Bridge", "Catenary woven-fiber suspension bridge & stone towers", "bridge", name: "SuspensionRopeBridge") { try AndeanSanctuaryGenerators.suspensionRopeBridge() }
            generator("Petra Treasury", "Al-Khazneh rock-cut columns, broken pediment & tholos urn", "building.columns.fill", name: "PetraTreasury") { try DesertWondersGenerators.petraTreasuryFacade() }
            generator("Silk-Road Tent", "Bedouin tapestry oasis pavilion, cedar poles & lantern", "tent.fill", name: "DesertCaravanTent") { try DesertWondersGenerators.desertCaravanTent() }
            generator("Kyoto Teahouse", "Lakeside Chashitsu pavilion, engawa deck & shoji glow", "house.lodge.fill", name: "JapaneseTeaHouse") { try JapaneseGardenGenerators.japaneseTeaHouse() }
            generator("Sakura Cherry Tree", "Gnarled weeping Japanese cherry tree & pink blossoms", "tree.fill", name: "SakuraCherryTree") { try JapaneseGardenGenerators.sakuraCherryTree() }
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

    private var studiosGrid: some View {
        VStack(alignment: .leading, spacing: 18) {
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
                            env.preset = sky.preset
                            env.hdriVisibleInBackground = true
                            _ = editorState.commit(.updateEnvironment(env))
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

    // MARK: - V2.7 Curated Showcase Example Gallery

    private struct ExampleGalleryEntry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let packageURL: URL
        let previewURL: URL?
    }

    /// The bundled scenes do not change while the app runs, so searching never rescans the folder.
    private static let installedExamples = discoverExamples()

    private static func discoverExamples() -> [ExampleGalleryEntry] {
        let descriptions: [String: (title: String, subtitle: String)] = [
            "GrandBlenderParityShowcaseAtelier": ("Procedural Studio Showcase", "Example scene (15 Live Modifiers · 14 C++20 Sculpt Brushes · 8 Constraints · 20 Geometry Nodes · Post-Render Node Compositor · Live AOV Passes · 278 MCP Tools!): Procedural Helix Spline, Spiked Torus & Grassy Grid Geometry Nodes, Live CSG Boolean, Sculpted Jade Mandala, Particle Embers & Teal-and-Orange Composited Beauty + Albedo/Normal/Depth AOVs!"),
            "SculptedMandalaPorcelainAtelier": ("Sculpted Mandala & Clay Atelier", "69th Showcase — BLENDER SCULPTING PARITY (14 C++20 Pro Brushes · N-Fold Radial Symmetry · 5 Global Mesh Filters · 274 MCP Tools!): 8-Fold Radial Mandala Sculpted Jade Vessel, Twist-Vortex Bronze Totem, Snake-Hook Crowned Porcelain Bust, Cloth-Fold Draped Marble & Surface-Noise Basalt Relic!"),
            "EnchantedSplineMeadowFountain": ("Enchanted Spline Garden & Particle Fountain", "68th Showcase — BLENDER CURVES, HAIR/FUR & PARTICLE PARITY (15 Live Modifiers · 272 MCP Tools!): Watertight 3D Beveled Spline Ribbon Arches, Procedural Groomed Emerald Meadow Grass & Fur Topiary (Hair/Fur Modifier), Live Ballistic Crystal Water Fountain & Rising Golden Embers (Particle Emitter Modifier) + Follow-Path Camera!"),
            "KineticOrreryTrackedCameraStudio": ("Kinetic Orrery & Live Tracked Camera", "67th Showcase — BLENDER ANIMATION CONSTRAINTS & F-CURVE PARITY (268 MCP Tools!): Live Orbit-Around Crystal Planets, Copy-Location Halo Ring, Track-To Hero Camera & Spotlight locked onto orbiting worlds, plus Cyclic F-Curve Graph Editor motion!"),
            "EditModeCrystalSculptureStudio": ("Edit-Mode & Proportional Sculpting Studio", "66th Showcase — BLENDER EDIT-MODE & PROPORTIONAL PARITY (263 MCP Tools!): Proportional-Edited Wave Canopy (Smooth/Sphere Falloff), Spike-Poked Starburst Geodesic Crystal, To-Sphere Circularized Vessel, Shrink/Fatten Ribbed Sculpture & Symmetrized Architectural Wing!"),
            "NonDestructiveModifierAtelier": ("Non-Destructive Modifier Atelier", "65th Showcase — BLENDER MODIFIER PARITY (13 Live Non-Destructive Modifiers!): Live Cross-Object CSG Boolean Sculpture, Architectural Wireframe Strut Cage, Helical Screw Spire, Laplacian-Smoothed Displace Totem & Voxel-Remeshed Decimated Form!"),
            "KewCrystalConservatoryAbyssalAquarium": ("Kew Crystal Conservatory & Jellyfish Sanctuary", "64th Showcase (256 Native MCP Tools 2⁸ Milestone · 68 3D Metal Shaders · 3-Mode Interactive Studio Previewer & 4-Up Cinema Lookboard!): Victorian Wrought-Iron & Crystal Botanical Conservatory housing floating Bioluminescent Moon-Jellyfish, Hanging Botanical Planters & 2×2 Cinema Lookboard!"),
            "HimalayanMatterhornStupaGondola": ("Himalayan Stupa & Alpine Gondola", "63rd Showcase — 250+ NATIVE MCP TOOLS GRAND MILESTONE (252 MCP Tools · 66 3D Shaders · 20 HDRI Domes!): Crisp Snowy Mountain Peak Sky (22° Ice Halo), Boudhanath Golden Stupa in Tibetan Mandala Gold, 5-Element Prayer Flag Canopy, Glacier Blue Ice Crevasse Ridge & Swiss Panoramic Cable Car!"),
            "SamarkandSilkRoadMoonPalace": ("Samarkand Silk Road Moon Palace", "62nd Showcase (248 Native MCP Tools · 64 3D Shaders · 20 HDRI Domes Milestone!): Enchanted Biolum Forest Sky, Timurid Turquoise-Domed Iwan Palace, Hand-Knotted Persian Silk Carpets, Catenary Festoon Lantern Garlands & Bioluminescent Mycelium Mushroom Grove!"),
            "BoraBoraCoralAtollBungalows": ("Bora Bora Coral Atoll Resort", "61st Showcase (244 Native MCP Tools · 62 3D Shaders · 14-Core Parallel HDRI Engine!): Sunlit Coral Atoll Sky, Overwater Thatch Bungalow Pier, Crystal Lagoon Caustics, Columnar Basalt Peak & Florentine 24k Gold Leaf"),
            "PandoraFloatingCrystalCitadel": ("Pandora Floating Crystal Citadel", "60TH GRAND MILESTONE SHOWCASE (240 Native MCP Tools · 60 3D Metal Shaders · 18 HDRI Domes!): Bioluminescent Twilight Sky & Giant Moon, Levitating Crystal Citadel with 60th Shader Galaxy Nebula Crystal, Sky Island Archipelago & Royal Damask Silk!"),
            "NeuschwansteinWinterFairytale": ("Neuschwanstein Winter Castle", "59th Showcase (236 Native MCP Tools · 58 3D Shaders · 1-Click Master Light Scaler!): Alpine Fairytale Castle Spires, Frosted Snow Sparkle, Bavarian Tudor Timber Gatehouse & Snowy Pine Forest"),
            "KyotoSakuraTeahouseKoiBridge": ("Kyoto Sakura Teahouse", "58th Showcase (232 Native MCP Tools · 56 3D Shaders · 1-Click Purge UI!): Rose-Gold Spring Dawn, Lakeside Zen Teahouse with 9th Self-Illuminated Shoji Lattice, Sakura Blossom Grove & Moon Bridge"),
            "PetraRoseCityTreasuryCanyon": ("Petra Rose-City Treasury", "57th Showcase (228 Native MCP Tools · 54 3D Shaders · 16 HDRI Domes!): Golden Sahara Dunes Sky, Al-Khazneh Petra Treasury, Siq Canyon Cliffs, Wind Sand Ripples, Karnak Hieroglyphs & Silk-Road Caravan Tent"),
            "MachuPicchuAndeanCondorTemple": ("Machu Picchu Sun Temple", "56th Showcase (224 Native MCP Tools · 52 3D Shaders · 16 HDRI Domes!): Andean Cloud Sea Sunrise, Curved Inca Sun Temple, Polygonal Granite Ashlar, Rope Bridge & Woven Alpaca Tapestry"),
            "ParisianAstralPortalEiffel": ("Parisian Astral Portal & Eiffel", "55TH GRAND MILESTONE SHOWCASE (220 Native MCP Tools · 50 3D Metal Shaders · 14 HDRI Domes!): Champ de Mars Twilight, Parisian Eiffel Tower, Gilded Art-Nouveau Astral Portal & 50th Shader Quantum Aurora Core"),
            "VenetianCarnivalGondolaPiazza": ("Venetian Grand Canal Palazzo", "54th Showcase (216 Native MCP Tools · 48 3D Shaders · 4K UHD 1-Click Beauty Snap!): Golden-Hour Grand Canal, Gothic Fresco Palazzi, San Marco Bell Campanile & Hand-Blown Murano Swirl Glass"),
            "CyberRainStormSkyline": ("Cyber Rainstorm Skyline", "53rd Showcase (212 Native MCP Tools · 46 3D Shaders · 1-Click Quick-Material Bar!): Blade-Runner Neon Storm HDRI, Maglev Cyber Monorail, Titanium Hex Armor, Neon Rain Curtain Glass & Holo Billboard Tower"),
            "DutchWindmillTulipCanals": ("Dutch Windmill & Tulip Canals", "52nd Showcase (208 Native MCP Tools · 44 3D Shaders · 14 HDRI Domes!): Tropical Lagoon Sky, Kinderdijk Dutch Windmill, Lagoon Caustic Water, Petra Carved Roman Aqueduct & Vibrant Tulip Fields"),
            "GoldenGateTwilightBay": ("Golden Gate Twilight Bay", "51st Showcase (204 Native MCP Tools · 42 3D Shaders · 3× Faster Voronoi Bump!): Imperial Twilight Dusk, Twin-Tower Suspension Bridge, Verdigris Patina Copper Gate, Edo Seigaiha Silk & Crystal Fountain"),
            "TajMahalAlpenglowPalace": ("Taj Mahal Alpenglow Palace", "50TH FLAGSHIP SHOWCASE (200 Native MCP Tools · 40 3D Metal Shaders · 12 HDRI Domes!): Rose-Gold Alpine Dawn, Taj Mahal Onion-Dome Mausoleum, Ming Cloisonné, Lapis Starfield & Imperial Crown"),
            "SwissAlpineChaletMotorcycle": ("Swiss Alpine Chalet & Moto", "49th Showcase (192 MCP Tools · 38 3D Shaders!): Hand-Scraped Alpine Oak Chalet, Quilted Leather Café Racer Motorcycle & Twilight Matterhorn Peaks"),
            "AtlantisBioluminescentTemple": ("Atlantis Bioluminescent Temple", "48th Showcase (188 MCP Tools · 36 3D Shaders · 3× Faster Voronoi Bump!): Sunken Atlantean Trident Temple, Black Fire-Opal Guardian Dragon & Glowing Bio-Coral Reef"),
            "SantoriniSunsetVilla": ("Santorini Sunset Villa", "47th Showcase (184 Native MCP Tools · 34 Built-In 3D Shaders!): Cycladic Domed Villa, Terracotta Barrel Tiles, Royal Baroque State Coach & Golden Hour Aegean Sea"),
            "KintsugiCelestialSanctuary": ("Kintsugi Celestial Sanctuary", "46th Showcase (180 Native MCP Tools · 32 Built-In 3D Shaders!): Japanese Kintsugi Gold Porcelain, Self-Illuminated Arcane Runes, Brass Astrolabe & Parisian Carousel"),
            "EmeraldForestVikingFjord": ("Emerald Forest Viking Fjord", "45th Showcase (30 3D Shaders · 176 MCP Tools!): Sunlit Emerald Canopy HDRI, Dragon-Prow Viking Longship, Stave Mead Hall, Emerald Moss, Celtic Knotwork & Mother-of-Pearl"),
            "RedPlanetColonyOutpost": ("Red Planet Colony Outpost", "44th Showcase (172 MCP Tools · 10 HDRI Domes · 27 3D Shaders!): Martian Dust Sky, Cracked Earth regolith, Mars Habitat Dome & Heavy Exo-Mech Walker"),
            "NeoTokyoCyberAlley": ("Neo-Tokyo Cyber Alley", "43rd Showcase (25 3D Shaders · 168 MCP Tools!): Self-Illuminated Cyber Neon Matrix towers, Holographic Prism Hover-Bike & Street Ramen Kiosk"),
            "GatsbyJazzLounge": ("Gatsby Jazz Lounge", "42nd Showcase: Art-Deco Gatsby Fan walls, Wurlitzer Neon Jukebox, Brass-Horn Gramophone, Italian Chrome Espresso Machine & 6-Point Starburst"),
            "VolcanicMayanSanctuary": ("Volcanic Mayan Sanctuary", "41st Showcase: Self-Illuminated Volcanic Magma River (obsidianLava), Chichen Itza Pyramid (aztecCarving), Moonlight Teal LUT & 1024px Nebula"),
            "AlhambraZelligeCourtyard": ("Alhambra Zellige Courtyard", "40th Flagship Showcase (160 MCP Tools · 20 3D Shaders · 8 Film LUTs!): Moroccan Zellige pool, Art-Nouveau Gazebo, Moon Bridge & 6-Point Starburst"),
            "NotreDamePipeOrgan": ("Notre-Dame Pipe Organ", "39th Showcase: Real Colored Stained-Glass Caustic Shadows, Grand Cathedral Pipe Organ, Rose Window, Cashmere Knit & Cobblestone"),
            "ArcticAirshipGalleon": ("Arctic Airship & Galleon", "38th Showcase: 1024px Aurora Borealis, Gold Filigree steampunk airship, Treasure Galleon & Glacial Cracked Ice"),
            "CelestialHarpObservatory": ("Celestial Harp Observatory", "37th Showcase (150 MCP Tools!): Gilded concert harp, copper observatory dome, Tiffany lamp & Hubble Nebula"),
            "CosmicBiplaneOdyssey": ("Cosmic Biplane Odyssey", "36th Showcase! Aerobatic crimson biplane soaring beneath MacPoly's Hubble Cosmic Nebula sky dome & Tiffany lantern"),
            "VictorianClocktowerFog": ("Victorian Clocktower Fog", "35th Showcase! Glowing Big Ben clock tower, 1920s heritage streetcar, wet cobblestone & river mist"),
            "LunarCraterOutpost": ("Lunar Crater Outpost", "34th Showcase! Artemis lunar rover, gold-foil satellite with circuit solar wings, habitat dome & Earthrise"),
            "SamuraiDojoArmory": ("Samurai Dojo Armory", "33rd Showcase! Hand-forged Damascus steel katana, antique library globe, jade tea & Kodak 2383 moonlight"),
            "DeepSeaBathysphere": ("Deep-Sea Bathysphere", "Abyssal research submersible, bioluminescent coral reefs, sunken stained-glass ruins & turquoise fog"),
            "VersaillesCrystalBallroom": ("Versailles Crystal Ballroom", "Sparkling crystal chandelier, carved marble fireplace, walnut bookshelves, grand piano & Kodak 2383 grade"),
            "CappadociaSunriseBalloons": ("Cappadocia Sunrise Fleet", "30th Showcase! Glowing SSS hot-air balloon fleet over sandstone mesas, rippled river & sunrise mist"),
            "SaharaOasisTwilight": ("Sahara Oasis Twilight", "Gold-capped monumental pyramid, twin granite obelisks, rippled Nile pool & anamorphic torches"),
            "AlpineExpressViaduct": ("Alpine Express Viaduct", "Steam locomotive, 5-arch stone viaduct, V4.8 rippled sunset lake & hammered-brass headlamp flare"),
            "ArtDecoStarportNoir": ("Art-Deco Starport Noir", "1930s chrome retro rocket, stepped glowing skyscrapers, aurora sky & anamorphic plasma flare"),
            "MediterraneanSailingSunset": ("Mediterranean Sailing Sunset", "Backlit SSS sailing yacht, timber harbor pier, lighthouse & V4.6 Anamorphic Cinema Glare"),
            "StradivariusLuthierAtelier": ("Stradivarius & Aurora Atelier", "Arched Cremona violin, Pernambuco bow, SSS beeswax candle & Arctic Aurora starfield sky"),
            "LeicaOpticalAtelier": ("Leica Optical Atelier", "Satin-titanium & 2×2 twill carbon rangefinder camera, iridescent multi-coated cinema lenses & AgX bokeh"),
            "HighlandCastleKeep": ("Highland Castle Keep", "3D ashlar-stone masonry keep, spire turrets, loch causeway bridge & AgX twilight mist"),
            "HypercarStudioReveal": ("Hypercar Studio Reveal", "AgX Cinema Filmic tone-mapped clearcoat concept hypercar, forged rims & softbox ribbons"),
            "JadeTeaCeremony": ("Jade Tea Ceremony", "Backlit Subsurface Scattering Imperial Jade teapot, beeswax candles & 85mm bokeh"),
            "KyotoAutumnTemple": ("Kyoto Autumn Pagoda", "3-tier curved pagoda, lakeside Shinto torii gate, crimson maples & golden mist"),
            "BotanicalConservatory": ("Botanical Conservatory", "Sunlit glass geodesic dome, marble tiered fountain, urn trees & terrazzo floor"),
            "RenaissanceCathedral": ("Renaissance Cathedral", "3D procedural Carrara marble arches, checkered nave, walnut altar & spectral reliquary"),
            "CoastalLighthouseStorm": ("Coastal Lighthouse Twilight", "Striped beacon tower on basalt cliff, keeper cottage & blue-hour ocean mist"),
            "ConcertGrandPiano": ("Concert Grand Piano", "Lacquer Steinway-style grand piano, gold harp, keys & stage haze"),
            "GrandChessAtelier": ("Grand Chess Atelier", "18k Gold vs Anodized Titanium 32-piece Staunton duel & shallow bokeh"),
            "IridescentArtGallery": ("Iridescent Sculpture Gallery", "Thin-film Airy interference titanium monolith, soap-bubble spheres & pearl gem"),
            "MidCenturyLounge": ("Mid-Century Lounge", "Sculpted walnut & velvet lounge chairs, spun-brass pendant & crystal glasses"),
            "VenetianCanalBridge": ("Venetian Canal Twilight", "Arched stone bridge, lacquered gondola, glowing canal lamps & mist"),
            "CosmicObservatory": ("Cosmic Observatory", "Alpine twilight geodesic observatory, brass telescope & spectral crystal orrery"),
            "JewelersAtelier": ("Jeweler's Atelier", "Spectral-fire diamond, sapphire & ruby inside glass geodesic cloche"),
            "MistyLanternGarden": ("Misty Lantern Garden", "Twilight Japanese torii, glowing pagoda lantern & exponential height fog"),
            "SciFiSpacecraft": ("Sci-Fi Interceptor", "Hard-surface mirrored wings, glowing ion cores & 3D-printable STL"),
            "MechanicalShowcase": ("Mechanical Showcase", "Titanium enclosure, Gold gear, Crimson coil & Twisted crystal"),
            "CinematicWatchMacro": ("Cinematic Watch Macro", "Skeleton tourbillon horology + 7-blade optical DoF bokeh"),
            "ModernPavilion": ("Modern Pavilion", "Fluted travertine columns, brass spiral stairs & courtyard tree"),
            "AlpineLandscape": ("Alpine Landscape", "3-biome eroded mountain peaks, glacial lake & pine trees"),
            "ArticulatedRobot": ("Articulated IK Robot", "15-joint DQ-skinned figure posed with 2-Bone Analytic IK"),
            "SculptedVaseStudio": ("Sculpted Vase Studio", "Lathe vessel + Marble shader nodes + 3D Bronze typography"),
            "PhysicsDominoDrop": ("Physics & Silk Drape", "Baked rigid-body drop + smooth Emerald Silk XPBD cloth"),
            "LowPolyIsland": ("Sunny Low-Poly Island", "Colored by painting on faces, with no textures or UV maps. Ready for a game"),
            "Windmill": ("Animated Windmill", "Complete 48-frame animated rotor, textured sails & scene"),
            "StarterProp": ("Starter Crate Prop", "Beveled & mirrored starter prop with LSCM UVs")
        ]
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
                let meta = descriptions[stem] ?? (stem, "MacPoly Studio example project")
                results.append(ExampleGalleryEntry(id: stem, title: meta.title, subtitle: meta.subtitle, packageURL: url, previewURL: preview))
            }
        }
        let preferredOrder = [
            "BoraBoraCoralAtollBungalows", "PandoraFloatingCrystalCitadel", "NeuschwansteinWinterFairytale", "KyotoSakuraTeahouseKoiBridge", "PetraRoseCityTreasuryCanyon", "MachuPicchuAndeanCondorTemple", "ParisianAstralPortalEiffel", "VenetianCarnivalGondolaPiazza", "CyberRainStormSkyline", "DutchWindmillTulipCanals", "GoldenGateTwilightBay", "TajMahalAlpenglowPalace", "SwissAlpineChaletMotorcycle", "AtlantisBioluminescentTemple", "SantoriniSunsetVilla", "KintsugiCelestialSanctuary", "EmeraldForestVikingFjord", "RedPlanetColonyOutpost", "NeoTokyoCyberAlley", "GatsbyJazzLounge", "VolcanicMayanSanctuary", "AlhambraZelligeCourtyard", "NotreDamePipeOrgan", "ArcticAirshipGalleon", "CelestialHarpObservatory", "CosmicBiplaneOdyssey", "VictorianClocktowerFog", "LunarCraterOutpost", "SamuraiDojoArmory", "DeepSeaBathysphere", "VersaillesCrystalBallroom", "CappadociaSunriseBalloons", "SaharaOasisTwilight", "AlpineExpressViaduct", "ArtDecoStarportNoir", "MediterraneanSailingSunset", "StradivariusLuthierAtelier", "LeicaOpticalAtelier", "HighlandCastleKeep", "HypercarStudioReveal", "JadeTeaCeremony", "KyotoAutumnTemple", "BotanicalConservatory", "RenaissanceCathedral", "CoastalLighthouseStorm", "ConcertGrandPiano", "GrandChessAtelier", "IridescentArtGallery", "MidCenturyLounge", "VenetianCanalBridge", "CosmicObservatory", "JewelersAtelier", "MistyLanternGarden", "CinematicWatchMacro", "SciFiSpacecraft", "MechanicalShowcase", "ModernPavilion",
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
        let entries = Self.installedExamples.filter { matches($0.title, $0.subtitle, $0.id) }
        return Group {
            if entries.isEmpty {
                Text(search.isEmpty ? "No example projects are installed." : "No example matches “\(search)”.")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 16) {
                    ForEach(entries) { entry in
                        ExampleCard(title: entry.title, picture: entry.previewURL) {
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
        .accessibilityLabel(title)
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
