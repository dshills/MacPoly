import Foundation
import simd
import PolyCore
import PolyGeometry

/// Deterministic geometry fingerprints for every public procedural generator.
/// Golden values in `GeneratorGoldenFingerprints.swift` were recorded from the V9.5 sources
/// (commit 2483f88) so refactors can prove byte-identical mesh output.
enum GeneratorGoldenHarness {
    static func fingerprint(_ mesh: MeshHandle) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        @inline(__always) func mix(_ v: UInt64) {
            var x = v
            for _ in 0..<8 {
                h ^= x & 0xff
                h = h &* 0x100000001b3
                x >>= 8
            }
        }
        let verts = mesh.vertices
        var indexByID: [UInt64: UInt64] = [:]
        indexByID.reserveCapacity(verts.count)
        mix(UInt64(verts.count))
        for (i, v) in verts.enumerated() {
            indexByID[v.id] = UInt64(i)
            mix(v.position.x.bitPattern)
            mix(v.position.y.bitPattern)
            mix(v.position.z.bitPattern)
        }
        let faces = mesh.faces
        let corners = mesh.corners
        mix(UInt64(faces.count))
        for f in faces {
            mix(UInt64(f.cornerCount))
            mix(UInt64(f.materialSlot))
            mix(UInt64(f.flags))
            for k in 0..<Int(f.cornerCount) {
                let c = corners[Int(f.cornerStart) + k]
                mix(indexByID[c.vertexID] ?? UInt64.max)
                mix(UInt64(c.uv.x.bitPattern))
                mix(UInt64(c.uv.y.bitPattern))
            }
        }
        return "v=\(verts.count) f=\(faces.count) h=" + String(h, radix: 16)
    }

    static func computeAll() -> [String: String] {
        var out: [String: String] = [:]
        func record(_ name: String, _ make: () throws -> MeshHandle) {
            do {
                out[name] = fingerprint(try make())
            } catch {
                out[name] = "error: \(error)"
            }
        }
        func recordResult(_ name: String, _ make: () -> Result<MeshHandle, PolyCoreError>) {
            switch make() {
            case .success(let mesh): out[name] = fingerprint(mesh)
            case .failure(let error): out[name] = "error: \(error)"
            }
        }
        record("AcousticInstrumentGenerators.concertGrandPiano") { try AcousticInstrumentGenerators.concertGrandPiano() }
        record("AcousticInstrumentGenerators.pianoBench") { try AcousticInstrumentGenerators.pianoBench() }
        record("AlpineFairytaleGenerators.fairytaleCastleSpire") { try AlpineFairytaleGenerators.fairytaleCastleSpire() }
        record("AlpineFairytaleGenerators.snowyPineTree") { try AlpineFairytaleGenerators.snowyPineTree() }
        record("AncientCivilizationsGenerators.mayanTemplePyramid") { try AncientCivilizationsGenerators.mayanTemplePyramid() }
        record("AncientCivilizationsGenerators.vintageGramophone") { try AncientCivilizationsGenerators.vintageGramophone() }
        record("AncientMonumentGenerators.ancientObelisk") { try AncientMonumentGenerators.ancientObelisk() }
        record("AncientMonumentGenerators.steppedPyramid") { try AncientMonumentGenerators.steppedPyramid() }
        record("AndeanSanctuaryGenerators.incaSunTemple") { try AndeanSanctuaryGenerators.incaSunTemple() }
        record("AndeanSanctuaryGenerators.suspensionRopeBridge") { try AndeanSanctuaryGenerators.suspensionRopeBridge() }
        record("ArchitecturalBridgeGenerator.archedBridge") { try ArchitecturalBridgeGenerator.archedBridge() }
        record("ArchitecturalBridgeGenerator.gondolaBoat") { try ArchitecturalBridgeGenerator.gondolaBoat() }
        record("ArchitecturalBridgeGenerator.lanternPost") { try ArchitecturalBridgeGenerator.lanternPost() }
        record("ArchitecturalGenerators.flutedColumn") { try ArchitecturalGenerators.flutedColumn() }
        record("ArchitecturalGenerators.proceduralTree") { try ArchitecturalGenerators.proceduralTree() }
        record("ArchitecturalGenerators.spiralStaircase") { try ArchitecturalGenerators.spiralStaircase() }
        record("ArtDecoMetropolisGenerators.artDecoSkyscraper") { try ArtDecoMetropolisGenerators.artDecoSkyscraper() }
        record("ArtDecoMetropolisGenerators.retroRocketShip") { try ArtDecoMetropolisGenerators.retroRocketShip() }
        record("AtlantisSanctuaryGenerators.atlantisTridentTemple") { try AtlantisSanctuaryGenerators.atlantisTridentTemple() }
        record("AtlantisSanctuaryGenerators.guardianDragonStatue") { try AtlantisSanctuaryGenerators.guardianDragonStatue() }
        record("AutomotiveDesignGenerators.alloyWheel") { try AutomotiveDesignGenerators.alloyWheel() }
        record("AutomotiveDesignGenerators.conceptSupercar") { try AutomotiveDesignGenerators.conceptSupercar() }
        record("BotanicalConservatoryGenerators.ornatePlanter") { try BotanicalConservatoryGenerators.ornatePlanter() }
        record("BotanicalConservatoryGenerators.tieredFountain") { try BotanicalConservatoryGenerators.tieredFountain() }
        record("CathedralHeritageGenerators.gothicRoseWindow") { try CathedralHeritageGenerators.gothicRoseWindow() }
        record("CathedralHeritageGenerators.grandPipeOrgan") { try CathedralHeritageGenerators.grandPipeOrgan() }
        record("CoastalLighthouseGenerator.cliffIsland") { try CoastalLighthouseGenerator.cliffIsland() }
        record("CoastalLighthouseGenerator.lighthouseTower") { try CoastalLighthouseGenerator.lighthouseTower() }
        record("CyberMetropolisGenerators.cyberMonorailTrain") { try CyberMetropolisGenerators.cyberMonorailTrain() }
        record("CyberMetropolisGenerators.holoBillboardTower") { try CyberMetropolisGenerators.holoBillboardTower() }
        record("CyberpunkMetropolisGenerators.cyberKiosk") { try CyberpunkMetropolisGenerators.cyberKiosk() }
        record("CyberpunkMetropolisGenerators.hoverBike") { try CyberpunkMetropolisGenerators.hoverBike() }
        record("DeepSeaExplorationGenerators.bathysphereSubmersible") { try DeepSeaExplorationGenerators.bathysphereSubmersible() }
        record("DeepSeaExplorationGenerators.coralReefCluster") { try DeepSeaExplorationGenerators.coralReefCluster() }
        record("DesertWondersGenerators.desertCaravanTent") { try DesertWondersGenerators.desertCaravanTent() }
        record("DesertWondersGenerators.petraTreasuryFacade") { try DesertWondersGenerators.petraTreasuryFacade() }
        record("GoldenAgeAtelierGenerators.tiffanyLamp") { try GoldenAgeAtelierGenerators.tiffanyLamp() }
        record("GoldenAgeAtelierGenerators.vintageBiplane") { try GoldenAgeAtelierGenerators.vintageBiplane() }
        record("GoldenAgeTransportGenerators.swissChalet") { try GoldenAgeTransportGenerators.swissChalet() }
        record("GoldenAgeTransportGenerators.vintageMotorcycle") { try GoldenAgeTransportGenerators.vintageMotorcycle() }
        record("GrandV8WondersGenerators.floatingCrystalCitadel") { try GrandV8WondersGenerators.floatingCrystalCitadel() }
        record("GrandV8WondersGenerators.floatingSkyIslandRock") { try GrandV8WondersGenerators.floatingSkyIslandRock() }
        record("GrandV8WondersGenerators.grandColosseumArena") { try GrandV8WondersGenerators.grandColosseumArena() }
        record("GrandWondersGenerators.imperialLanternGate") { try GrandWondersGenerators.imperialLanternGate() }
        record("GrandWondersGenerators.royalCrownJewel") { try GrandWondersGenerators.royalCrownJewel() }
        record("GrandWondersGenerators.suspensionBridge") { try GrandWondersGenerators.suspensionBridge() }
        record("GrandWondersGenerators.tajMahalPavilion") { try GrandWondersGenerators.tajMahalPavilion() }
        record("HimalayanAlpineGenerators.alpineCableCar") { try HimalayanAlpineGenerators.alpineCableCar() }
        record("HimalayanAlpineGenerators.himalayanStupa") { try HimalayanAlpineGenerators.himalayanStupa() }
        record("JapaneseArchitectureGenerators.pagodaRoof") { try JapaneseArchitectureGenerators.pagodaRoof() }
        record("JapaneseArchitectureGenerators.toriiGate") { try JapaneseArchitectureGenerators.toriiGate() }
        record("JapaneseGardenGenerators.japaneseTeaHouse") { try JapaneseGardenGenerators.japaneseTeaHouse() }
        record("JapaneseGardenGenerators.sakuraCherryTree") { try JapaneseGardenGenerators.sakuraCherryTree() }
        record("JazzAgeAtelierGenerators.classicEspressoMachine") { try JazzAgeAtelierGenerators.classicEspressoMachine() }
        record("JazzAgeAtelierGenerators.vintageJukebox") { try JazzAgeAtelierGenerators.vintageJukebox() }
        record("MaritimeFantasyGenerators.medievalGalleon") { try MaritimeFantasyGenerators.medievalGalleon() }
        record("MaritimeFantasyGenerators.steampunkAirship") { try MaritimeFantasyGenerators.steampunkAirship() }
        record("MaritimeVesselGenerators.harborPier") { try MaritimeVesselGenerators.harborPier() }
        record("MaritimeVesselGenerators.sailingYacht") { try MaritimeVesselGenerators.sailingYacht() }
        record("MarsFrontierGenerators.marsHabitatDome") { try MarsFrontierGenerators.marsHabitatDome() }
        record("MarsFrontierGenerators.mechWalker") { try MarsFrontierGenerators.mechWalker() }
        record("MasterCraftGenerators.antiqueGlobe") { try MasterCraftGenerators.antiqueGlobe() }
        record("MasterCraftGenerators.katanaSword") { try MasterCraftGenerators.katanaSword() }
        record("MedievalArchitectureGenerators.battlementWall") { try MedievalArchitectureGenerators.battlementWall() }
        record("MedievalArchitectureGenerators.castleTower") { try MedievalArchitectureGenerators.castleTower() }
        record("MediterraneanHeritageGenerators.baroqueCarriage") { try MediterraneanHeritageGenerators.baroqueCarriage() }
        record("MediterraneanHeritageGenerators.mediterraneanVilla") { try MediterraneanHeritageGenerators.mediterraneanVilla() }
        record("MonumentalEngineeringGenerators.crystalFountain") { try MonumentalEngineeringGenerators.crystalFountain() }
        record("MonumentalEngineeringGenerators.dutchWindmill") { try MonumentalEngineeringGenerators.dutchWindmill() }
        record("MythicLandmarkGenerators.crystalAstralPortal") { try MythicLandmarkGenerators.crystalAstralPortal() }
        record("MythicLandmarkGenerators.eiffelIronTower") { try MythicLandmarkGenerators.eiffelIronTower() }
        record("MythicRelicGenerators.celestialAstrolabe") { try MythicRelicGenerators.celestialAstrolabe() }
        record("MythicRelicGenerators.victorianCarousel") { try MythicRelicGenerators.victorianCarousel() }
        record("NordicFantasyGenerators.nordicMeadHall") { try NordicFantasyGenerators.nordicMeadHall() }
        record("NordicFantasyGenerators.vikingLongship") { try NordicFantasyGenerators.vikingLongship() }
        record("OpticalEquipmentGenerators.cameraLens") { try OpticalEquipmentGenerators.cameraLens() }
        record("OpticalEquipmentGenerators.vintageCamera") { try OpticalEquipmentGenerators.vintageCamera() }
        record("OrbitalAerospaceGenerators.lunarRover") { try OrbitalAerospaceGenerators.lunarRover() }
        record("OrbitalAerospaceGenerators.orbitalSatellite") { try OrbitalAerospaceGenerators.orbitalSatellite() }
        record("PalaceAtelierGenerators.grandBookshelf") { try PalaceAtelierGenerators.grandBookshelf() }
        record("PalaceAtelierGenerators.ornateFireplace") { try PalaceAtelierGenerators.ornateFireplace() }
        record("ParametricMeshGenerators.helixSpring") { try ParametricMeshGenerators.helixSpring() }
        record("ParametricMeshGenerators.mechanicalGear") { try ParametricMeshGenerators.mechanicalGear() }
        record("ParametricMeshGenerators.roundedBox") { try ParametricMeshGenerators.roundedBox() }
        record("ParametricMeshGenerators.studioCyclorama") { try ParametricMeshGenerators.studioCyclorama() }
        record("PastoralWondersGenerators.romanAqueduct") { try PastoralWondersGenerators.romanAqueduct() }
        record("PastoralWondersGenerators.tulipFlowerBed") { try PastoralWondersGenerators.tulipFlowerBed() }
        record("PrecisionStructuralGenerators.archway") { try PrecisionStructuralGenerators.archway() }
        record("PrecisionStructuralGenerators.facetedGemstone") { try PrecisionStructuralGenerators.facetedGemstone() }
        record("PrecisionStructuralGenerators.geodesicDome") { try PrecisionStructuralGenerators.geodesicDome() }
        record("ProductDesignGenerators.midCenturyChair") { try ProductDesignGenerators.midCenturyChair() }
        record("ProductDesignGenerators.pendantLamp") { try ProductDesignGenerators.pendantLamp() }
        record("ProductDesignGenerators.wineGlass") { try ProductDesignGenerators.wineGlass() }
        record("RailwayHeritageGenerators.steamLocomotive") { try RailwayHeritageGenerators.steamLocomotive() }
        record("RailwayHeritageGenerators.stoneViaduct") { try RailwayHeritageGenerators.stoneViaduct() }
        record("RoyalPavilionGenerators.artNouveauGazebo") { try RoyalPavilionGenerators.artNouveauGazebo() }
        record("RoyalPavilionGenerators.japanesePagodaBridge") { try RoyalPavilionGenerators.japanesePagodaBridge() }
        record("RoyalPavilionGenerators.studioCycloramaBackdrop") { try RoyalPavilionGenerators.studioCycloramaBackdrop() }
        record("SculpturalAtelierGenerators.ceramicTeapot") { try SculpturalAtelierGenerators.ceramicTeapot() }
        record("SculpturalAtelierGenerators.pillarCandle") { try SculpturalAtelierGenerators.pillarCandle() }
        record("SilkRoadFantasyGenerators.fantasyMushroomTree") { try SilkRoadFantasyGenerators.fantasyMushroomTree() }
        record("SilkRoadFantasyGenerators.orientalPalace") { try SilkRoadFantasyGenerators.orientalPalace() }
        record("SteampunkAviationGenerators.hotAirBalloon") { try SteampunkAviationGenerators.hotAirBalloon() }
        record("SteampunkAviationGenerators.ornateChandelier") { try SteampunkAviationGenerators.ornateChandelier() }
        record("StringInstrumentGenerators.classicalViolin") { try StringInstrumentGenerators.classicalViolin() }
        record("StringInstrumentGenerators.violinBow") { try StringInstrumentGenerators.violinBow() }
        record("SymphonyAtelierGenerators.concertHarp") { try SymphonyAtelierGenerators.concertHarp() }
        record("SymphonyAtelierGenerators.observatoryDome") { try SymphonyAtelierGenerators.observatoryDome() }
        record("TerrainGenerator.generate") { try TerrainGenerator.generate() }
        record("TropicalClassicalGenerators.polynesianOverwaterBungalow") { try TropicalClassicalGenerators.polynesianOverwaterBungalow() }
        record("TropicalClassicalGenerators.romanTriumphalArch") { try TropicalClassicalGenerators.romanTriumphalArch() }
        record("VenetianHeritageGenerators.grandBellCampanile") { try VenetianHeritageGenerators.grandBellCampanile() }
        record("VenetianHeritageGenerators.venetianPalazzoFacade") { try VenetianHeritageGenerators.venetianPalazzoFacade() }
        record("VictorianAbyssalGenerators.deepSeaJellyfish") { try VictorianAbyssalGenerators.deepSeaJellyfish() }
        record("VictorianAbyssalGenerators.victorianConservatory") { try VictorianAbyssalGenerators.victorianConservatory() }
        record("VictorianHeritageGenerators.clockTower") { try VictorianHeritageGenerators.clockTower() }
        record("VictorianHeritageGenerators.vintageStreetcar") { try VictorianHeritageGenerators.vintageStreetcar() }

        // Hair & particle builders: serial (<128) and parallel (>=128) element counts.
        let emitter = MeshHandle.cube()
        for count in [24, 300] {
            recordResult("HairStrandBuilder.generateStrands.count\(count)") {
                HairStrandBuilder.generateStrands(on: emitter, count: count, keepBaseMesh: false)
            }
            for preset in ParticlePresetKind.allCases {
                recordResult("ParticleEmitterBuilder.\(preset).count\(count)") {
                    ParticleEmitterBuilder.generateParticles(from: emitter, preset: preset, count: count)
                }
            }
        }
        return out
    }
}
