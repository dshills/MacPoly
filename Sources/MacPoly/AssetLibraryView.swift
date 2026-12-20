import SwiftUI
import AppKit
import simd
import PolyCore
import PolyEvaluation

/// Curated Asset, Material, Procedural Shader, and Look-Dev Studio Library (`V1.7`).
@MainActor
public struct AssetLibraryView: View {
    @Bindable public var editorState: DocumentEditorState
    @Binding public var isPresented: Bool

    @State private var selectedTab: LibraryTab = .examples
    @State private var searchQuery: String = ""

    public enum LibraryTab: String, CaseIterable, Identifiable {
        case examples = "Examples"
        case linked = "Linked"
        case props = "Generators"
        case materials = "Materials"
        case studios = "Studios"
        public var id: String { rawValue }
    }

    public init(editorState: DocumentEditorState, isPresented: Binding<Bool>) {
        self.editorState = editorState
        self._isPresented = isPresented
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Spacious Apple Photos / App Store-inspired Studio Browser Header
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Label("Studio Library", systemImage: "square.grid.2x2.fill")
                        .font(.system(size: 14, weight: .semibold))

                    Spacer()

                    HStack(spacing: 3) {
                        ForEach(LibraryTab.allCases) { tab in
                            let isSel = selectedTab == tab
                            Button {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                    selectedTab = tab
                                }
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                                    .foregroundStyle(isSel ? Color.white : Color.primary.opacity(0.78))
                                    .padding(.horizontal, 12)
                                    .frame(height: 25)
                                    .background(
                                        Capsule()
                                            .fill(isSel ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.clear))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                    Spacer()

                    Button("Done") { isPresented = false }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                }

                if selectedTab == .examples {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        TextField("Filter 61 curated flagship showcases…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
            }
            .padding(14)

            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)

            ScrollView {
                switch selectedTab {
                case .linked:
                    LibraryBrowserView(editor:editorState)
                case .props:
                    propsGrid
                case .materials:
                    materialsGrid
                case .studios:
                    studiosGrid
                case .examples:
                    examplesGalleryGrid
                }
            }
            .padding(14)
        }
        .frame(width: 760, height: 560)
        .accessibilityIdentifier("macpoly.assetLibrary")
    }

    private var propsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 12)], spacing: 12) {
            assetCard(title: "Beveled Crate", subtitle: "2m cube + live Bevel stack", icon: "shippingbox.fill", tint: .orange) {
                spawnBeveledCrate()
            }
            assetCard(title: "Lathe Chalice", subtitle: "Revolved smooth vessel", icon: "wineglass.fill", tint: .cyan) {
                editorState.addDefaultLatheVase()
                isPresented = false
            }
            assetCard(title: "Curved Pipe", subtitle: "Parallel-transport 3D sweep", icon: "scribble.variable", tint: .teal) {
                editorState.addDefaultCurveSweep()
                isPresented = false
            }
            assetCard(title: "Sculpt Stone", subtitle: "Triangulated sphere base", icon: "circle.hexagongrid.fill", tint: .gray) {
                spawnSculptStone()
            }
            assetCard(title: "3D Logo Text", subtitle: "Extruded beveled CoreText", icon: "textformat.size", tint: .purple) {
                editorState.add3DText(text: "MACPOLY", fontName: "HelveticaNeue-Bold", heightMeters: 0.8, depth: 0.22, bevelSize: 0.02)
                isPresented = false
            }
            assetCard(title: "Scatter Terrain", subtitle: "Seeded forest with editable density and shared trees", icon: "sparkles", tint: .green) {
                spawnScatterTerrain()
            }
            assetCard(title: "2-Bone Rigged Arm", subtitle: "Cylinder + Armature + Auto Weights", icon: "figure.arms.open", tint: .blue) {
                spawnRiggedArm()
            }
            assetCard(title: "Rounded Box", subtitle: "Manifold filleted hardware enclosure", icon: "cube.fill", tint: .indigo) {
                editorState.addRoundedBox()
                isPresented = false
            }
            assetCard(title: "Mechanical Gear", subtitle: "Parametric 16-tooth spur gear + bore", icon: "gearshape.fill", tint: .mint) {
                editorState.addMechanicalGear()
                isPresented = false
            }
            assetCard(title: "Helix Spring", subtitle: "Parallel-transport swept 3D coil", icon: "tornado", tint: .pink) {
                editorState.addHelixSpring()
                isPresented = false
            }
            assetCard(title: "Fluted Column", subtitle: "Classical Doric plinth, flutes & capital", icon: "building.columns.fill", tint: .brown) {
                editorState.addFlutedColumn()
                isPresented = false
            }
            assetCard(title: "Spiral Staircase", subtitle: "Helical treads, column & handrail", icon: "stairs", tint: .yellow) {
                editorState.addSpiralStaircase()
                isPresented = false
            }
            assetCard(title: "Procedural Tree", subtitle: "Branching bark trunk + foliage crown", icon: "tree.fill", tint: .green) {
                editorState.addProceduralTree()
                isPresented = false
            }
            assetCard(title: "Alpine Terrain", subtitle: "3-biome eroded mountain landscape", icon: "mountain.2.fill", tint: .cyan) {
                editorState.addProceduralTerrain(style: .alpinePeaks)
                isPresented = false
            }
            assetCard(title: "IK Studio Robot", subtitle: "15-joint DQ-skinned figure + 2-Bone IK", icon: "figure.wave", tint: .blue) {
                editorState.addArticulatedCharacter(pose: .heroWave)
                isPresented = false
            }
            assetCard(title: "Concert Grand Piano", subtitle: "Steinway rim, gold harp, open lid & keys", icon: "pianokeys", tint: .primary) {
                spawnMeshAsset(name: "ConcertGrandPiano") { try AcousticInstrumentGenerators.concertGrandPiano() }
            }
            assetCard(title: "Luxury Chess Set", subtitle: "8×8 Marble/Obsidian board + 32 Staunton pieces", icon: "checkerboard.rectangle", tint: .yellow) {
                if let (cmd, _) = try? ChessSetBuilder.makeAtomicCommand(for: editorState.snapshot, style: .luxuryGoldObsidian, midGamePose: true) {
                    _ = editorState.commit(cmd)
                }
                isPresented = false
            }
            assetCard(title: "Brilliant Diamond", subtitle: "Watertight 57-facet crystal (IOR 2.42)", icon: "diamond.fill", tint: .cyan) {
                spawnMeshAsset(name: "BrilliantDiamond") { try PrecisionStructuralGenerators.facetedGemstone(cut: .brilliant, radius: 0.45, restOnY0: true) }
            }
            assetCard(title: "Gothic Archway", subtitle: "Watertight pointed stone architectural arch", icon: "door.french.open", tint: .orange) {
                spawnMeshAsset(name: "GothicArch") { try PrecisionStructuralGenerators.archway(style: .gothic) }
            }
            assetCard(title: "Crystal Geodesic Dome", subtitle: "Thin-walled icosahedral cloche dome", icon: "globe", tint: .teal) {
                spawnMeshAsset(name: "GeodesicDome") { try PrecisionStructuralGenerators.geodesicDome(radius: 1.1, subdivisions: 2, hemisphere: true) }
            }
            assetCard(title: "Venetian Bridge", subtitle: "Arched stone canal footbridge + parapets", icon: "bridge", tint: .brown) {
                spawnMeshAsset(name: "VenetianBridge") { try ArchitecturalBridgeGenerator.archedBridge() }
            }
            assetCard(title: "Mid-Century Chair", subtitle: "Walnut legs, armrests & plush cushions", icon: "chair.lounge.fill", tint: .red) {
                spawnMeshAsset(name: "MidCenturyChair") { try ProductDesignGenerators.midCenturyChair() }
            }
            assetCard(title: "Spun-Brass Pendant", subtitle: "Designer dome shade + warm Edison bulb", icon: "lamp.ceiling.fill", tint: .yellow) {
                spawnMeshAsset(name: "BrassPendant") { try ProductDesignGenerators.pendantLamp() }
            }
            assetCard(title: "Coastal Lighthouse", subtitle: "Striped tower, gallery & glowing Fresnel beacon", icon: "light.beacon.max.fill", tint: .red) {
                spawnMeshAsset(name: "CoastalLighthouse") { try CoastalLighthouseGenerator.lighthouseTower() }
            }
            assetCard(title: "Courtyard Fountain", subtitle: "Tiered carved marble basin, bowls & water plume", icon: "drop.circle.fill", tint: .cyan) {
                spawnMeshAsset(name: "TieredFountain") { try BotanicalConservatoryGenerators.tieredFountain() }
            }
            assetCard(title: "Botanical Urn Planter", subtitle: "Neoclassical rolled-lip urn + soil bed", icon: "leaf.circle.fill", tint: .green) {
                spawnMeshAsset(name: "OrnatePlanter") { try BotanicalConservatoryGenerators.ornatePlanter() }
            }
            assetCard(title: "Curved Pagoda Roof", subtitle: "Swept upturned Japanese eaves + ridge beam", icon: "house.lodge.fill", tint: .indigo) {
                spawnMeshAsset(name: "PagodaRoof") { try JapaneseArchitectureGenerators.pagodaRoof() }
            }
            assetCard(title: "Shinto Torii Gate", subtitle: "Vermilion pillars, curved kasagi lintel & stone bases", icon: "archway", tint: .red) {
                spawnMeshAsset(name: "ToriiGate") { try JapaneseArchitectureGenerators.toriiGate() }
            }
            assetCard(title: "Artisanal Teapot", subtitle: "Bulbous vessel, S-spout, handle & domed lid", icon: "cup.and.saucer.fill", tint: .mint) {
                spawnMeshAsset(name: "CeramicTeapot") { try SculpturalAtelierGenerators.ceramicTeapot() }
            }
            assetCard(title: "Beeswax Candle", subtitle: "Melted wax cup, wick & glowing flame (SSS ready)", icon: "flame.fill", tint: .orange) {
                spawnMeshAsset(name: "PillarCandle") { try SculpturalAtelierGenerators.pillarCandle() }
            }
            assetCard(title: "Concept Hypercar", subtitle: "Lofted aerodynamic coupe, canopy, LEDs & GT wing", icon: "car.side.fill", tint: .red) {
                spawnMeshAsset(name: "ConceptSupercar") { try AutomotiveDesignGenerators.conceptSupercar() }
            }
            assetCard(title: "Forged Alloy Wheel", subtitle: "Split-spoke brushed rim, tire & brake caliper", icon: "circle.circle.fill", tint: .gray) {
                spawnMeshAsset(name: "AlloyWheel") { try AutomotiveDesignGenerators.alloyWheel() }
            }
            assetCard(title: "Castle Keep Tower", subtitle: "Crenelated stone turret + conical slate spire", icon: "building.2.fill", tint: .brown) {
                spawnMeshAsset(name: "CastleTower") { try MedievalArchitectureGenerators.castleTower() }
            }
            assetCard(title: "Battlement Wall", subtitle: "Crenelated stone curtain wall + merlons", icon: "rectangle.split.3x1.fill", tint: .gray) {
                spawnMeshAsset(name: "BattlementWall") { try MedievalArchitectureGenerators.battlementWall() }
            }
            assetCard(title: "Rangefinder Camera", subtitle: "Leica-style machined plates, dials & viewfinder", icon: "camera.fill", tint: .primary) {
                spawnMeshAsset(name: "RangefinderCamera") { try OpticalEquipmentGenerators.vintageCamera() }
            }
            assetCard(title: "Prime Cinema Lens", subtitle: "Multi-ring barrel + iridescent coated front glass", icon: "camera.aperture", tint: .teal) {
                spawnMeshAsset(name: "PrimeCinemaLens") { try OpticalEquipmentGenerators.cameraLens() }
            }
            assetCard(title: "Concert Violin", subtitle: "Arched Stradivarius body, scroll, ebony & 4 strings", icon: "music.note", tint: .orange) {
                spawnMeshAsset(name: "StradivariusViolin") { try StringInstrumentGenerators.classicalViolin() }
            }
            assetCard(title: "Pernambuco Bow", subtitle: "Cambered wood stick, frog, winding & horsehair", icon: "line.diagonal", tint: .brown) {
                spawnMeshAsset(name: "ViolinBow") { try StringInstrumentGenerators.violinBow() }
            }
            assetCard(title: "Luxury Sailing Yacht", subtitle: "Sculpted hull, carbon mast & billowing 3D sails", icon: "sailboat.fill", tint: .blue) {
                spawnMeshAsset(name: "SailingYacht") { try MaritimeVesselGenerators.sailingYacht() }
            }
            assetCard(title: "Timber Harbor Pier", subtitle: "Planked dock, pilings & cast-iron bollards", icon: "ferry.fill", tint: .brown) {
                spawnMeshAsset(name: "HarborPier") { try MaritimeVesselGenerators.harborPier() }
            }
            assetCard(title: "Art-Deco Skyscraper", subtitle: "Stepped limestone setbacks, window strips & spire", icon: "building.columns.fill", tint: .yellow) {
                spawnMeshAsset(name: "ArtDecoTower") { try ArtDecoMetropolisGenerators.artDecoSkyscraper() }
            }
            assetCard(title: "Chrome Retro Rocket", subtitle: "1930s streamliner fuselage, 3 tail fins & portholes", icon: "airplane.departure", tint: .red) {
                spawnMeshAsset(name: "RetroRocket") { try ArtDecoMetropolisGenerators.retroRocketShip() }
            }
            assetCard(title: "Express Steam Engine", subtitle: "4-6-0 boiler, brass bands, driving wheels & headlamp", icon: "tram.fill", tint: .primary) {
                spawnMeshAsset(name: "SteamLocomotive") { try RailwayHeritageGenerators.steamLocomotive() }
            }
            assetCard(title: "Alpine Stone Viaduct", subtitle: "Multi-arch masonry railway bridge & steel tracks", icon: "bridge", tint: .brown) {
                spawnMeshAsset(name: "StoneViaduct") { try RailwayHeritageGenerators.stoneViaduct() }
            }
            assetCard(title: "Monumental Pyramid", subtitle: "Terraced limestone courses, stairway & gold capstone", icon: "triangle.fill", tint: .yellow) {
                spawnMeshAsset(name: "GreatPyramid") { try AncientMonumentGenerators.steppedPyramid() }
            }
            assetCard(title: "Granite Obelisk", subtitle: "Stepped pedestal, tapered shaft & 24k gold apex", icon: "building.columns", tint: .orange) {
                spawnMeshAsset(name: "AncientObelisk") { try AncientMonumentGenerators.ancientObelisk() }
            }
            assetCard(title: "Montgolfier Balloon", subtitle: "16-gore scalloped silk envelope, wicker basket & flame", icon: "balloon.fill", tint: .red) {
                spawnMeshAsset(name: "HotAirBalloon") { try SteampunkAviationGenerators.hotAirBalloon() }
            }
            assetCard(title: "Crystal Chandelier", subtitle: "Gilt-brass candle arms, spectral crystal drops & flames", icon: "lightbulb.max.fill", tint: .yellow) {
                spawnMeshAsset(name: "CrystalChandelier") { try SteampunkAviationGenerators.ornateChandelier() }
            }
            assetCard(title: "Grand Bookshelf", subtitle: "Carved walnut library case, leather tomes & brass ladder", icon: "books.vertical.fill", tint: .brown) {
                spawnMeshAsset(name: "GrandBookshelf") { try PalaceAtelierGenerators.grandBookshelf() }
            }
            assetCard(title: "Marble Fireplace", subtitle: "Carved Carrara hearth, iron grate & blazing firelight", icon: "fireplace.fill", tint: .orange) {
                spawnMeshAsset(name: "OrnateFireplace") { try PalaceAtelierGenerators.ornateFireplace() }
            }
            assetCard(title: "Deep-Sea Submersible", subtitle: "Pressure hull, acrylic viewport, claw arms & floodlights", icon: "ferry.fill", tint: .yellow) {
                spawnMeshAsset(name: "DeepSeaSubmersible") { try DeepSeaExplorationGenerators.bathysphereSubmersible() }
            }
            assetCard(title: "Bioluminescent Reef", subtitle: "Staghorn coral branches & glowing sea-anemone polyps", icon: "water.waves", tint: .cyan) {
                spawnMeshAsset(name: "CoralReefCluster") { try DeepSeaExplorationGenerators.coralReefCluster() }
            }
            assetCard(title: "Damascus Katana", subtitle: "Curved shinogi-zukuri blade, gilt tsuba & lacquer stand", icon: "wand.and.rays", tint: .gray) {
                spawnMeshAsset(name: "DamascusKatana") { try MasterCraftGenerators.katanaSword() }
            }
            assetCard(title: "Antique Brass Globe", subtitle: "Turned walnut tripod, brass meridian & 23.5° tilted sphere", icon: "globe.americas.fill", tint: .brown) {
                spawnMeshAsset(name: "AntiqueGlobe") { try MasterCraftGenerators.antiqueGlobe() }
            }
            assetCard(title: "Orbital Satellite", subtitle: "Gold-foil bus, parabolic dish & circuit solar wings", icon: "antenna.radiowaves.left.and.right", tint: .yellow) {
                spawnMeshAsset(name: "OrbitalSatellite") { try OrbitalAerospaceGenerators.orbitalSatellite() }
            }
            assetCard(title: "Lunar Rover", subtitle: "Artemis exploration rover, mesh wheels & umbrella dish", icon: "car.2.fill", tint: .gray) {
                spawnMeshAsset(name: "LunarRover") { try OrbitalAerospaceGenerators.lunarRover() }
            }
            assetCard(title: "Gothic Clock Tower", subtitle: "Big Ben spire, 4 illuminated dials & 10:10 bronze hands", icon: "clock.fill", tint: .yellow) {
                spawnMeshAsset(name: "GrandClockTower") { try VictorianHeritageGenerators.clockTower() }
            }
            assetCard(title: "Heritage Streetcar", subtitle: "1920s electric cable tram, trolley pole & warm cabin", icon: "tram.fill", tint: .red) {
                spawnMeshAsset(name: "VintageStreetcar") { try VictorianHeritageGenerators.vintageStreetcar() }
            }
            assetCard(title: "Vintage Biplane", subtitle: "1920s aerobatic biplane, radial engine & propeller", icon: "airplane", tint: .red) {
                spawnMeshAsset(name: "VintageBiplane") { try GoldenAgeAtelierGenerators.vintageBiplane() }
            }
            assetCard(title: "Tiffany Stained Lamp", subtitle: "Art-Nouveau bronze lily base & leaded stained-glass dome", icon: "lamp.table.fill", tint: .purple) {
                spawnMeshAsset(name: "TiffanyLamp") { try GoldenAgeAtelierGenerators.tiffanyLamp() }
            }
            assetCard(title: "Concert Grand Harp", subtitle: "Gilded fluted pillar, S-curve neck, soundboard & 24 strings", icon: "music.quarternote.3", tint: .yellow) {
                spawnMeshAsset(name: "ConcertGrandHarp") { try SymphonyAtelierGenerators.concertHarp() }
            }
            assetCard(title: "Observatory Dome", subtitle: "Neoclassical drum, split copper dome & refracting telescope", icon: "sparkles", tint: .teal) {
                spawnMeshAsset(name: "ObservatoryDome") { try SymphonyAtelierGenerators.observatoryDome() }
            }
            assetCard(title: "Steampunk Airship", subtitle: "Ribbed dirigible hull, brass struts, gondola & twin props", icon: "wind", tint: .orange) {
                spawnMeshAsset(name: "SteampunkAirship") { try MaritimeFantasyGenerators.steampunkAirship() }
            }
            assetCard(title: "Treasure Galleon", subtitle: "3-masted Renaissance ship, billowing sails & gilded stern", icon: "sailboat.fill", tint: .brown) {
                spawnMeshAsset(name: "TreasureGalleon") { try MaritimeFantasyGenerators.medievalGalleon() }
            }
            assetCard(title: "Grand Pipe Organ", subtitle: "35 cathedral pipes, Gothic spire towers & 3-manual console", icon: "music.note.house.fill", tint: .yellow) {
                spawnMeshAsset(name: "GrandPipeOrgan") { try CathedralHeritageGenerators.grandPipeOrgan() }
            }
            assetCard(title: "Gothic Rose Window", subtitle: "Molded stone wheel tracery & caustic stained-glass disc", icon: "sun.max.fill", tint: .purple) {
                spawnMeshAsset(name: "GothicRoseWindow") { try CathedralHeritageGenerators.gothicRoseWindow() }
            }
            assetCard(title: "Art-Nouveau Gazebo", subtitle: "Octagonal marble dais, scrolled iron arches & ribbed cupola", icon: "building.columns.fill", tint: .teal) {
                spawnMeshAsset(name: "ArtNouveauGazebo") { try RoyalPavilionGenerators.artNouveauGazebo() }
            }
            assetCard(title: "Imperial Moon Bridge", subtitle: "Arched Taiko-bashi timber deck, vermilion rails & Giboshi caps", icon: "bridge", tint: .red) {
                spawnMeshAsset(name: "ImperialMoonBridge") { try RoyalPavilionGenerators.japanesePagodaBridge() }
            }
            assetCard(title: "Mayan Temple Pyramid", subtitle: "7-tier Chichen Itza pyramid, 4 staircases & sacred braziers", icon: "pyramid.fill", tint: .orange) {
                spawnMeshAsset(name: "MayanTemplePyramid") { try AncientCivilizationsGenerators.mayanTemplePyramid() }
            }
            assetCard(title: "Brass Gramophone", subtitle: "1910s mahogany cabinet & 12-petal morning-glory brass horn", icon: "hifispeaker.fill", tint: .yellow) {
                spawnMeshAsset(name: "VintageGramophone") { try AncientCivilizationsGenerators.vintageGramophone() }
            }
            assetCard(title: "Wurlitzer Jukebox", subtitle: "1946 cathedral-arch neon bubbler jukebox & chrome grille", icon: "music.note.tv.fill", tint: .pink) {
                spawnMeshAsset(name: "WurlitzerJukebox") { try JazzAgeAtelierGenerators.vintageJukebox() }
            }
            assetCard(title: "Italian Espresso", subtitle: "1950s mirror-chrome twin lever café espresso machine", icon: "cup.and.saucer.fill", tint: .orange) {
                spawnMeshAsset(name: "ItalianEspressoMachine") { try JazzAgeAtelierGenerators.classicEspressoMachine() }
            }
            assetCard(title: "Cyber Hover-Bike", subtitle: "Akira-style anti-grav speeder moto & plasma thrusters", icon: "bolt.car.fill", tint: .cyan) {
                spawnMeshAsset(name: "CyberHoverBike") { try CyberpunkMetropolisGenerators.hoverBike() }
            }
            assetCard(title: "Neo-Tokyo Kiosk", subtitle: "Cyberpunk street ramen stall, neon signs & chrome stools", icon: "storefront.fill", tint: .pink) {
                spawnMeshAsset(name: "NeoTokyoKiosk") { try CyberpunkMetropolisGenerators.cyberKiosk() }
            }
            assetCard(title: "Mars Habitat Dome", subtitle: "Pressurized geodesic colony base, airlock & comms dish", icon: "globe.americas.fill", tint: .orange) {
                spawnMeshAsset(name: "MarsHabitatDome") { try MarsFrontierGenerators.marsHabitatDome() }
            }
            assetCard(title: "Exo-Mech Walker", subtitle: "Armored reverse-joint planetary walker & twin pods", icon: "figure.walk.motion", tint: .yellow) {
                spawnMeshAsset(name: "ExoMechWalker") { try MarsFrontierGenerators.mechWalker() }
            }
            assetCard(title: "Viking Longship", subtitle: "Norse dragon-prow Drakkar, shields, oars & striped sail", icon: "ferry.fill", tint: .red) {
                spawnMeshAsset(name: "VikingLongship") { try NordicFantasyGenerators.vikingLongship() }
            }
            assetCard(title: "Nordic Mead Hall", subtitle: "Multi-tier stave-church hall with dragon gable finials", icon: "house.lodge.fill", tint: .brown) {
                spawnMeshAsset(name: "NordicMeadHall") { try NordicFantasyGenerators.nordicMeadHall() }
            }
            assetCard(title: "Celestial Astrolabe", subtitle: "Graduated brass ecliptic rings, sun core & ringed planet", icon: "globe.desk.fill", tint: .yellow) {
                spawnMeshAsset(name: "CelestialAstrolabe") { try MythicRelicGenerators.celestialAstrolabe() }
            }
            assetCard(title: "Parisian Carousel", subtitle: "Belle-Époque pavilion, 24 marquee bulbs & 8 steeds", icon: "sparkles", tint: .pink) {
                spawnMeshAsset(name: "ParisianCarousel") { try MythicRelicGenerators.victorianCarousel() }
            }
            assetCard(title: "Santorini Villa", subtitle: "Cycladic whitewashed villa, cobalt dome & bell-gable", icon: "building.columns.fill", tint: .blue) {
                spawnMeshAsset(name: "SantoriniVilla") { try MediterraneanHeritageGenerators.mediterraneanVilla() }
            }
            assetCard(title: "Baroque Carriage", subtitle: "Royal gilded state coach, spoked wheels & side lanterns", icon: "crown.fill", tint: .orange) {
                spawnMeshAsset(name: "BaroqueCarriage") { try MediterraneanHeritageGenerators.baroqueCarriage() }
            }
            assetCard(title: "Atlantis Temple", subtitle: "Sunken Greco-Atlantean tholos, 10 columns & trident altar", icon: "building.columns", tint: .teal) {
                spawnMeshAsset(name: "AtlantisTemple") { try AtlantisSanctuaryGenerators.atlantisTridentTemple() }
            }
            assetCard(title: "Guardian Dragon", subtitle: "Winged sculpted monument dragon on octagonal plinth", icon: "flame.fill", tint: .purple) {
                spawnMeshAsset(name: "GuardianDragon") { try AtlantisSanctuaryGenerators.guardianDragonStatue() }
            }
            assetCard(title: "Café Racer Moto", subtitle: "1950s chrome twin-cylinder motorcycle & spoked wheels", icon: "bicycle", tint: .green) {
                spawnMeshAsset(name: "VintageMotorcycle") { try GoldenAgeTransportGenerators.vintageMotorcycle() }
            }
            assetCard(title: "Swiss Chalet", subtitle: "Carved-timber mountain chalet, balcony & snow eaves", icon: "house.fill", tint: .brown) {
                spawnMeshAsset(name: "SwissChalet") { try GoldenAgeTransportGenerators.swissChalet() }
            }
            assetCard(title: "Taj Mahal Pavilion", subtitle: "Mughal marble onion dome, 4 minarets & chhatri cupolas", icon: "building.columns.circle.fill", tint: .yellow) {
                spawnMeshAsset(name: "TajMahalPavilion") { try GrandWondersGenerators.tajMahalPavilion() }
            }
            assetCard(title: "Suspension Bridge", subtitle: "Art-Deco twin-tower catenary suspension bridge span", icon: "road.lanes", tint: .red) {
                spawnMeshAsset(name: "SuspensionBridge") { try GrandWondersGenerators.suspensionBridge() }
            }
            assetCard(title: "Imperial Gate", subtitle: "Forbidden-City triple-roof Paifang gate & silk lanterns", icon: "archway.fill", tint: .orange) {
                spawnMeshAsset(name: "ImperialGate") { try GrandWondersGenerators.imperialLanternGate() }
            }
            assetCard(title: "Royal Crown Jewel", subtitle: "24k gold sovereign coronation crown on velvet cushion", icon: "crown.fill", tint: .purple) {
                spawnMeshAsset(name: "RoyalCrown") { try GrandWondersGenerators.royalCrownJewel() }
            }
            assetCard(title: "Dutch Windmill", subtitle: "Octagonal smock tower, timber gallery & 4 lattice sails", icon: "wind.circle.fill", tint: .orange) {
                spawnMeshAsset(name: "DutchWindmill") { try MonumentalEngineeringGenerators.dutchWindmill() }
            }
            assetCard(title: "Crystal Fountain", subtitle: "Octagonal stone basin, tiered crystal bowls & water arcs", icon: "drop.halffull", tint: .cyan) {
                spawnMeshAsset(name: "CrystalFountain") { try MonumentalEngineeringGenerators.crystalFountain() }
            }
            assetCard(title: "Dutch Tulip Bed", subtitle: "Multi-row flowering tulip garden bed & foliage stems", icon: "camera.macro", tint: .pink) {
                spawnMeshAsset(name: "TulipFlowerBed") { try PastoralWondersGenerators.tulipFlowerBed() }
            }
            assetCard(title: "Roman Aqueduct", subtitle: "Two-tier Pont-du-Gard arched stone aqueduct & canal", icon: "bridge", tint: .orange) {
                spawnMeshAsset(name: "RomanAqueduct") { try PastoralWondersGenerators.romanAqueduct() }
            }
            assetCard(title: "Cyber Monorail", subtitle: "Elevated maglev bullet train, guideway & neon rails", icon: "tram.fill", tint: .cyan) {
                spawnMeshAsset(name: "CyberMonorail") { try CyberMetropolisGenerators.cyberMonorailTrain() }
            }
            assetCard(title: "Holo Billboard Tower", subtitle: "Steel truss cyber communications tower & neon screens", icon: "antenna.radiowaves.left.and.right", tint: .pink) {
                spawnMeshAsset(name: "HoloBillboardTower") { try CyberMetropolisGenerators.holoBillboardTower() }
            }
            assetCard(title: "Venetian Palazzo", subtitle: "Gothic Grand Canal facade, loggia arcade & marble balcony", icon: "building.columns.fill", tint: .orange) {
                spawnMeshAsset(name: "VenetianPalazzo") { try VenetianHeritageGenerators.venetianPalazzoFacade() }
            }
            assetCard(title: "San Marco Campanile", subtitle: "Venetian brick bell tower, marble belfry & copper spire", icon: "bell.fill", tint: .red) {
                spawnMeshAsset(name: "BellCampanile") { try VenetianHeritageGenerators.grandBellCampanile() }
            }
            assetCard(title: "Parisian Eiffel Tower", subtitle: "Sweeping wrought-iron lattice tower, arches & summit beacon", icon: "building.2.crop.circle.fill", tint: .yellow) {
                spawnMeshAsset(name: "EiffelIronTower") { try MythicLandmarkGenerators.eiffelIronTower() }
            }
            assetCard(title: "Astral Portal Gate", subtitle: "Carved 9-chevron Stargate ring & quantum aurora vortex", icon: "circle.dashed.inset.filled", tint: .mint) {
                spawnMeshAsset(name: "AstralPortal") { try MythicLandmarkGenerators.crystalAstralPortal() }
            }
            assetCard(title: "Inca Sun Temple", subtitle: "Curved Machu Picchu Torreon, terraces & 24k Inti sun disc", icon: "sun.max.circle.fill", tint: .orange) {
                spawnMeshAsset(name: "IncaSunTemple") { try AndeanSanctuaryGenerators.incaSunTemple() }
            }
            assetCard(title: "Andean Rope Bridge", subtitle: "Catenary woven-fiber suspension bridge & stone towers", icon: "bridge", tint: .brown) {
                spawnMeshAsset(name: "SuspensionRopeBridge") { try AndeanSanctuaryGenerators.suspensionRopeBridge() }
            }
            assetCard(title: "Petra Treasury", subtitle: "Al-Khazneh rock-cut columns, broken pediment & tholos urn", icon: "building.columns.fill", tint: .orange) {
                spawnMeshAsset(name: "PetraTreasury") { try DesertWondersGenerators.petraTreasuryFacade() }
            }
            assetCard(title: "Silk-Road Tent", subtitle: "Bedouin tapestry oasis pavilion, cedar poles & lantern", icon: "tent.fill", tint: .red) {
                spawnMeshAsset(name: "DesertCaravanTent") { try DesertWondersGenerators.desertCaravanTent() }
            }
            assetCard(title: "Kyoto Teahouse", subtitle: "Lakeside Chashitsu pavilion, engawa deck & shoji glow", icon: "house.lodge.fill", tint: .orange) {
                spawnMeshAsset(name: "JapaneseTeaHouse") { try JapaneseGardenGenerators.japaneseTeaHouse() }
            }
            assetCard(title: "Sakura Cherry Tree", subtitle: "Gnarled weeping Japanese cherry tree & pink blossoms", icon: "tree.fill", tint: .pink) {
                spawnMeshAsset(name: "SakuraCherryTree") { try JapaneseGardenGenerators.sakuraCherryTree() }
            }
        }
    }

    private var materialsGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PBR 2.0 Surface Presets (Applied to Active Object)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                ForEach(StudioMaterialPreset.allCases) { preset in
                    Button {
                        applyMaterialPreset(preset)
                        isPresented = false
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(preset.swatchColor)
                                .frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                            Text(preset.rawValue).font(.caption.weight(.semibold))
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            Text("Procedural Shader Node Presets (Live MSL + Baked PBR Maps)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                ForEach([
                    ("Marble", "marble", Color(red: 0.88, green: 0.86, blue: 0.83)),
                    ("Voronoi", "voronoi", Color(red: 0.22, green: 0.78, blue: 0.86)),
                    ("Wood Grain", "wood", Color(red: 0.52, green: 0.32, blue: 0.16)),
                    ("Brushed Metal", "brushedMetal", Color(red: 0.75, green: 0.78, blue: 0.82)),
                    ("Checker", "checker", Color(red: 0.45, green: 0.46, blue: 0.48))
                ], id: \.1) { item in
                    Button {
                        editorState.applyShaderNodePreset(item.1, bakeToMaterial: true)
                        isPresented = false
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(item.2.gradient)
                                .frame(width: 24, height: 24)
                            Text(item.0).font(.caption.weight(.semibold))
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var studiosGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One-Click Auto Studio Stage (Cyclorama + 3-Point Softboxes + Hero Camera)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                assetCard(title: "Bright Product Stage", subtitle: "Seamless white cyc + 3 softboxes + 50mm", icon: "camera.metering.center.weighted", tint: .blue) {
                    editorState.applyAutoStudioStage(style: .brightProduct)
                    isPresented = false
                }
                assetCard(title: "Dark Dramatic Stage", subtitle: "Charcoal cyc + warm key & cyan rim", icon: "sparkles.tv.fill", tint: .indigo) {
                    editorState.applyAutoStudioStage(style: .darkDramatic)
                    isPresented = false
                }
                assetCard(title: "Warm Gallery Stage", subtitle: "Limestone cyc + golden museum lighting", icon: "photo.artframe", tint: .orange) {
                    editorState.applyAutoStudioStage(style: .warmGallery)
                    isPresented = false
                }
            }

            Divider()

            Text("HDRI Environment Domes")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                studioCard(title: "Studio Softbox", subtitle: "Clean overhead & rim IBL", preset: .studio, bg: SIMD3<Double>(0.12, 0.125, 0.135), showSky: true, tint: .gray)
                studioCard(title: "Daylight Sky", subtitle: "Rayleigh sky + sun disc", preset: .daylight, bg: SIMD3<Double>(0.55, 0.70, 0.88), showSky: true, tint: .blue)
                studioCard(title: "Golden Sunset", subtitle: "Warm low horizon glow", preset: .sunset, bg: SIMD3<Double>(0.32, 0.16, 0.12), showSky: true, tint: .orange)
                studioCard(title: "Architectural Courtyard", subtitle: "Stone bounce + open zenith", preset: .courtyard, bg: SIMD3<Double>(0.24, 0.26, 0.30), showSky: true, tint: .yellow)
                studioCard(title: "Aurora Night Sky", subtitle: "Emerald-violet aurora + pinpoint starfield", preset: .auroraNight, bg: SIMD3<Double>(0.008, 0.015, 0.032), showSky: true, tint: .mint)
                studioCard(title: "Cosmic Nebula", subtitle: "Hubble magenta-gold-sapphire Milky Way sky", preset: .cosmicNebula, bg: SIMD3<Double>(0.006, 0.006, 0.018), showSky: true, tint: .purple)
                studioCard(title: "Martian Dust Sky", subtitle: "Ochre Mars dust horizon & blue solar Mie halo", preset: .marsDustSky, bg: SIMD3<Double>(0.42, 0.16, 0.07), showSky: true, tint: .orange)
                studioCard(title: "Emerald Canopy", subtitle: "Sunlit Pacific Northwest dappled forest dome", preset: .emeraldForest, bg: SIMD3<Double>(0.08, 0.22, 0.08), showSky: true, tint: .green)
                studioCard(title: "Alpine Dawn", subtitle: "Rose-gold Himalayan alpenglow mountain sunrise", preset: .alpineDawn, bg: SIMD3<Double>(0.54, 0.30, 0.36), showSky: true, tint: .pink)
                studioCard(title: "Imperial Dusk", subtitle: "Royal indigo & copper twilight with evening stars", preset: .imperialTwilight, bg: SIMD3<Double>(0.10, 0.06, 0.20), showSky: true, tint: .indigo)
                studioCard(title: "Tropical Lagoon", subtitle: "Sunlit azure Caribbean sky & trade-wind cumulus", preset: .tropicalLagoon, bg: SIMD3<Double>(0.24, 0.62, 0.94), showSky: true, tint: .cyan)
                studioCard(title: "Cyber Storm", subtitle: "Blade-Runner violet storm clouds & neon lightning", preset: .cyberRainStorm, bg: SIMD3<Double>(0.08, 0.06, 0.20), showSky: true, tint: .purple)
                studioCard(title: "Andean Cloud Sea", subtitle: "Machu Picchu summit sunrise above golden cloud sea", preset: .andeanCloudSea, bg: SIMD3<Double>(0.36, 0.54, 0.82), showSky: true, tint: .mint)
                studioCard(title: "Sahara Dunes", subtitle: "Radiant golden-hour amber-copper desert horizon", preset: .goldenSaharaDunes, bg: SIMD3<Double>(0.78, 0.44, 0.20), showSky: true, tint: .orange)
                studioCard(title: "Pandora Twilight", subtitle: "Bioluminescent violet-teal sky & giant gas moon", preset: .bioluminescentTwilight, bg: SIMD3<Double>(0.08, 0.14, 0.30), showSky: true, tint: .purple)
                studioCard(title: "Coral Atoll", subtitle: "Crystal-clear Polynesian turquoise lagoon zenith", preset: .sunlitCoralAtoll, bg: SIMD3<Double>(0.18, 0.62, 0.94), showSky: true, tint: .cyan)
                studioCard(title: "Snowy Mountain Peak", subtitle: "Crisp Himalayan bluebird zenith & 22° ice halo", preset: .snowyMountainPeak, bg: SIMD3<Double>(0.36, 0.58, 0.92), showSky: true, tint: .blue)
                studioCard(title: "Enchanted Biolum Forest", subtitle: "Twilight forest canopy, cyan mist & firefly orbs", preset: .enchantedBiolumForest, bg: SIMD3<Double>(0.02, 0.10, 0.14), showSky: true, tint: .mint)
                studioCard(title: "Key / Fill / Rim", subtitle: "Dramatic 3-point cyclorama", preset: .keyFillRim, bg: SIMD3<Double>(0.08, 0.085, 0.10), showSky: false, tint: .indigo)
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

    private func discoverExamples() -> [ExampleGalleryEntry] {
        let descriptions: [String: (title: String, subtitle: String)] = [
            "GrandBlenderParityShowcaseAtelier": ("Procedural Studio Showcase", "Example scene (15 Live Modifiers · 14 C++20 Sculpt Brushes · 8 Constraints · 20 Geometry Nodes · Post-Render Node Compositor · Live AOV Passes · 278 MCP Tools!): Procedural Helix Spline, Spiked Torus & Grassy Grid Geometry Nodes, Live CSG Boolean, Sculpted Jade Mandala, Particle Embers & Teal-and-Orange Composited Beauty + Albedo/Normal/Depth AOVs!"),
            "SculptedMandalaPorcelainAtelier": ("Sculpted Mandala & Clay Atelier (V9.4)", "69th Showcase — BLENDER SCULPTING PARITY (14 C++20 Pro Brushes · N-Fold Radial Symmetry · 5 Global Mesh Filters · 274 MCP Tools!): 8-Fold Radial Mandala Sculpted Jade Vessel, Twist-Vortex Bronze Totem, Snake-Hook Crowned Porcelain Bust, Cloth-Fold Draped Marble & Surface-Noise Basalt Relic!"),
            "EnchantedSplineMeadowFountain": ("Enchanted Spline Garden & Particle Fountain (V9.3)", "68th Showcase — BLENDER CURVES, HAIR/FUR & PARTICLE PARITY (15 Live Modifiers · 272 MCP Tools!): Watertight 3D Beveled Spline Ribbon Arches, Procedural Groomed Emerald Meadow Grass & Fur Topiary (Hair/Fur Modifier), Live Ballistic Crystal Water Fountain & Rising Golden Embers (Particle Emitter Modifier) + Follow-Path Camera!"),
            "KineticOrreryTrackedCameraStudio": ("Kinetic Orrery & Live Tracked Camera (V9.2)", "67th Showcase — BLENDER ANIMATION CONSTRAINTS & F-CURVE PARITY (268 MCP Tools!): Live Orbit-Around Crystal Planets, Copy-Location Halo Ring, Track-To Hero Camera & Spotlight locked onto orbiting worlds, plus Cyclic F-Curve Graph Editor motion!"),
            "EditModeCrystalSculptureStudio": ("Edit-Mode & Proportional Sculpting Studio (V9.1)", "66th Showcase — BLENDER EDIT-MODE & PROPORTIONAL PARITY (263 MCP Tools!): Proportional-Edited Wave Canopy (Smooth/Sphere Falloff), Spike-Poked Starburst Geodesic Crystal, To-Sphere Circularized Vessel, Shrink/Fatten Ribbed Sculpture & Symmetrized Architectural Wing!"),
            "NonDestructiveModifierAtelier": ("Non-Destructive Modifier Atelier (V9.0)", "65th Showcase — BLENDER MODIFIER PARITY (13 Live Non-Destructive Modifiers!): Live Cross-Object CSG Boolean Sculpture, Architectural Wireframe Strut Cage, Helical Screw Spire, Laplacian-Smoothed Displace Totem & Voxel-Remeshed Decimated Form!"),
            "KewCrystalConservatoryAbyssalAquarium": ("Kew Crystal Conservatory & Jellyfish Sanctuary (V8.5)", "64th Showcase (256 Native MCP Tools 2⁸ Milestone · 68 3D Metal Shaders · 3-Mode Interactive Studio Previewer & 4-Up Cinema Lookboard!): Victorian Wrought-Iron & Crystal Botanical Conservatory housing floating Bioluminescent Moon-Jellyfish, Hanging Botanical Planters & 2×2 Cinema Lookboard!"),
            "HimalayanMatterhornStupaGondola": ("Himalayan Stupa & Alpine Gondola (V8.4)", "63rd Showcase — 250+ NATIVE MCP TOOLS GRAND MILESTONE (252 MCP Tools · 66 3D Shaders · 20 HDRI Domes!): Crisp Snowy Mountain Peak Sky (22° Ice Halo), Boudhanath Golden Stupa in Tibetan Mandala Gold, 5-Element Prayer Flag Canopy, Glacier Blue Ice Crevasse Ridge & Swiss Panoramic Cable Car!"),
            "SamarkandSilkRoadMoonPalace": ("Samarkand Silk Road Moon Palace (V8.3)", "62nd Showcase (248 Native MCP Tools · 64 3D Shaders · 20 HDRI Domes Milestone!): Enchanted Biolum Forest Sky, Timurid Turquoise-Domed Iwan Palace, Hand-Knotted Persian Silk Carpets, Catenary Festoon Lantern Garlands & Bioluminescent Mycelium Mushroom Grove!"),
            "BoraBoraCoralAtollBungalows": ("Bora Bora Coral Atoll Resort (V8.1)", "61st Showcase (244 Native MCP Tools · 62 3D Shaders · 14-Core Parallel HDRI Engine!): Sunlit Coral Atoll Sky, Overwater Thatch Bungalow Pier, Crystal Lagoon Caustics, Columnar Basalt Peak & Florentine 24k Gold Leaf"),
            "PandoraFloatingCrystalCitadel": ("Pandora Floating Crystal Citadel (V8.0)", "60TH GRAND MILESTONE SHOWCASE (240 Native MCP Tools · 60 3D Metal Shaders · 18 HDRI Domes!): Bioluminescent Twilight Sky & Giant Moon, Levitating Crystal Citadel with 60th Shader Galaxy Nebula Crystal, Sky Island Archipelago & Royal Damask Silk!"),
            "NeuschwansteinWinterFairytale": ("Neuschwanstein Winter Castle (V7.9)", "59th Showcase (236 Native MCP Tools · 58 3D Shaders · 1-Click Master Light Scaler!): Alpine Fairytale Castle Spires, Frosted Snow Sparkle, Bavarian Tudor Timber Gatehouse & Snowy Pine Forest"),
            "KyotoSakuraTeahouseKoiBridge": ("Kyoto Sakura Teahouse (V7.8)", "58th Showcase (232 Native MCP Tools · 56 3D Shaders · 1-Click Purge UI!): Rose-Gold Spring Dawn, Lakeside Zen Teahouse with 9th Self-Illuminated Shoji Lattice, Sakura Blossom Grove & Moon Bridge"),
            "PetraRoseCityTreasuryCanyon": ("Petra Rose-City Treasury (V7.7)", "57th Showcase (228 Native MCP Tools · 54 3D Shaders · 16 HDRI Domes!): Golden Sahara Dunes Sky, Al-Khazneh Petra Treasury, Siq Canyon Cliffs, Wind Sand Ripples, Karnak Hieroglyphs & Silk-Road Caravan Tent"),
            "MachuPicchuAndeanCondorTemple": ("Machu Picchu Sun Temple (V7.6)", "56th Showcase (224 Native MCP Tools · 52 3D Shaders · 16 HDRI Domes!): Andean Cloud Sea Sunrise, Curved Inca Sun Temple, Polygonal Granite Ashlar, Rope Bridge & Woven Alpaca Tapestry"),
            "ParisianAstralPortalEiffel": ("Parisian Astral Portal & Eiffel (V7.5)", "55TH GRAND MILESTONE SHOWCASE (220 Native MCP Tools · 50 3D Metal Shaders · 14 HDRI Domes!): Champ de Mars Twilight, Parisian Eiffel Tower, Gilded Art-Nouveau Astral Portal & 50th Shader Quantum Aurora Core"),
            "VenetianCarnivalGondolaPiazza": ("Venetian Grand Canal Palazzo (V7.4)", "54th Showcase (216 Native MCP Tools · 48 3D Shaders · 4K UHD 1-Click Beauty Snap!): Golden-Hour Grand Canal, Gothic Fresco Palazzi, San Marco Bell Campanile & Hand-Blown Murano Swirl Glass"),
            "CyberRainStormSkyline": ("Cyber Rainstorm Skyline (V7.3)", "53rd Showcase (212 Native MCP Tools · 46 3D Shaders · 1-Click Quick-Material Bar!): Blade-Runner Neon Storm HDRI, Maglev Cyber Monorail, Titanium Hex Armor, Neon Rain Curtain Glass & Holo Billboard Tower"),
            "DutchWindmillTulipCanals": ("Dutch Windmill & Tulip Canals (V7.2)", "52nd Showcase (208 Native MCP Tools · 44 3D Shaders · 14 HDRI Domes!): Tropical Lagoon Sky, Kinderdijk Dutch Windmill, Lagoon Caustic Water, Petra Carved Roman Aqueduct & Vibrant Tulip Fields"),
            "GoldenGateTwilightBay": ("Golden Gate Twilight Bay (V7.1)", "51st Showcase (204 Native MCP Tools · 42 3D Shaders · 3× Faster Voronoi Bump!): Imperial Twilight Dusk, Twin-Tower Suspension Bridge, Verdigris Patina Copper Gate, Edo Seigaiha Silk & Crystal Fountain"),
            "TajMahalAlpenglowPalace": ("Taj Mahal Alpenglow Palace (V7.0)", "50TH FLAGSHIP SHOWCASE (200 Native MCP Tools · 40 3D Metal Shaders · 12 HDRI Domes!): Rose-Gold Alpine Dawn, Taj Mahal Onion-Dome Mausoleum, Ming Cloisonné, Lapis Starfield & Imperial Crown"),
            "SwissAlpineChaletMotorcycle": ("Swiss Alpine Chalet & Moto (V6.9)", "49th Showcase (192 MCP Tools · 38 3D Shaders!): Hand-Scraped Alpine Oak Chalet, Quilted Leather Café Racer Motorcycle & Twilight Matterhorn Peaks"),
            "AtlantisBioluminescentTemple": ("Atlantis Bioluminescent Temple (V6.8)", "48th Showcase (188 MCP Tools · 36 3D Shaders · 3× Faster Voronoi Bump!): Sunken Atlantean Trident Temple, Black Fire-Opal Guardian Dragon & Glowing Bio-Coral Reef"),
            "SantoriniSunsetVilla": ("Santorini Sunset Villa (V6.7)", "47th Showcase (184 Native MCP Tools · 34 Built-In 3D Shaders!): Cycladic Domed Villa, Terracotta Barrel Tiles, Royal Baroque State Coach & Golden Hour Aegean Sea"),
            "KintsugiCelestialSanctuary": ("Kintsugi Celestial Sanctuary (V6.6)", "46th Showcase (180 Native MCP Tools · 32 Built-In 3D Shaders!): Japanese Kintsugi Gold Porcelain, Self-Illuminated Arcane Runes, Brass Astrolabe & Parisian Carousel"),
            "EmeraldForestVikingFjord": ("Emerald Forest Viking Fjord (V6.5)", "45th Showcase (30 3D Shaders · 176 MCP Tools!): Sunlit Emerald Canopy HDRI, Dragon-Prow Viking Longship, Stave Mead Hall, Emerald Moss, Celtic Knotwork & Mother-of-Pearl"),
            "RedPlanetColonyOutpost": ("Red Planet Colony Outpost (V6.4)", "44th Showcase (172 MCP Tools · 10 HDRI Domes · 27 3D Shaders!): Martian Dust Sky, Cracked Earth regolith, Mars Habitat Dome & Heavy Exo-Mech Walker"),
            "NeoTokyoCyberAlley": ("Neo-Tokyo Cyber Alley (V6.3)", "43rd Showcase (25 3D Shaders · 168 MCP Tools!): Self-Illuminated Cyber Neon Matrix towers, Holographic Prism Hover-Bike & Street Ramen Kiosk"),
            "GatsbyJazzLounge": ("Gatsby Jazz Lounge (V6.2)", "42nd Showcase: Art-Deco Gatsby Fan walls, Wurlitzer Neon Jukebox, Brass-Horn Gramophone, Italian Chrome Espresso Machine & 6-Point Starburst"),
            "VolcanicMayanSanctuary": ("Volcanic Mayan Sanctuary (V6.1)", "41st Showcase: Self-Illuminated Volcanic Magma River (obsidianLava), Chichen Itza Pyramid (aztecCarving), Moonlight Teal LUT & 1024px Nebula"),
            "AlhambraZelligeCourtyard": ("Alhambra Zellige Courtyard (V6.0)", "40th Flagship Showcase (160 MCP Tools · 20 3D Shaders · 8 Film LUTs!): Moroccan Zellige pool, Art-Nouveau Gazebo, Moon Bridge & 6-Point Starburst"),
            "NotreDamePipeOrgan": ("Notre-Dame Pipe Organ (V5.9)", "39th Showcase: Real Colored Stained-Glass Caustic Shadows, Grand Cathedral Pipe Organ, Rose Window, Cashmere Knit & Cobblestone"),
            "ArcticAirshipGalleon": ("Arctic Airship & Galleon (V5.8)", "38th Showcase: 1024px Aurora Borealis, Gold Filigree steampunk airship, Treasure Galleon & Glacial Cracked Ice"),
            "CelestialHarpObservatory": ("Celestial Harp Observatory (V5.7)", "37th Showcase (150 MCP Tools!): Gilded concert harp, copper observatory dome, Tiffany lamp & Hubble Nebula"),
            "CosmicBiplaneOdyssey": ("Cosmic Biplane Odyssey (V5.6)", "36th Showcase! Aerobatic crimson biplane soaring beneath MacPoly's Hubble Cosmic Nebula sky dome & Tiffany lantern"),
            "VictorianClocktowerFog": ("Victorian Clocktower Fog (V5.5)", "35th Showcase! Glowing Big Ben clock tower, 1920s heritage streetcar, wet cobblestone & river mist"),
            "LunarCraterOutpost": ("Lunar Crater Outpost (V5.4)", "34th Showcase! Artemis lunar rover, gold-foil satellite with circuit solar wings, habitat dome & Earthrise"),
            "SamuraiDojoArmory": ("Samurai Dojo Armory (V5.3)", "33rd Showcase! Hand-forged Damascus steel katana, antique library globe, jade tea & Kodak 2383 moonlight"),
            "DeepSeaBathysphere": ("Deep-Sea Bathysphere (V5.2)", "Abyssal research submersible, bioluminescent coral reefs, sunken stained-glass ruins & turquoise fog"),
            "VersaillesCrystalBallroom": ("Versailles Crystal Ballroom (V5.1)", "Sparkling crystal chandelier, carved marble fireplace, walnut bookshelves, grand piano & Kodak 2383 grade"),
            "CappadociaSunriseBalloons": ("Cappadocia Sunrise Fleet (V5.0)", "30th Showcase! Glowing SSS hot-air balloon fleet over sandstone mesas, rippled river & sunrise mist"),
            "SaharaOasisTwilight": ("Sahara Oasis Twilight", "Gold-capped monumental pyramid, twin granite obelisks, rippled Nile pool & anamorphic torches"),
            "AlpineExpressViaduct": ("Alpine Express Viaduct", "Steam locomotive, 5-arch stone viaduct, V4.8 rippled sunset lake & hammered-brass headlamp flare"),
            "ArtDecoStarportNoir": ("Art-Deco Starport Noir", "1930s chrome retro rocket, stepped glowing skyscrapers, aurora sky & anamorphic plasma flare"),
            "MediterraneanSailingSunset": ("Mediterranean Sailing Sunset", "Backlit SSS sailing yacht, timber harbor pier, lighthouse & V4.6 Anamorphic Cinema Glare"),
            "StradivariusLuthierAtelier": ("Stradivarius & Aurora Atelier", "Arched Cremona violin, Pernambuco bow, SSS beeswax candle & Arctic Aurora starfield sky"),
            "LeicaOpticalAtelier": ("Leica Optical Atelier", "Satin-titanium & 2×2 twill carbon rangefinder camera, iridescent multi-coated cinema lenses & AgX bokeh"),
            "HighlandCastleKeep": ("Highland Castle Keep", "3D ashlar-stone masonry keep, spire turrets, loch causeway bridge & AgX twilight mist"),
            "HypercarStudioReveal": ("Hypercar Studio Reveal (AgX)", "AgX Cinema Filmic tone-mapped clearcoat concept hypercar, forged rims & softbox ribbons"),
            "JadeTeaCeremony": ("Jade Tea Ceremony (SSS)", "Backlit Subsurface Scattering Imperial Jade teapot, beeswax candles & 85mm bokeh"),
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
                let pngURL = dir.appendingPathComponent("\(stem).png")
                let preview = fm.fileExists(atPath: pngURL.path) ? pngURL : nil
                let meta = descriptions[stem] ?? (stem, "MacPoly Studio example project")
                results.append(ExampleGalleryEntry(id: stem, title: meta.title, subtitle: meta.subtitle, packageURL: url, previewURL: preview))
            }
        }
        let preferredOrder = [
            "BoraBoraCoralAtollBungalows", "PandoraFloatingCrystalCitadel", "NeuschwansteinWinterFairytale", "KyotoSakuraTeahouseKoiBridge", "PetraRoseCityTreasuryCanyon", "MachuPicchuAndeanCondorTemple", "ParisianAstralPortalEiffel", "VenetianCarnivalGondolaPiazza", "CyberRainStormSkyline", "DutchWindmillTulipCanals", "GoldenGateTwilightBay", "TajMahalAlpenglowPalace", "SwissAlpineChaletMotorcycle", "AtlantisBioluminescentTemple", "SantoriniSunsetVilla", "KintsugiCelestialSanctuary", "EmeraldForestVikingFjord", "RedPlanetColonyOutpost", "NeoTokyoCyberAlley", "GatsbyJazzLounge", "VolcanicMayanSanctuary", "AlhambraZelligeCourtyard", "NotreDamePipeOrgan", "ArcticAirshipGalleon", "CelestialHarpObservatory", "CosmicBiplaneOdyssey", "VictorianClocktowerFog", "LunarCraterOutpost", "SamuraiDojoArmory", "DeepSeaBathysphere", "VersaillesCrystalBallroom", "CappadociaSunriseBalloons", "SaharaOasisTwilight", "AlpineExpressViaduct", "ArtDecoStarportNoir", "MediterraneanSailingSunset", "StradivariusLuthierAtelier", "LeicaOpticalAtelier", "HighlandCastleKeep", "HypercarStudioReveal", "JadeTeaCeremony", "KyotoAutumnTemple", "BotanicalConservatory", "RenaissanceCathedral", "CoastalLighthouseStorm", "ConcertGrandPiano", "GrandChessAtelier", "IridescentArtGallery", "MidCenturyLounge", "VenetianCanalBridge", "CosmicObservatory", "JewelersAtelier", "MistyLanternGarden", "CinematicWatchMacro", "SciFiSpacecraft", "MechanicalShowcase", "ModernPavilion",
            "AlpineLandscape", "ArticulatedRobot", "SculptedVaseStudio",
            "PhysicsDominoDrop", "Windmill", "StarterProp"
        ]
        return results.sorted { a, b in
            let ia = preferredOrder.firstIndex(of: a.id) ?? 999
            let ib = preferredOrder.firstIndex(of: b.id) ?? 999
            return ia != ib ? ia < ib : a.title < b.title
        }
    }

    private var examplesGalleryGrid: some View {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allEntries = discoverExamples()
        let entries = q.isEmpty ? allEntries : allEntries.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) || $0.id.lowercased().contains(q)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(entries.count) Curated Studio Showcases")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Click any scene to open live in MacPoly")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if entries.isEmpty {
                Text("No matching .macpoly example scenes found.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 215), spacing: 14)], spacing: 14) {
                    ForEach(entries) { entry in
                        Button {
                            NSDocumentController.shared.openDocument(withContentsOf: entry.packageURL, display: true) { _, _, _ in }
                            isPresented = false
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                if let pURL = entry.previewURL, let nsImg = NSImage(contentsOf: pURL) {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .aspectRatio(16.0 / 10.0, contentMode: .fill)
                                        .frame(height: 124)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                } else {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.14))
                                        .frame(height: 124)
                                        .overlay(Image(systemName: "cube.transparent").font(.title).foregroundStyle(.secondary))
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(entry.subtitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                .padding(.horizontal, 3)
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(8)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func assetCard(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func studioCard(title: String, subtitle: String, preset: EnvironmentPreset, bg: SIMD3<Double>, showSky: Bool, tint: Color) -> some View {
        Button {
            var env = editorState.snapshot.environment
            env.preset = preset
            env.backgroundColor = bg
            env.hdriVisibleInBackground = showSky
            _ = editorState.commit(.updateEnvironment(env))
            isPresented = false
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "sun.max.fill").font(.title3).foregroundStyle(tint)
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Prop Spawners

    private func spawnMeshAsset(name: String, build: () throws -> MeshHandle) {
        if let mesh = try? build() {
            let obj = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: editorState.snapshot.rootCollectionID,
                kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [nil, nil, nil]))
            )
            _ = editorState.commit(.addObject(object: obj, mesh: mesh, meshName: "\(name)Mesh"))
        }
        isPresented = false
    }

    private func spawnBeveledCrate() {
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
        isPresented = false
    }

    private func spawnSculptStone() {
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
        isPresented = false
    }

    private func spawnScatterTerrain() {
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
        isPresented = false
    }

    private func spawnRiggedArm() {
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
        isPresented = false
    }

    private func applyMaterialPreset(_ preset: StudioMaterialPreset) {
        let mat = preset.apply(to: MaterialResource(name: preset.rawValue))
        _ = editorState.commit(.createMaterial(material: mat))
        if let activeID = editorState.selection.activeObjectID,
           case .mesh = editorState.snapshot.objects[activeID]?.kind {
            _ = editorState.commit(.assignMaterial(objectID: activeID, slotIndex: 0, materialID: mat.id))
        }
    }
}
