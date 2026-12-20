#!/usr/bin/env python3
"""Generates MacPoly's curated showcase examples via `macpoly mcp`:
1. Examples/MechanicalShowcase.macpoly (+ .usdz + 64-spp Path-Traced .png)
2. Examples/SculptedVaseStudio.macpoly (+ .usdz + 64-spp Path-Traced .png)
3. Examples/PhysicsDominoDrop.macpoly  (+ .usdz + 64-spp Path-Traced .png)
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXAMPLES = os.path.join(ROOT, "Examples")
MACPOLY = os.environ.get(
    "MACPOLY_BIN",
    os.path.join(ROOT, ".build/DerivedData/Build/Products/Release/macpoly"),
)


def run_mcp_session(title: str, calls: list[tuple[str, dict]]):
    reqs = [
        {
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "protocolVersion": "2025-03-26",
                "clientInfo": {"name": "MacPolyExamplesGenerator", "version": "2.4"},
            },
        }
    ]
    for idx, (tool_name, args) in enumerate(calls, start=2):
        reqs.append(
            {
                "jsonrpc": "2.0",
                "id": idx,
                "method": "tools/call",
                "params": {"name": tool_name, "arguments": args},
            }
        )
    payload = "\n".join(json.dumps(r) for r in reqs) + "\n"
    proc = subprocess.run([MACPOLY, "mcp"], input=payload, text=True, capture_output=True)
    if proc.returncode != 0:
        print(f"[{title}] Process failed ({proc.returncode}): {proc.stderr}", file=sys.stderr)
        sys.exit(1)
    for line in proc.stdout.strip().splitlines():
        msg = json.loads(line)
        rid = msg.get("id")
        if "error" in msg:
            print(f"[{title}] JSON-RPC error id={rid}: {msg['error']}", file=sys.stderr)
            sys.exit(1)
        res = msg.get("result", {})
        if res.get("isError"):
            print(f"[{title}] Tool error id={rid}: {res}", file=sys.stderr)
            sys.exit(1)
        if rid and rid == len(reqs):
            print(f"[{title}] OK -> {res['content'][0]['text']}")


def build_mechanical_showcase():
    macpoly_path = os.path.join(EXAMPLES, "MechanicalShowcase.macpoly")
    usdz_path = os.path.join(EXAMPLES, "MechanicalShowcase.usdz")
    png_path = os.path.join(EXAMPLES, "MechanicalShowcase.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "MechanicalShowcase"}),
        ("material_create", {"name": "AnodizedTitanium", "baseColor": [0.58, 0.62, 0.68, 1.0], "metallic": 0.92, "roughness": 0.28}),
        ("material_create", {"name": "MachinedGold", "baseColor": [0.95, 0.72, 0.24, 1.0], "metallic": 0.96, "roughness": 0.18}),
        ("material_create", {"name": "ClearcoatCrimson", "baseColor": [0.68, 0.04, 0.06, 1.0], "metallic": 0.12, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.05}),
        ("material_create", {"name": "SapphireGlass", "baseColor": [0.22, 0.64, 0.98, 1.0], "metallic": 0.0, "roughness": 0.06, "transmission": 0.88, "ior": 1.52}),
        ("object_add_rounded_box", {"name": "ChassisBase", "width": 2.4, "height": 0.42, "depth": 1.6, "bevelRadius": 0.14, "segments": 4, "translation": [0.0, 0.21, 0.0], "material": "AnodizedTitanium"}),
        ("object_add_gear", {"name": "PrecisionGear", "teeth": 18, "outerRadius": 0.62, "innerRadius": 0.48, "thickness": 0.22, "boreRadius": 0.18, "translation": [-0.46, 0.53, 0.08], "material": "MachinedGold"}),
        ("object_add_helix", {"name": "CoilSpring", "radius": 0.24, "pitch": 0.22, "turns": 4.0, "wireRadius": 0.042, "translation": [0.62, 0.42, 0.22], "material": "ClearcoatCrimson"}),
        ("object_add_primitive", {"kind": "cube", "name": "TwistedCrystal", "size": [0.46, 1.15, 0.46], "translation": [0.18, 0.99, -0.26], "material": "SapphireGlass"}),
        ("modifier_add", {"object": "TwistedCrystal", "kind": "subdivide", "levels": 2}),
        ("modifier_add", {"object": "TwistedCrystal", "kind": "simpleDeform", "deformMode": "twist", "axis": "y", "angleDegrees": 150.0}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("animation_create_turntable", {"mode": "spinObject", "object": "PrecisionGear", "frameCount": 72, "fps": 24, "clipName": "GearDrive360"}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("MechanicalShowcase", calls)


def build_sculpted_vase_studio():
    macpoly_path = os.path.join(EXAMPLES, "SculptedVaseStudio.macpoly")
    usdz_path = os.path.join(EXAMPLES, "SculptedVaseStudio.usdz")
    png_path = os.path.join(EXAMPLES, "SculptedVaseStudio.png")
    vase_profile = [
        [0.0, 0.0],
        [0.36, 0.0],
        [0.42, 0.14],
        [0.52, 0.32],
        [0.58, 0.52],
        [0.54, 0.76],
        [0.40, 0.98],
        [0.27, 1.16],
        [0.24, 1.32],
        [0.33, 1.48],
        [0.29, 1.52],
        [0.20, 1.32],
        [0.22, 1.10],
    ]
    calls = [
        ("scene_new", {"template": "empty", "name": "SculptedVaseStudio"}),
        ("material_create", {"name": "BurnishedBronze", "baseColor": [0.76, 0.50, 0.24, 1.0], "metallic": 0.92, "roughness": 0.22}),
        ("material_create", {"name": "WalnutPlinth", "baseColor": [0.22, 0.12, 0.07, 1.0], "metallic": 0.0, "roughness": 0.38, "clearcoat": 0.55, "clearcoatRoughness": 0.16}),
        ("object_add_rounded_box", {"name": "GalleryPlinth", "width": 2.4, "height": 0.28, "depth": 1.8, "bevelRadius": 0.07, "segments": 3, "translation": [0.0, 0.14, 0.0], "material": "WalnutPlinth"}),
        ("object_add_lathe", {"name": "ArtisanVase", "profile": vase_profile, "radialSegments": 48, "capEnds": True, "translation": [0.0, 0.28, -0.22]}),
        ("uv_smart_unwrap", {"object": "ArtisanVase", "angleThresholdDegrees": 55.0, "textureSize": 1024}),
        ("shader_nodes_create_preset", {"preset": "marble", "name": "CarraraMarble", "resolution": 512, "object": "ArtisanVase"}),
        ("modifier_add", {"object": "ArtisanVase", "kind": "subdivide", "levels": 1}),
        ("modifier_add", {"object": "ArtisanVase", "kind": "displace", "strength": 0.014, "noiseScale": 5.5, "octaves": 3, "seed": 77}),
        ("object_add_3d_text", {"name": "StudioPlaque", "text": "MACPOLY", "heightMeters": 0.22, "depth": 0.07, "bevelSize": 0.008, "translation": [-0.08, 0.28, 0.56], "rotationDegrees": [0.0, 0.0, 0.0], "material": "BurnishedBronze"}),
        ("studio_stage_scene", {"style": "warmGallery", "includeCyclorama": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("SculptedVaseStudio", calls)


def build_physics_domino_drop():
    macpoly_path = os.path.join(EXAMPLES, "PhysicsDominoDrop.macpoly")
    usdz_path = os.path.join(EXAMPLES, "PhysicsDominoDrop.usdz")
    png_path = os.path.join(EXAMPLES, "PhysicsDominoDrop.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "PhysicsDominoDrop"}),
        ("material_create", {"name": "CobaltCeramic", "baseColor": [0.06, 0.24, 0.76, 1.0], "metallic": 0.1, "roughness": 0.15, "clearcoat": 1.0, "clearcoatRoughness": 0.06}),
        ("material_create", {"name": "AmberGloss", "baseColor": [0.92, 0.44, 0.05, 1.0], "metallic": 0.15, "roughness": 0.16, "clearcoat": 0.9, "clearcoatRoughness": 0.06}),
        ("material_create", {"name": "ChromeSphere", "baseColor": [0.88, 0.90, 0.94, 1.0], "metallic": 0.98, "roughness": 0.08}),
        ("material_create", {"name": "EmeraldSilk", "baseColor": [0.04, 0.46, 0.32, 1.0], "metallic": 0.0, "roughness": 0.55, "sheenColor": [0.35, 0.85, 0.65], "sheenRoughness": 0.35}),
        ("object_add_rounded_box", {"name": "DropBlockA", "width": 0.68, "height": 0.68, "depth": 0.68, "bevelRadius": 0.09, "segments": 4, "translation": [-0.62, 1.65, 0.25], "rotationDegrees": [18.0, 22.0, -12.0], "material": "CobaltCeramic"}),
        ("object_add_rounded_box", {"name": "DropBlockB", "width": 0.62, "height": 0.62, "depth": 0.62, "bevelRadius": 0.09, "segments": 4, "translation": [0.58, 1.95, 0.12], "rotationDegrees": [-15.0, 35.0, 20.0], "material": "AmberGloss"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "ObstaclePedestal", "radius": 0.48, "translation": [0.0, 0.48, -0.35], "material": "ChromeSphere"}),
        ("object_add_primitive", {"kind": "plane", "name": "SilkDrape", "width": 2.0, "depth": 2.0, "segX": 18, "segZ": 18, "translation": [0.0, 1.15, -0.35], "material": "EmeraldSilk"}),
        ("physics_simulate_cloth", {"object": "SilkDrape", "wind": [0.8, 0.0, 1.2], "steps": 95, "stiffness": 0.90, "groundY": 0.02, "pinTopFraction": 0.0}),
        ("physics_simulate_rigid_bodies", {"objects": ["DropBlockA", "DropBlockB"], "staticObjects": ["ObstaclePedestal"], "groundY": 0.0, "frameCount": 72, "fps": 24, "restitution": 0.45, "friction": 0.5, "clipName": "RigidDropBake"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "frame": 16, "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("PhysicsDominoDrop", calls)


def build_modern_pavilion():
    macpoly_path = os.path.join(EXAMPLES, "ModernPavilion.macpoly")
    usdz_path = os.path.join(EXAMPLES, "ModernPavilion.usdz")
    png_path = os.path.join(EXAMPLES, "ModernPavilion.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "ModernPavilion"}),
        ("material_create", {"name": "TravertineStone", "baseColor": [0.84, 0.79, 0.71, 1.0], "metallic": 0.0, "roughness": 0.62}),
        ("material_create", {"name": "BrushedBrass", "baseColor": [0.88, 0.68, 0.28, 1.0], "metallic": 0.94, "roughness": 0.22}),
        ("material_create", {"name": "DarkSlate", "baseColor": [0.16, 0.17, 0.20, 1.0], "metallic": 0.05, "roughness": 0.35, "clearcoat": 0.4, "clearcoatRoughness": 0.15}),
        ("material_create", {"name": "OliveBark", "baseColor": [0.28, 0.19, 0.12, 1.0], "metallic": 0.0, "roughness": 0.88}),
        ("material_create", {"name": "CypressFoliage", "baseColor": [0.16, 0.44, 0.20, 1.0], "metallic": 0.0, "roughness": 0.68}),
        ("material_create", {"name": "ReflectiveWater", "baseColor": [0.12, 0.42, 0.56, 1.0], "metallic": 0.0, "roughness": 0.04, "transmission": 0.75, "ior": 1.33}),
        # Stepped travertine & slate courtyard terrace
        ("object_add_rounded_box", {"name": "TerraceDeck", "width": 7.4, "height": 0.36, "depth": 5.6, "bevelRadius": 0.06, "segments": 3, "translation": [0.0, 0.18, 0.0], "material": "DarkSlate"}),
        ("object_add_rounded_box", {"name": "ReflectingPool", "width": 2.4, "height": 0.06, "depth": 3.4, "bevelRadius": 0.02, "segments": 2, "translation": [2.0, 0.37, 0.2], "material": "ReflectiveWater"}),
        # Upper mezzanine canopy slab
        ("object_add_rounded_box", {"name": "RoofCanopy", "width": 5.2, "height": 0.28, "depth": 4.2, "bevelRadius": 0.05, "segments": 2, "translation": [-0.9, 3.70, -0.3], "material": "TravertineStone"}),
        # 4 classical fluted travertine columns supporting the canopy
        ("object_add_fluted_column", {"name": "ColumnFL", "height": 3.2, "radius": 0.22, "fluteCount": 20, "translation": [-3.0, 0.36, 1.3], "material": "TravertineStone"}),
        ("object_add_fluted_column", {"name": "ColumnBL", "height": 3.2, "radius": 0.22, "fluteCount": 20, "translation": [-3.0, 0.36, -1.9], "material": "TravertineStone"}),
        ("object_add_fluted_column", {"name": "ColumnBR", "height": 3.2, "radius": 0.22, "fluteCount": 20, "translation": [1.1, 0.36, -1.9], "material": "TravertineStone"}),
        ("object_add_fluted_column", {"name": "ColumnFR", "height": 3.2, "radius": 0.22, "fluteCount": 20, "translation": [1.1, 0.36, 1.3], "material": "TravertineStone"}),
        # Hero brass spiral staircase ascending neatly under the pavilion canopy
        ("object_add_spiral_staircase", {"name": "PavilionStaircase", "stepCount": 14, "totalHeight": 2.45, "outerRadius": 1.15, "innerRadius": 0.20, "totalTurns": 1.0, "includeHandrail": True, "translation": [-0.95, 0.36, -0.3], "material": "BrushedBrass"}),
        # Sculptural procedural courtyard tree beside the reflecting pool (clearing roof canopy)
        ("object_add_procedural_tree", {"name": "CourtyardTree", "height": 3.4, "trunkRadius": 0.15, "branchDepth": 2, "seed": 707, "translation": [2.75, 0.36, -1.65], "barkMaterial": "OliveBark", "foliageMaterial": "CypressFoliage"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("animation_create_turntable", {"mode": "orbitCamera", "frameCount": 72, "fps": 24, "elevationDegrees": 16.0, "clipName": "PavilionOrbit360"}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "StudioStage_HeroCamera", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("ModernPavilion", calls)


def build_alpine_landscape():
    macpoly_path = os.path.join(EXAMPLES, "AlpineLandscape.macpoly")
    usdz_path = os.path.join(EXAMPLES, "AlpineLandscape.usdz")
    png_path = os.path.join(EXAMPLES, "AlpineLandscape.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "AlpineLandscape"}),
        ("material_create", {"name": "AlpineMeadow", "baseColor": [0.16, 0.34, 0.14, 1.0], "metallic": 0.0, "roughness": 0.88}),
        ("material_create", {"name": "GraniteRock", "baseColor": [0.30, 0.29, 0.32, 1.0], "metallic": 0.02, "roughness": 0.80}),
        ("material_create", {"name": "GlacierSnow", "baseColor": [0.92, 0.94, 0.98, 1.0], "metallic": 0.0, "roughness": 0.45}),
        ("material_create", {"name": "GlacialWater", "baseColor": [0.08, 0.36, 0.56, 1.0], "metallic": 0.0, "roughness": 0.04, "transmission": 0.72, "ior": 1.33}),
        ("material_create", {"name": "PineBark", "baseColor": [0.24, 0.15, 0.09, 1.0], "metallic": 0.0, "roughness": 0.90}),
        ("material_create", {"name": "PineNeedles", "baseColor": [0.09, 0.28, 0.13, 1.0], "metallic": 0.0, "roughness": 0.75}),
        ("object_add_terrain", {"name": "AlpineRange", "style": "alpinePeaks", "width": 12.0, "depth": 12.0, "maxHeight": 3.4, "resolution": 72, "seed": 421, "skirtBase": True, "valleyMaterial": "AlpineMeadow", "rockMaterial": "GraniteRock", "snowMaterial": "GlacierSnow"}),
        # Reflective glacial lake filling the carved foreground valley
        ("object_add_rounded_box", {"name": "GlacialLake", "width": 5.2, "height": 0.18, "depth": 4.4, "bevelRadius": 0.04, "segments": 2, "translation": [0.7, 0.22, 2.2], "material": "GlacialWater"}),
        # Cluster of procedural alpine trees along the shoreline
        ("object_add_procedural_tree", {"name": "PineA", "height": 1.65, "trunkRadius": 0.07, "branchDepth": 2, "seed": 101, "translation": [-2.6, 0.32, 2.8], "barkMaterial": "PineBark", "foliageMaterial": "PineNeedles"}),
        ("object_add_procedural_tree", {"name": "PineB", "height": 1.35, "trunkRadius": 0.06, "branchDepth": 2, "seed": 202, "translation": [-1.8, 0.30, 3.6], "barkMaterial": "PineBark", "foliageMaterial": "PineNeedles"}),
        ("object_add_procedural_tree", {"name": "PineC", "height": 1.50, "trunkRadius": 0.065, "branchDepth": 2, "seed": 303, "translation": [3.2, 0.35, 2.6], "barkMaterial": "PineBark", "foliageMaterial": "PineNeedles"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("AlpineLandscape", calls)


def build_articulated_robot():
    macpoly_path = os.path.join(EXAMPLES, "ArticulatedRobot.macpoly")
    usdz_path = os.path.join(EXAMPLES, "ArticulatedRobot.usdz")
    png_path = os.path.join(EXAMPLES, "ArticulatedRobot.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "ArticulatedRobot"}),
        ("material_create", {"name": "PedestalObsidian", "baseColor": [0.12, 0.13, 0.16, 1.0], "metallic": 0.65, "roughness": 0.22, "clearcoat": 0.8, "clearcoatRoughness": 0.08}),
        ("object_add_rounded_box", {"name": "StagePedestal", "width": 1.6, "height": 0.18, "depth": 1.6, "bevelRadius": 0.06, "segments": 4, "translation": [0.0, -0.09, 0.0], "material": "PedestalObsidian"}),
        ("rig_add_articulated_character", {"name": "MacPolyBot", "height": 1.85, "pose": "heroWave"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("ArticulatedRobot", calls)


def build_cinematic_watch_macro():
    macpoly_path = os.path.join(EXAMPLES, "CinematicWatchMacro.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CinematicWatchMacro.usdz")
    png_path = os.path.join(EXAMPLES, "CinematicWatchMacro.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "CinematicWatchMacro"}),
        ("material_create", {"name": "WatchTitanium", "baseColor": [0.74, 0.77, 0.82, 1.0], "metallic": 0.95, "roughness": 0.20}),
        ("material_create", {"name": "RoseGold", "baseColor": [0.94, 0.66, 0.50, 1.0], "metallic": 0.96, "roughness": 0.16}),
        ("material_create", {"name": "DialObsidian", "baseColor": [0.04, 0.05, 0.08, 1.0], "metallic": 0.2, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.04}),
        ("material_create", {"name": "RubyJewel", "baseColor": [0.82, 0.04, 0.14, 1.0], "metallic": 0.0, "roughness": 0.05, "clearcoat": 1.0, "emissive": [0.22, 0.02, 0.05]}),
        ("material_create", {"name": "LumeCyan", "baseColor": [0.4, 0.95, 1.0, 1.0], "metallic": 0.0, "roughness": 0.12, "emissive": [0.35, 0.88, 1.0]}),
        ("material_create", {"name": "LeatherStrap", "baseColor": [0.16, 0.09, 0.06, 1.0], "metallic": 0.0, "roughness": 0.62}),
        # Sculpted horology case & obsidian skeleton dial plate
        ("object_add_primitive", {"kind": "torus", "name": "TitaniumBezel", "majorRadius": 1.05, "minorRadius": 0.15, "majorSegments": 48, "minorSegments": 20, "translation": [0.0, 0.24, 0.0], "material": "WatchTitanium"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "CaseBack", "radius": 1.08, "height": 0.22, "segments": 48, "translation": [0.0, 0.11, 0.0], "material": "DialObsidian"}),
        # Upper & lower lugs / leather strap tails
        ("object_add_rounded_box", {"name": "StrapTop", "width": 0.92, "height": 0.14, "depth": 1.4, "bevelRadius": 0.05, "segments": 3, "translation": [0.0, 0.09, -1.62], "material": "LeatherStrap"}),
        ("object_add_rounded_box", {"name": "StrapBot", "width": 0.92, "height": 0.14, "depth": 1.4, "bevelRadius": 0.05, "segments": 3, "translation": [0.0, 0.09, 1.62], "material": "LeatherStrap"}),
        # Crown winding gear on +X
        ("object_add_gear", {"name": "WindingCrown", "teeth": 14, "outerRadius": 0.19, "innerRadius": 0.15, "thickness": 0.14, "boreRadius": 0.0, "translation": [1.22, 0.20, 0.0], "rotationDegrees": [0.0, 0.0, 90.0], "material": "RoseGold"}),
        # Dual meshing skeleton tourbillon gears inside the dial
        ("object_add_gear", {"name": "MainWheel", "teeth": 22, "outerRadius": 0.54, "innerRadius": 0.44, "thickness": 0.07, "boreRadius": 0.16, "translation": [-0.22, 0.24, -0.06], "material": "RoseGold"}),
        ("object_add_gear", {"name": "EscapePinion", "teeth": 14, "outerRadius": 0.34, "innerRadius": 0.26, "thickness": 0.07, "boreRadius": 0.09, "translation": [0.40, 0.25, 0.18], "material": "WatchTitanium"}),
        # Ruby jewel bearing & balance hairspring coil
        ("object_add_primitive", {"kind": "uvSphere", "name": "RubyBearing", "radius": 0.09, "translation": [-0.22, 0.29, -0.06], "material": "RubyJewel"}),
        ("object_add_helix", {"name": "BalanceSpring", "radius": 0.16, "pitch": 0.045, "turns": 3.0, "wireRadius": 0.015, "translation": [0.40, 0.25, 0.18], "material": "RubyJewel"}),
        # Luminous watch hands
        ("object_add_rounded_box", {"name": "MinuteHand", "width": 0.065, "height": 0.025, "depth": 0.78, "bevelRadius": 0.008, "segments": 2, "translation": [0.16, 0.33, -0.18], "rotationDegrees": [0.0, -40.0, 0.0], "material": "LumeCyan"}),
        ("object_add_rounded_box", {"name": "HourHand", "width": 0.08, "height": 0.025, "depth": 0.52, "bevelRadius": 0.008, "segments": 2, "translation": [-0.14, 0.31, 0.10], "rotationDegrees": [0.0, 55.0, 0.0], "material": "RoseGold"}),
        # Glowing background bokeh accents behind the watch to showcase 7-blade cinema aperture bokeh!
        ("object_add_primitive", {"kind": "uvSphere", "name": "BokehOrb1", "radius": 0.12, "translation": [-1.8, 1.15, -2.8], "material": "LumeCyan"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "BokehOrb2", "radius": 0.10, "translation": [1.5, 1.35, -3.1], "material": "RubyJewel"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "BokehOrb3", "radius": 0.11, "translation": [0.2, 1.65, -3.6], "material": "LumeCyan"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("camera_frame_subject", {"name": "MacroBokehCam", "objects": ["TitaniumBezel", "MainWheel", "EscapePinion"], "azimuthDegrees": 26.0, "elevationDegrees": 34.0, "focalLengthMM": 85.0, "distanceScale": 2.3}),
        ("animation_create_turntable", {"mode": "spinObject", "object": "MainWheel", "frameCount": 72, "fps": 24, "clipName": "TourbillonDrive"}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "MacroBokehCam", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "apertureFStop": 2.2, "focusDistance": 4.9, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CinematicWatchMacro", calls)


def build_scifi_spacecraft():
    macpoly_path = os.path.join(EXAMPLES, "SciFiSpacecraft.macpoly")
    usdz_path = os.path.join(EXAMPLES, "SciFiSpacecraft.usdz")
    stl_path = os.path.join(EXAMPLES, "SciFiSpacecraft.stl")
    png_path = os.path.join(EXAMPLES, "SciFiSpacecraft.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "SciFiSpacecraft"}),
        ("material_create", {"name": "HullWhite", "baseColor": [0.84, 0.87, 0.92, 1.0], "metallic": 0.45, "roughness": 0.20, "clearcoat": 0.9, "clearcoatRoughness": 0.06}),
        ("material_create", {"name": "CarbonArmor", "baseColor": [0.11, 0.13, 0.17, 1.0], "metallic": 0.72, "roughness": 0.26}),
        ("material_create", {"name": "SignalOrange", "baseColor": [0.94, 0.32, 0.04, 1.0], "metallic": 0.15, "roughness": 0.20, "clearcoat": 0.95}),
        ("material_create", {"name": "CanopyGlass", "baseColor": [0.14, 0.56, 0.96, 1.0], "metallic": 0.05, "roughness": 0.04, "transmission": 0.80, "ior": 1.54}),
        ("material_create", {"name": "IonGlow", "baseColor": [0.25, 0.88, 1.0, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [0.45, 1.6, 2.5]}),
        # Sculpted tapered interceptor fuselage
        ("object_add_rounded_box", {"name": "FuselageCore", "width": 0.96, "height": 0.56, "depth": 3.4, "bevelRadius": 0.18, "segments": 4, "translation": [0.0, 0.68, 0.0], "material": "HullWhite"}),
        ("modifier_add", {"object": "FuselageCore", "kind": "simpleDeform", "deformMode": "taper", "axis": "z", "factor": -0.52}),
        # Sleek flush nose cone
        ("object_add_primitive", {"kind": "cone", "name": "NoseCone", "radiusBottom": 0.24, "radiusTop": 0.03, "height": 1.15, "segments": 32, "translation": [0.0, 0.67, 2.02], "rotationDegrees": [90.0, 0.0, 0.0], "material": "SignalOrange"}),
        # Aerodynamic sapphire cockpit canopy dome
        ("object_add_rounded_box", {"name": "CockpitCanopy", "width": 0.46, "height": 0.30, "depth": 1.18, "bevelRadius": 0.13, "segments": 4, "translation": [0.0, 0.94, 0.35], "material": "CanopyGlass"}),
        # Symmetric swept delta wings (L & R)
        ("object_add_rounded_box", {"name": "DeltaWing_R", "width": 1.80, "height": 0.10, "depth": 1.38, "bevelRadius": 0.035, "segments": 3, "translation": [1.14, 0.60, -0.35], "rotationDegrees": [0.0, -24.0, -6.0], "material": "CarbonArmor"}),
        ("object_add_rounded_box", {"name": "DeltaWing_L", "width": 1.80, "height": 0.10, "depth": 1.38, "bevelRadius": 0.035, "segments": 3, "translation": [-1.14, 0.60, -0.35], "rotationDegrees": [0.0, 24.0, 6.0], "material": "CarbonArmor"}),
        # Symmetric wingtip orange vertical stabilizers (L & R)
        ("object_add_rounded_box", {"name": "WingFin_R", "width": 0.08, "height": 0.56, "depth": 0.80, "bevelRadius": 0.02, "segments": 2, "translation": [1.94, 0.76, -0.78], "rotationDegrees": [0.0, 0.0, -14.0], "material": "SignalOrange"}),
        ("object_add_rounded_box", {"name": "WingFin_L", "width": 0.08, "height": 0.56, "depth": 0.80, "bevelRadius": 0.02, "segments": 2, "translation": [-1.94, 0.76, -0.78], "rotationDegrees": [0.0, 0.0, 14.0], "material": "SignalOrange"}),
        # Twin rear thruster nacelles + glowing Ion Plasma cores (L & R)
        ("object_add_primitive", {"kind": "cylinder", "name": "ThrusterNacelle_R", "radius": 0.24, "height": 1.25, "segments": 28, "translation": [0.50, 0.66, -1.30], "rotationDegrees": [90.0, 0.0, 0.0], "material": "CarbonArmor"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "ThrusterNacelle_L", "radius": 0.24, "height": 1.25, "segments": 28, "translation": [-0.50, 0.66, -1.30], "rotationDegrees": [90.0, 0.0, 0.0], "material": "CarbonArmor"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "IonCore_R", "radius": 0.18, "height": 0.16, "segments": 24, "translation": [0.50, 0.66, -1.94], "rotationDegrees": [90.0, 0.0, 0.0], "material": "IonGlow"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "IonCore_L", "radius": 0.18, "height": 0.16, "segments": 24, "translation": [-0.50, 0.66, -1.94], "rotationDegrees": [90.0, 0.0, 0.0], "material": "IonGlow"}),
        # Forward twin plasma wing cannons (L & R)
        ("object_add_primitive", {"kind": "cylinder", "name": "WingCannon_R", "radius": 0.045, "height": 0.85, "segments": 16, "translation": [1.35, 0.56, 0.35], "rotationDegrees": [90.0, 0.0, 0.0], "material": "HullWhite"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "WingCannon_L", "radius": 0.045, "height": 0.85, "segments": 16, "translation": [-1.35, 0.56, 0.35], "rotationDegrees": [90.0, 0.0, 0.0], "material": "HullWhite"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("camera_frame_subject", {"name": "InterceptorCam", "azimuthDegrees": 42.0, "elevationDegrees": 26.0, "focalLengthMM": 50.0, "distanceScale": 2.65}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("export_stl", {"outputPath": stl_path, "unitScale": 40.0, "ascii": False, "allowLoss": ["all"], "overwrite": True}),
        ("render_frame", {"engine": "pathtracer", "camera": "InterceptorCam", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("SciFiSpacecraft", calls)


def build_misty_lantern_garden():
    macpoly_path = os.path.join(EXAMPLES, "MistyLanternGarden.macpoly")
    usdz_path = os.path.join(EXAMPLES, "MistyLanternGarden.usdz")
    png_path = os.path.join(EXAMPLES, "MistyLanternGarden.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "MistyLanternGarden"}),
        # Rich twilight Japanese garden PBR materials
        ("material_create", {"name": "TwilightWater", "baseColor": [0.02, 0.05, 0.09, 1.0], "metallic": 0.05, "roughness": 0.025, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "VermilionLacquer", "baseColor": [0.76, 0.12, 0.06, 1.0], "metallic": 0.04, "roughness": 0.24, "clearcoat": 0.65, "clearcoatRoughness": 0.12}),
        ("material_create", {"name": "DarkSlate", "baseColor": [0.09, 0.10, 0.12, 1.0], "metallic": 0.05, "roughness": 0.58}),
        ("material_create", {"name": "MossyGranite", "baseColor": [0.34, 0.36, 0.33, 1.0], "metallic": 0.0, "roughness": 0.78}),
        ("material_create", {"name": "GardenMoss", "baseColor": [0.10, 0.24, 0.12, 1.0], "metallic": 0.0, "roughness": 0.85}),
        ("material_create", {"name": "LanternFlame", "baseColor": [1.0, 0.72, 0.26, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [5.5, 2.5, 0.65]}),
        ("material_create", {"name": "MapleBark", "baseColor": [0.16, 0.11, 0.08, 1.0], "metallic": 0.0, "roughness": 0.86}),
        ("material_create", {"name": "AutumnMaple", "baseColor": [0.68, 0.14, 0.07, 1.0], "metallic": 0.0, "roughness": 0.65}),
        # Mirror-calm twilight reflecting pond stretching into the mist
        ("object_add_primitive", {"kind": "plane", "name": "KoiPond", "size": 36.0, "translation": [0.0, 0.0, -4.0], "material": "TwilightWater"}),
        # Mossy granite island for the foreground Stone Pagoda Lantern (Toro)
        ("object_add_rounded_box", {"name": "LanternIsland", "width": 1.55, "height": 0.26, "depth": 1.55, "bevelRadius": 0.12, "segments": 3, "translation": [-1.25, 0.06, 0.65], "material": "GardenMoss"}),
        # Stone Pagoda Lantern (stepped base + shaft + glowing firebox + flared pagoda roof + finial)
        ("object_add_rounded_box", {"name": "LanternPlinth", "width": 0.68, "height": 0.18, "depth": 0.68, "bevelRadius": 0.04, "segments": 2, "translation": [-1.25, 0.28, 0.65], "material": "MossyGranite"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "LanternPost", "radius": 0.14, "height": 0.72, "segments": 12, "translation": [-1.25, 0.72, 0.65], "material": "MossyGranite"}),
        ("object_add_rounded_box", {"name": "LanternPlatform", "width": 0.54, "height": 0.12, "depth": 0.54, "bevelRadius": 0.03, "segments": 2, "translation": [-1.25, 1.12, 0.65], "material": "MossyGranite"}),
        ("object_add_rounded_box", {"name": "LanternCoreGlow", "width": 0.30, "height": 0.36, "depth": 0.30, "bevelRadius": 0.04, "segments": 2, "translation": [-1.25, 1.36, 0.65], "material": "LanternFlame"}),
        ("object_add_primitive", {"kind": "cone", "name": "LanternRoof", "radiusBottom": 0.56, "radiusTop": 0.09, "height": 0.34, "segments": 8, "translation": [-1.25, 1.70, 0.65], "material": "MossyGranite"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "LanternFinial", "radius": 0.085, "translation": [-1.25, 1.91, 0.65], "material": "MossyGranite"}),
        # Classic Vermilion Torii Gate rising from the misty pond in mid-ground
        ("object_add_primitive", {"kind": "cylinder", "name": "ToriiBase_L", "radius": 0.24, "height": 0.44, "segments": 20, "translation": [-1.28, 0.18, -2.6], "material": "DarkSlate"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "ToriiBase_R", "radius": 0.24, "height": 0.44, "segments": 20, "translation": [1.28, 0.18, -2.6], "material": "DarkSlate"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "ToriiPillar_L", "radius": 0.17, "height": 3.25, "segments": 24, "translation": [-1.20, 1.75, -2.6], "rotationDegrees": [0.0, 0.0, -2.5], "material": "VermilionLacquer"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "ToriiPillar_R", "radius": 0.17, "height": 3.25, "segments": 24, "translation": [1.20, 1.75, -2.6], "rotationDegrees": [0.0, 0.0, 2.5], "material": "VermilionLacquer"}),
        ("object_add_rounded_box", {"name": "ToriiNukiBeam", "width": 3.25, "height": 0.22, "depth": 0.20, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 2.72, -2.6], "material": "VermilionLacquer"}),
        ("object_add_rounded_box", {"name": "ToriiKasagiBeam", "width": 3.95, "height": 0.28, "depth": 0.34, "bevelRadius": 0.04, "segments": 2, "translation": [0.0, 3.36, -2.6], "material": "VermilionLacquer"}),
        ("object_add_rounded_box", {"name": "ToriiRoofCap", "width": 4.15, "height": 0.14, "depth": 0.42, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 3.56, -2.6], "material": "DarkSlate"}),
        ("object_add_rounded_box", {"name": "ToriiPlaque", "width": 0.42, "height": 0.56, "depth": 0.10, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, 3.04, -2.56], "material": "DarkSlate"}),
        # Stepping stones leading across the mirror pond toward the Torii
        ("object_add_rounded_box", {"name": "StepStone1", "width": 0.72, "height": 0.14, "depth": 0.56, "bevelRadius": 0.06, "segments": 2, "translation": [0.20, 0.02, 1.45], "rotationDegrees": [0.0, 12.0, 0.0], "material": "MossyGranite"}),
        ("object_add_rounded_box", {"name": "StepStone2", "width": 0.66, "height": 0.14, "depth": 0.52, "bevelRadius": 0.06, "segments": 2, "translation": [-0.15, 0.02, 0.45], "rotationDegrees": [0.0, -8.0, 0.0], "material": "MossyGranite"}),
        ("object_add_rounded_box", {"name": "StepStone3", "width": 0.70, "height": 0.14, "depth": 0.54, "bevelRadius": 0.06, "segments": 2, "translation": [0.18, 0.02, -0.58], "rotationDegrees": [0.0, 6.0, 0.0], "material": "MossyGranite"}),
        ("object_add_rounded_box", {"name": "StepStone4", "width": 0.68, "height": 0.14, "depth": 0.52, "bevelRadius": 0.06, "segments": 2, "translation": [-0.08, 0.02, -1.55], "rotationDegrees": [0.0, -5.0, 0.0], "material": "MossyGranite"}),
        # Distant misty shore & autumn Japanese Maple trees veiled by height fog
        ("object_add_rounded_box", {"name": "FarShore_L", "width": 3.4, "height": 0.42, "depth": 2.6, "bevelRadius": 0.18, "segments": 3, "translation": [-3.2, 0.08, -4.6], "material": "GardenMoss"}),
        ("object_add_rounded_box", {"name": "FarShore_R", "width": 3.4, "height": 0.42, "depth": 2.6, "bevelRadius": 0.18, "segments": 3, "translation": [3.2, 0.08, -4.4], "material": "GardenMoss"}),
        ("object_add_procedural_tree", {"name": "MapleTree_L", "height": 3.6, "trunkRadius": 0.16, "branchDepth": 2, "seed": 404, "translation": [-3.0, 0.25, -4.4], "barkMaterial": "MapleBark", "foliageMaterial": "AutumnMaple"}),
        ("object_add_procedural_tree", {"name": "MapleTree_R", "height": 3.9, "trunkRadius": 0.17, "branchDepth": 2, "seed": 808, "translation": [2.9, 0.25, -4.2], "barkMaterial": "MapleBark", "foliageMaterial": "AutumnMaple"}),
        # Distant second Torii silhouette deeper in the fog for dramatic aerial perspective!
        ("object_add_primitive", {"kind": "cylinder", "name": "DistantTorii_L", "radius": 0.18, "height": 3.6, "segments": 16, "translation": [-1.25, 1.80, -8.5], "material": "VermilionLacquer"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "DistantTorii_R", "radius": 0.18, "height": 3.6, "segments": 16, "translation": [1.25, 1.80, -8.5], "material": "VermilionLacquer"}),
        ("object_add_rounded_box", {"name": "DistantToriiBeam", "width": 4.0, "height": 0.30, "depth": 0.36, "bevelRadius": 0.04, "segments": 2, "translation": [0.0, 3.55, -8.5], "material": "VermilionLacquer"}),
        # Distant misty mountain ridge silhouettes behind the pond
        ("object_add_terrain", {"name": "DistantRidge", "preset": "alpinePeaks", "size": 26.0, "heightScale": 4.5, "resolution": 40, "seed": 909, "translation": [0.0, -0.45, -16.5], "valleyMaterial": "DarkSlate", "cliffMaterial": "DarkSlate", "peakMaterial": "DarkSlate"}),
        # Twilight blue-hour sky + warm amber lantern point light + cool moonlight rim
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.04, 0.06, 0.12],
            "exposureStops": -0.40,
            "ambientIntensity": 0.24,
            "hdriRotationDegrees": 148.0,
            "hdriBackgroundBlur": 0.22,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "LanternWarmGlow", "kind": "point", "position": [-1.25, 1.38, 0.95], "color": [1.0, 0.56, 0.16], "intensity": 22.0, "range": 9.5, "castsShadows": True}),
        ("object_add_light", {"name": "MoonRimKey", "kind": "directional", "position": [6.0, 9.0, 6.0], "target": [0.0, 1.2, -2.6], "color": [0.55, 0.72, 1.0], "intensity": 1.35, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema"}),
        # V2.9 Physically-Based Exponential Height Fog hugging the pond and softening the distant Torii & mountains!
        ("configure_atmosphere", {
            "fogDensity": 0.088,
            "fogColor": [0.10, 0.16, 0.28],
            "fogHeightFalloff": 0.44,
            "fogBaseHeight": 0.10,
            "fogStartDistance": 2.2,
            "fogMaxOpacity": 0.86
        }),
        ("object_add_camera", {"name": "GardenHeroCam", "position": [1.10, 1.75, 5.95], "target": [-0.25, 1.65, -2.4], "focalLengthMM": 34.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "GardenHeroCam", "width": 960, "height": 600, "spp": 64, "bounces": 6, "denoise": True, "apertureFStop": 3.5, "focusDistance": 6.2, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("MistyLanternGarden", calls)


def build_jewelers_atelier():
    macpoly_path = os.path.join(EXAMPLES, "JewelersAtelier.macpoly")
    usdz_path = os.path.join(EXAMPLES, "JewelersAtelier.usdz")
    png_path = os.path.join(EXAMPLES, "JewelersAtelier.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "JewelersAtelier"}),
        # Luxury horology & gemology PBR 2.0 materials
        ("material_create", {"name": "RoyalVelvet", "baseColor": [0.05, 0.08, 0.16, 1.0], "metallic": 0.0, "roughness": 0.88, "sheenColor": [0.22, 0.34, 0.58], "sheenRoughness": 0.42}),
        ("material_create", {"name": "RoseGold18k", "baseColor": [0.95, 0.68, 0.52, 1.0], "metallic": 0.98, "roughness": 0.14}),
        ("material_create", {"name": "Platinum950", "baseColor": [0.88, 0.90, 0.94, 1.0], "metallic": 0.98, "roughness": 0.12}),
        ("material_create", {"name": "BrilliantDiamond", "baseColor": [0.98, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.012, "transmission": 0.96, "ior": 2.417, "dispersion": 0.92, "clearcoat": 1.0, "clearcoatRoughness": 0.01}),
        ("material_create", {"name": "RoyalSapphire", "baseColor": [0.08, 0.28, 0.92, 1.0], "metallic": 0.0, "roughness": 0.02, "transmission": 0.92, "ior": 1.77, "clearcoat": 1.0, "clearcoatRoughness": 0.015}),
        ("material_create", {"name": "PigeonBloodRuby", "baseColor": [0.90, 0.06, 0.18, 1.0], "metallic": 0.0, "roughness": 0.02, "transmission": 0.90, "ior": 1.77, "clearcoat": 1.0, "clearcoatRoughness": 0.015}),
        ("material_create", {"name": "EmeraldCutGreen", "baseColor": [0.06, 0.72, 0.34, 1.0], "metallic": 0.0, "roughness": 0.025, "transmission": 0.88, "ior": 1.58, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "CrystalClocheGlass", "baseColor": [0.95, 0.98, 1.0, 1.0], "metallic": 0.0, "roughness": 0.015, "transmission": 0.96, "ior": 1.48}),
        ("material_create", {"name": "IvoryMarble", "baseColor": [0.76, 0.72, 0.66, 1.0], "metallic": 0.0, "roughness": 0.32, "clearcoat": 0.25}),
        ("material_create", {"name": "WarmSparkle", "baseColor": [1.0, 0.86, 0.58, 1.0], "metallic": 0.0, "roughness": 0.1, "emissive": [1.6, 1.1, 0.45]}),
        # Royal navy velvet display plinth with brushed 18k Rose Gold trim ring
        ("object_add_primitive", {"kind": "cylinder", "name": "VelvetPlinth", "radius": 1.38, "height": 0.28, "segments": 48, "translation": [0.0, 0.14, 0.0], "material": "RoyalVelvet"}),
        ("object_add_primitive", {"kind": "torus", "name": "PlinthGoldTrim", "majorRadius": 1.39, "minorRadius": 0.032, "majorSegments": 64, "minorSegments": 16, "translation": [0.0, 0.28, 0.0], "material": "RoseGold18k"}),
        # Elevated velvet ring cushion + sculpted 18k Rose Gold Solitaire Ring holding the Hero Round Brilliant Diamond!
        ("object_add_rounded_box", {"name": "RingCushion", "width": 0.82, "height": 0.16, "depth": 0.82, "bevelRadius": 0.06, "segments": 3, "translation": [0.0, 0.35, 0.0], "material": "RoyalVelvet"}),
        ("object_add_primitive", {"kind": "torus", "name": "GoldRingBand", "majorRadius": 0.36, "minorRadius": 0.055, "majorSegments": 48, "minorSegments": 18, "translation": [0.0, 0.56, 0.0], "rotationDegrees": [72.0, 14.0, 0.0], "material": "RoseGold18k"}),
        ("object_add_gemstone", {"name": "HeroBrilliantDiamond", "cut": "brilliant", "radius": 0.32, "crownHeight": 0.13, "pavilionDepth": 0.28, "facets": 16, "restOnY0": False, "translation": [0.0, 0.92, -0.04], "rotationDegrees": [14.0, 18.0, 0.0], "material": "BrilliantDiamond"}),
        # Companion faceted gemstones resting gracefully on the velvet plinth
        ("object_add_gemstone", {"name": "RoyalSapphireGem", "cut": "emerald", "radius": 0.24, "crownHeight": 0.10, "pavilionDepth": 0.18, "restOnY0": True, "translation": [-0.72, 0.28, 0.46], "rotationDegrees": [0.0, 32.0, 0.0], "material": "RoyalSapphire"}),
        ("object_add_gemstone", {"name": "CrimsonRubyGem", "cut": "brilliant", "radius": 0.23, "crownHeight": 0.10, "pavilionDepth": 0.18, "facets": 16, "restOnY0": True, "translation": [0.76, 0.28, 0.40], "rotationDegrees": [0.0, -24.0, 0.0], "material": "PigeonBloodRuby"}),
        # Emerald Step-Cut Gem showcased INSIDE the thin-walled Crystal Geodesic Cloche Dome!
        ("object_add_gemstone", {"name": "EmeraldStepGem", "cut": "emerald", "radius": 0.20, "crownHeight": 0.09, "pavilionDepth": 0.16, "restOnY0": True, "translation": [-0.72, 0.28, -0.46], "rotationDegrees": [0.0, 48.0, 0.0], "material": "EmeraldCutGreen"}),
        ("object_add_geodesic_dome", {"name": "CrystalCloche", "radius": 0.44, "subdivisions": 2, "hemisphere": True, "wallThickness": 0.02, "translation": [-0.72, 0.28, -0.46], "material": "CrystalClocheGlass"}),
        # Classical Gothic Marble Showcase Archway framing the atelier behind the plinth
        ("object_add_archway", {"name": "AtelierGothicArch", "style": "gothic", "span": 2.1, "height": 2.35, "depth": 0.34, "archThickness": 0.22, "segments": 22, "translation": [0.0, 0.0, -1.75], "material": "IvoryMarble"}),
        # Warm bokeh accent orbs peeking through the Gothic arch opening for 7-blade cinema bokeh sparkle
        ("object_add_primitive", {"kind": "uvSphere", "name": "BokehGold1", "radius": 0.11, "translation": [-0.55, 1.35, -3.4], "material": "WarmSparkle"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "BokehGold2", "radius": 0.09, "translation": [0.60, 1.55, -3.6], "material": "WarmSparkle"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "BokehGold3", "radius": 0.10, "translation": [0.08, 1.85, -3.8], "material": "WarmSparkle"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("object_add_camera", {"name": "AtelierMacroCam", "position": [0.85, 1.58, 3.85], "target": [0.0, 0.88, -0.25], "focalLengthMM": 50.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "AtelierMacroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.4, "focusDistance": 4.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("JewelersAtelier", calls)


def build_cosmic_observatory():
    macpoly_path = os.path.join(EXAMPLES, "CosmicObservatory.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CosmicObservatory.usdz")
    png_path = os.path.join(EXAMPLES, "CosmicObservatory.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "CosmicObservatory"}),
        # Astral Observatory PBR 2.0 materials (including V3.1 Spectral Dispersion Prism Crystal!)
        ("material_create", {"name": "ObsidianFloor", "baseColor": [0.05, 0.06, 0.09, 1.0], "metallic": 0.15, "roughness": 0.16, "clearcoat": 0.85, "clearcoatRoughness": 0.06}),
        ("material_create", {"name": "StarlightMarble", "baseColor": [0.78, 0.76, 0.72, 1.0], "metallic": 0.0, "roughness": 0.34}),
        ("material_create", {"name": "AntiquedBrass", "baseColor": [0.88, 0.68, 0.30, 1.0], "metallic": 0.96, "roughness": 0.22}),
        ("material_create", {"name": "DomeCopper", "baseColor": [0.22, 0.44, 0.40, 1.0], "metallic": 0.78, "roughness": 0.30}),
        ("material_create", {"name": "AlpineCliff", "baseColor": [0.18, 0.20, 0.24, 1.0], "metallic": 0.0, "roughness": 0.82}),
        ("material_create", {"name": "SnowCap", "baseColor": [0.82, 0.88, 0.96, 1.0], "metallic": 0.0, "roughness": 0.55}),
        ("material_create", {"name": "AstralPrism", "baseColor": [0.96, 0.98, 1.0, 1.0], "metallic": 0.0, "roughness": 0.015, "transmission": 0.96, "ior": 2.417, "dispersion": 0.95, "clearcoat": 1.0, "clearcoatRoughness": 0.01}),
        ("material_create", {"name": "SunCoreGlow", "baseColor": [1.0, 0.78, 0.35, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [4.2, 2.4, 0.65]}),
        ("material_create", {"name": "NebulaCyan", "baseColor": [0.30, 0.88, 1.0, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [0.85, 2.4, 3.6]}),
        # Rocky mountain peaks receding into the twilight blue-hour mist
        ("object_add_terrain", {"name": "SummitMountains", "preset": "alpinePeaks", "size": 28.0, "heightScale": 4.8, "resolution": 44, "seed": 512, "translation": [0.0, -2.1, -12.0], "valleyMaterial": "AlpineCliff", "cliffMaterial": "AlpineCliff", "peakMaterial": "SnowCap"}),
        # Elevated circular obsidian & brass observatory terrace
        ("object_add_primitive", {"kind": "cylinder", "name": "ObservatoryDeck", "radius": 4.2, "height": 0.45, "segments": 48, "translation": [0.0, -0.22, 0.0], "material": "ObsidianFloor"}),
        ("object_add_primitive", {"kind": "torus", "name": "DeckBrassRing", "majorRadius": 4.22, "minorRadius": 0.07, "majorSegments": 64, "minorSegments": 16, "translation": [0.0, 0.01, 0.0], "material": "AntiquedBrass"}),
        # Rear Main Observatory Drum + Geodesic Verdigris Copper Dome + Brass Refracting Telescope
        ("object_add_primitive", {"kind": "cylinder", "name": "ObservatoryDrum", "radius": 2.05, "height": 1.75, "segments": 36, "translation": [-1.25, 0.87, -2.0], "material": "StarlightMarble"}),
        ("object_add_geodesic_dome", {"name": "ObservatoryDome", "radius": 2.08, "subdivisions": 2, "hemisphere": True, "wallThickness": 0.08, "translation": [-1.25, 1.72, -2.0], "material": "DomeCopper"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "TelescopeTube", "radius": 0.24, "height": 2.6, "segments": 24, "translation": [-0.35, 3.15, -1.65], "rotationDegrees": [0.0, 0.0, -48.0], "material": "AntiquedBrass"}),
        ("object_add_primitive", {"kind": "torus", "name": "TelescopeLensRim", "majorRadius": 0.26, "minorRadius": 0.05, "majorSegments": 28, "minorSegments": 12, "translation": [0.62, 4.02, -1.65], "rotationDegrees": [0.0, 0.0, -48.0], "material": "NebulaCyan"}),
        # Classical Marble Observatory Archway & Fluted Columns framing the right terrace
        ("object_add_archway", {"name": "TerraceArch", "style": "semicircular", "span": 1.85, "height": 2.75, "depth": 0.44, "archThickness": 0.28, "segments": 20, "translation": [2.25, 0.0, -1.35], "rotationDegrees": [0.0, -28.0, 0.0], "material": "StarlightMarble"}),
        ("object_add_fluted_column", {"name": "ColLeft", "radius": 0.18, "height": 2.55, "flutes": 16, "translation": [-3.15, 0.0, 0.45], "material": "StarlightMarble"}),
        ("object_add_fluted_column", {"name": "ColRight", "radius": 0.18, "height": 2.55, "flutes": 16, "translation": [3.20, 0.0, 0.85], "material": "StarlightMarble"}),
        # Centerpiece Celestial Armillary Orrery: Pedestal + Interlocking Gold Rings + Spectral Dispersion Diamond Core + Moons
        ("object_add_primitive", {"kind": "cylinder", "name": "OrreryPedestal", "radius": 0.56, "height": 0.62, "segments": 24, "translation": [0.45, 0.31, 0.85], "material": "StarlightMarble"}),
        ("object_add_primitive", {"kind": "torus", "name": "ArmillaryOuter", "majorRadius": 0.82, "minorRadius": 0.036, "majorSegments": 48, "minorSegments": 14, "translation": [0.45, 1.55, 0.85], "rotationDegrees": [22.0, 15.0, 0.0], "material": "AntiquedBrass"}),
        ("object_add_primitive", {"kind": "torus", "name": "ArmillaryMid", "majorRadius": 0.64, "minorRadius": 0.032, "majorSegments": 48, "minorSegments": 14, "translation": [0.45, 1.55, 0.85], "rotationDegrees": [72.0, -32.0, 18.0], "material": "AntiquedBrass"}),
        ("object_add_primitive", {"kind": "torus", "name": "ArmillaryInner", "majorRadius": 0.46, "minorRadius": 0.026, "majorSegments": 48, "minorSegments": 12, "translation": [0.45, 1.55, 0.85], "rotationDegrees": [-42.0, 50.0, 28.0], "material": "AntiquedBrass"}),
        ("object_add_gemstone", {"name": "SpectralOrreryCore", "cut": "brilliant", "radius": 0.28, "crownHeight": 0.14, "pavilionDepth": 0.24, "facets": 16, "translation": [0.45, 1.55, 0.85], "rotationDegrees": [18.0, 22.0, 10.0], "material": "AstralPrism"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "MoonSun", "radius": 0.11, "translation": [1.22, 1.72, 0.72], "material": "SunCoreGlow"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "MoonCyan", "radius": 0.085, "translation": [-0.12, 1.98, 1.15], "material": "NebulaCyan"}),
        # Twilight sky + warm orrery key + moonlight rim + V2.9 Exponential Blue-Hour Height Fog
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.03, 0.05, 0.11],
            "exposureStops": -0.30,
            "ambientIntensity": 0.28,
            "hdriRotationDegrees": 135.0,
            "hdriBackgroundBlur": 0.18,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "OrreryWarmKey", "kind": "point", "position": [1.35, 2.05, 1.45], "color": [1.0, 0.72, 0.34], "intensity": 26.0, "range": 12.0, "castsShadows": True}),
        ("object_add_light", {"name": "StarlightRim", "kind": "directional", "position": [-8.0, 10.0, 6.0], "target": [0.0, 1.5, -1.5], "color": [0.58, 0.76, 1.0], "intensity": 1.65, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.068,
            "fogColor": [0.10, 0.16, 0.30],
            "fogHeightFalloff": 0.34,
            "fogBaseHeight": -0.35,
            "fogStartDistance": 3.0,
            "fogMaxOpacity": 0.86
        }),
        ("object_add_camera", {"name": "ObservatoryHeroCam", "position": [1.85, 2.35, 6.45], "target": [-0.15, 1.75, -0.85], "focalLengthMM": 35.0, "setActive": True}),
        ("animation_create_turntable", {"mode": "spinObject", "object": "ArmillaryMid", "frameCount": 96, "fps": 24, "clipName": "CelestialOrbit"}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ObservatoryHeroCam", "width": 960, "height": 600, "spp": 80, "bounces": 8, "denoise": True, "apertureFStop": 3.2, "focusDistance": 5.8, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CosmicObservatory", calls)


def build_venetian_canal_bridge():
    macpoly_path = os.path.join(EXAMPLES, "VenetianCanalBridge.macpoly")
    usdz_path = os.path.join(EXAMPLES, "VenetianCanalBridge.usdz")
    png_path = os.path.join(EXAMPLES, "VenetianCanalBridge.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "VenetianCanalBridge"}),
        # Romantic Venetian Twilight PBR 2.0 materials
        ("material_create", {"name": "CanalWater", "baseColor": [0.02, 0.08, 0.09, 1.0], "metallic": 0.06, "roughness": 0.028, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "IstrianStone", "baseColor": [0.80, 0.76, 0.68, 1.0], "metallic": 0.0, "roughness": 0.56}),
        ("material_create", {"name": "PalazzoOchre", "baseColor": [0.76, 0.44, 0.24, 1.0], "metallic": 0.0, "roughness": 0.68}),
        ("material_create", {"name": "PalazzoTerracotta", "baseColor": [0.64, 0.22, 0.16, 1.0], "metallic": 0.0, "roughness": 0.66}),
        ("material_create", {"name": "GondolaLacquer", "baseColor": [0.03, 0.03, 0.04, 1.0], "metallic": 0.12, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.04}),
        ("material_create", {"name": "CrimsonVelvet", "baseColor": [0.58, 0.05, 0.08, 1.0], "metallic": 0.0, "roughness": 0.85, "sheenColor": [0.9, 0.22, 0.24], "sheenRoughness": 0.40}),
        ("material_create", {"name": "WroughtIron", "baseColor": [0.08, 0.09, 0.10, 1.0], "metallic": 0.90, "roughness": 0.34}),
        ("material_create", {"name": "PolishedBrass", "baseColor": [0.92, 0.72, 0.32, 1.0], "metallic": 0.98, "roughness": 0.16}),
        ("material_create", {"name": "WarmLampGlass", "baseColor": [1.0, 0.80, 0.36, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [5.5, 3.0, 0.85]}),
        ("material_create", {"name": "WarmWindowGlow", "baseColor": [1.0, 0.76, 0.38, 1.0], "metallic": 0.0, "roughness": 0.12, "emissive": [2.2, 1.15, 0.38]}),
        # Mirror-calm Venetian Canal stretching into the mist
        ("object_add_primitive", {"kind": "plane", "name": "GrandCanal", "size": 44.0, "translation": [0.0, 0.0, -6.0], "material": "CanalWater"}),
        # Left & Right Stone Quays bordering the canal
        ("object_add_rounded_box", {"name": "LeftQuay", "width": 5.0, "height": 0.45, "depth": 22.0, "bevelRadius": 0.06, "segments": 2, "translation": [-5.2, 0.18, -3.5], "material": "IstrianStone"}),
        ("object_add_rounded_box", {"name": "RightQuay", "width": 5.0, "height": 0.45, "depth": 22.0, "bevelRadius": 0.06, "segments": 2, "translation": [5.2, 0.18, -3.5], "material": "IstrianStone"}),
        # Iconic Venetian Arched Stone Footbridge spanning the canal!
        ("object_add_arched_bridge", {"name": "RialtoFootbridge", "span": 6.6, "width": 2.3, "archRise": 1.65, "deckThickness": 0.34, "parapetHeight": 0.68, "segments": 28, "translation": [0.0, 0.0, -2.8], "material": "IstrianStone"}),
        # Flanking Venetian Waterfront Palazzos with warm glowing windows & classical archways
        ("object_add_rounded_box", {"name": "PalazzoLeft", "width": 3.6, "height": 6.4, "depth": 14.0, "bevelRadius": 0.06, "segments": 2, "translation": [-5.8, 3.4, -5.2], "material": "PalazzoOchre"}),
        ("object_add_rounded_box", {"name": "PalazzoRight", "width": 3.6, "height": 6.8, "depth": 14.0, "bevelRadius": 0.06, "segments": 2, "translation": [5.8, 3.6, -5.0], "material": "PalazzoTerracotta"}),
        ("object_add_archway", {"name": "LeftCanalArch", "style": "semicircular", "span": 1.4, "height": 2.6, "depth": 0.35, "archThickness": 0.24, "segments": 16, "translation": [-3.95, 0.38, -0.2], "rotationDegrees": [0.0, 90.0, 0.0], "material": "IstrianStone"}),
        ("object_add_archway", {"name": "RightCanalArch", "style": "semicircular", "span": 1.4, "height": 2.6, "depth": 0.35, "archThickness": 0.24, "segments": 16, "translation": [3.95, 0.38, 0.1], "rotationDegrees": [0.0, 90.0, 0.0], "material": "IstrianStone"}),
        # Warm glowing Palazzo windows & stone cornices reflecting in the dark canal water
        ("object_add_rounded_box", {"name": "CorniceLeft", "width": 3.85, "height": 0.24, "depth": 14.2, "bevelRadius": 0.04, "segments": 2, "translation": [-5.75, 6.62, -5.2], "material": "IstrianStone"}),
        ("object_add_rounded_box", {"name": "CorniceRight", "width": 3.85, "height": 0.24, "depth": 14.2, "bevelRadius": 0.04, "segments": 2, "translation": [5.75, 7.02, -5.0], "material": "IstrianStone"}),
        ("object_add_rounded_box", {"name": "WinL1", "width": 0.14, "height": 1.15, "depth": 0.72, "bevelRadius": 0.02, "segments": 2, "translation": [-4.02, 4.1, 1.35], "material": "WarmWindowGlow"}),
        ("object_add_rounded_box", {"name": "WinL2", "width": 0.14, "height": 1.15, "depth": 0.72, "bevelRadius": 0.02, "segments": 2, "translation": [-4.02, 4.1, -3.55], "material": "WarmWindowGlow"}),
        ("object_add_rounded_box", {"name": "WinR1", "width": 0.14, "height": 1.15, "depth": 0.72, "bevelRadius": 0.02, "segments": 2, "translation": [4.02, 4.3, 1.55], "material": "WarmWindowGlow"}),
        ("object_add_rounded_box", {"name": "WinR2", "width": 0.14, "height": 1.15, "depth": 0.72, "bevelRadius": 0.02, "segments": 2, "translation": [4.02, 4.3, -3.35], "material": "WarmWindowGlow"}),
        # Twin Ornate Wrought-Iron Canal Lantern Posts flanking the bridge approaches!
        ("object_add_lantern_post", {"name": "CanalLamp_L", "height": 3.1, "baseRadius": 0.16, "armReach": 0.45, "translation": [-3.05, 0.38, -0.95], "rotationDegrees": [0.0, 0.0, 0.0], "ironMaterial": "WroughtIron", "glassMaterial": "WarmLampGlass"}),
        ("object_add_lantern_post", {"name": "CanalLamp_R", "height": 3.1, "baseRadius": 0.16, "armReach": 0.45, "translation": [3.05, 0.38, -0.95], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "WroughtIron", "glassMaterial": "WarmLampGlass"}),
        # Sleek Black Lacquered Venetian Gondola gliding gracefully through the foreground canal!
        ("object_add_boat_hull", {"name": "VenetianGondola", "length": 4.2, "beam": 0.94, "height": 0.46, "prowCurve": 0.58, "segments": 24, "translation": [-0.30, -0.04, 2.05], "rotationDegrees": [0.0, -162.0, 0.0], "material": "GondolaLacquer"}),
        ("object_add_rounded_box", {"name": "GondolaCushion", "width": 0.52, "height": 0.22, "depth": 0.65, "bevelRadius": 0.06, "segments": 2, "translation": [-0.27, 0.25, 2.10], "rotationDegrees": [0.0, -162.0, 0.0], "material": "CrimsonVelvet"}),
        # Mooring poles (Pali da casada) rising from the canal beside the quay
        ("object_add_primitive", {"kind": "cylinder", "name": "MooringPole_L", "radius": 0.07, "height": 1.65, "segments": 16, "translation": [-2.45, 0.65, 2.25], "rotationDegrees": [3.0, 0.0, -4.0], "material": "PalazzoTerracotta"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "MooringPole_R", "radius": 0.07, "height": 1.75, "segments": 16, "translation": [2.45, 0.70, 1.55], "rotationDegrees": [-2.0, 0.0, 3.0], "material": "PalazzoTerracotta"}),
        # Distant Venetian bell tower (Campanile) with golden belfry & pointed spire dissolving into twilight mist!
        ("object_add_rounded_box", {"name": "DistantCampanile", "width": 1.55, "height": 5.6, "depth": 1.55, "bevelRadius": 0.05, "segments": 2, "translation": [0.65, 2.7, -15.5], "material": "PalazzoTerracotta"}),
        ("object_add_rounded_box", {"name": "CampanileBelfry", "width": 1.48, "height": 0.85, "depth": 1.48, "bevelRadius": 0.04, "segments": 2, "translation": [0.65, 5.85, -15.5], "material": "IstrianStone"}),
        ("object_add_primitive", {"kind": "cone", "name": "CampanileSpire", "radiusBottom": 1.08, "radiusTop": 0.05, "height": 2.35, "segments": 4, "translation": [0.65, 7.42, -15.5], "rotationDegrees": [0.0, 45.0, 0.0], "material": "IstrianStone"}),
        # Twilight lighting + warm streetlamp point lights + V2.9 Golden-Blue Canal Height Fog!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.05, 0.08, 0.16],
            "exposureStops": -0.30,
            "ambientIntensity": 0.26,
            "hdriRotationDegrees": 152.0,
            "hdriBackgroundBlur": 0.20,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "LampLight_L", "kind": "point", "position": [-2.55, 2.85, -0.95], "color": [1.0, 0.66, 0.24], "intensity": 24.0, "range": 10.0, "castsShadows": True}),
        ("object_add_light", {"name": "LampLight_R", "kind": "point", "position": [2.55, 2.85, -0.95], "color": [1.0, 0.66, 0.24], "intensity": 24.0, "range": 10.0, "castsShadows": True}),
        ("object_add_light", {"name": "TwilightKey", "kind": "directional", "position": [8.0, 11.0, 7.0], "target": [0.0, 1.5, -2.8], "color": [0.62, 0.76, 1.0], "intensity": 1.25, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.058,
            "fogColor": [0.14, 0.20, 0.34],
            "fogHeightFalloff": 0.26,
            "fogBaseHeight": 0.15,
            "fogStartDistance": 3.2,
            "fogMaxOpacity": 0.85
        }),
        ("object_add_camera", {"name": "CanalHeroCam", "position": [0.55, 2.30, 7.85], "target": [0.0, 2.15, -3.5], "focalLengthMM": 30.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CanalHeroCam", "width": 960, "height": 600, "spp": 80, "bounces": 6, "denoise": True, "apertureFStop": 3.8, "focusDistance": 8.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("VenetianCanalBridge", calls)


def build_midcentury_lounge():
    macpoly_path = os.path.join(EXAMPLES, "MidCenturyLounge.macpoly")
    usdz_path = os.path.join(EXAMPLES, "MidCenturyLounge.usdz")
    png_path = os.path.join(EXAMPLES, "MidCenturyLounge.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "MidCenturyLounge"}),
        # Architectural Digest Mid-Century Modern PBR 2.0 material palette
        ("material_create", {"name": "WalnutFloor", "baseColor": [0.24, 0.13, 0.06, 1.0], "metallic": 0.0, "roughness": 0.34, "clearcoat": 0.30, "clearcoatRoughness": 0.22}),
        ("material_create", {"name": "CreamPlaster", "baseColor": [0.76, 0.71, 0.63, 1.0], "metallic": 0.0, "roughness": 0.78}),
        ("material_create", {"name": "AccentPlaster", "baseColor": [0.44, 0.38, 0.32, 1.0], "metallic": 0.0, "roughness": 0.80}),
        ("material_create", {"name": "WalnutWood", "baseColor": [0.24, 0.12, 0.05, 1.0], "metallic": 0.0, "roughness": 0.34, "clearcoat": 0.28}),
        ("material_create", {"name": "TerracottaVelvet", "baseColor": [0.58, 0.16, 0.08, 1.0], "metallic": 0.0, "roughness": 0.86, "sheenColor": [0.88, 0.36, 0.22], "sheenRoughness": 0.42}),
        ("material_create", {"name": "SageVelvet", "baseColor": [0.16, 0.32, 0.22, 1.0], "metallic": 0.0, "roughness": 0.86, "sheenColor": [0.36, 0.60, 0.42], "sheenRoughness": 0.44}),
        ("material_create", {"name": "TravertineTop", "baseColor": [0.20, 0.16, 0.13, 1.0], "metallic": 0.04, "roughness": 0.18, "clearcoat": 0.65, "clearcoatRoughness": 0.08}),
        ("material_create", {"name": "SpunBrass", "baseColor": [0.92, 0.72, 0.32, 1.0], "metallic": 0.96, "roughness": 0.18}),
        ("material_create", {"name": "EdisonGlow", "baseColor": [1.0, 0.84, 0.48, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [5.5, 3.2, 1.0]}),
        ("material_create", {"name": "LeadCrystal", "baseColor": [0.97, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.015, "transmission": 0.96, "ior": 1.54, "dispersion": 0.35, "clearcoat": 1.0}),
        ("material_create", {"name": "WovenRug", "baseColor": [0.58, 0.54, 0.48, 1.0], "metallic": 0.0, "roughness": 0.94, "sheenColor": [0.74, 0.70, 0.62], "sheenRoughness": 0.75}),
        ("material_create", {"name": "PlantBark", "baseColor": [0.20, 0.13, 0.08, 1.0], "metallic": 0.0, "roughness": 0.85}),
        ("material_create", {"name": "FiddleLeaf", "baseColor": [0.10, 0.30, 0.12, 1.0], "metallic": 0.0, "roughness": 0.46}),
        ("material_create", {"name": "RiverPebble", "baseColor": [0.28, 0.26, 0.24, 1.0], "metallic": 0.0, "roughness": 0.65}),
        # Warm walnut studio room (floor, rear plaster wall with recessed architectural arch niche, rug)
        ("object_add_primitive", {"kind": "plane", "name": "StudioFloor", "size": 14.0, "translation": [0.0, 0.0, 0.0], "material": "WalnutFloor"}),
        ("object_add_rounded_box", {"name": "BackWall", "width": 10.0, "height": 4.2, "depth": 0.28, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 2.1, -2.55], "material": "AccentPlaster"}),
        ("object_add_rounded_box", {"name": "LeftWall", "width": 0.28, "height": 4.2, "depth": 8.0, "bevelRadius": 0.03, "segments": 2, "translation": [-3.6, 2.1, 0.8], "material": "CreamPlaster"}),
        ("object_add_archway", {"name": "WallArchNiche", "style": "semicircular", "span": 2.2, "height": 2.85, "depth": 0.32, "archThickness": 0.24, "segments": 24, "translation": [0.0, 0.0, -2.25], "material": "CreamPlaster"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "AreaRug", "radius": 1.85, "height": 0.018, "segments": 48, "translation": [0.0, 0.009, 0.0], "material": "WovenRug"}),
        # Sculpted Dark Emperador Marble & Spun-Brass Round Coffee Table
        ("object_add_primitive", {"kind": "cylinder", "name": "TableTop", "radius": 0.62, "height": 0.055, "segments": 48, "translation": [0.0, 0.44, 0.0], "material": "TravertineTop"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "TablePedestal", "radius": 0.22, "height": 0.42, "segments": 32, "translation": [0.0, 0.21, 0.0], "material": "WalnutWood"}),
        ("object_add_primitive", {"kind": "torus", "name": "TableBrassTrim", "majorRadius": 0.625, "minorRadius": 0.016, "majorSegments": 48, "minorSegments": 12, "translation": [0.0, 0.44, 0.0], "material": "SpunBrass"}),
        # Pair of Designer Mid-Century Modern Lounge Chairs angled toward the coffee table
        ("object_add_midcentury_chair", {"name": "ChairTerracotta", "seatWidth": 0.74, "seatDepth": 0.70, "seatHeight": 0.41, "backHeight": 0.85, "translation": [-1.18, 0.0, -0.35], "rotationDegrees": [0.0, 56.0, 0.0], "woodMaterial": "WalnutWood", "upholsteryMaterial": "TerracottaVelvet"}),
        ("object_add_midcentury_chair", {"name": "ChairSage", "seatWidth": 0.74, "seatDepth": 0.70, "seatHeight": 0.41, "backHeight": 0.85, "translation": [1.18, 0.0, -0.35], "rotationDegrees": [0.0, -56.0, 0.0], "woodMaterial": "WalnutWood", "upholsteryMaterial": "SageVelvet"}),
        # Thin-Walled Crystal Wine Glasses & Art Book resting on the dark marble table!
        ("object_add_wine_glass", {"name": "WineGlass_L", "height": 0.25, "bowlRadius": 0.052, "stemHeight": 0.11, "footRadius": 0.044, "translation": [-0.18, 0.468, 0.12], "material": "LeadCrystal"}),
        ("object_add_wine_glass", {"name": "WineGlass_R", "height": 0.25, "bowlRadius": 0.052, "stemHeight": 0.11, "footRadius": 0.044, "translation": [0.14, 0.468, 0.22], "material": "LeadCrystal"}),
        ("object_add_rounded_box", {"name": "CoffeeTableBook", "width": 0.30, "height": 0.036, "depth": 0.24, "bevelRadius": 0.008, "segments": 2, "translation": [0.16, 0.486, -0.16], "rotationDegrees": [0.0, -18.0, 0.0], "material": "TerracottaVelvet"}),
        # Spun-Brass Designer Pendant Lamp suspended over the coffee table!
        ("object_add_pendant_lamp", {"name": "BrassDomePendant", "shadeRadius": 0.32, "shadeHeight": 0.24, "cordLength": 1.65, "translation": [0.0, 1.72, 0.0], "shadeMaterial": "SpunBrass", "bulbMaterial": "EdisonGlow"}),
        # Indoor Sculpted Courtyard Tree in a Terracotta Planter + Scattered Decorative Pebbles!
        ("object_add_primitive", {"kind": "cylinder", "name": "PlanterPot", "radius": 0.26, "height": 0.42, "segments": 28, "translation": [-2.05, 0.21, -1.45], "material": "TerracottaVelvet"}),
        ("object_add_procedural_tree", {"name": "IndoorTree", "height": 2.05, "trunkRadius": 0.065, "branchDepth": 2, "seed": 314, "translation": [-2.05, 0.38, -1.45], "barkMaterial": "PlantBark", "foliageMaterial": "FiddleLeaf"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "PebbleSeed", "radius": 0.025, "translation": [-2.05, 0.42, -1.45], "material": "RiverPebble"}),
        ("scene_scatter_objects", {"sourceObject": "PebbleSeed", "surfaceObject": "PlanterPot", "count": 9, "seed": 421, "minScale": 0.7, "maxScale": 1.3}),
        # Warm golden-hour studio lighting + Edison pendant point light + soft golden air mist
        ("environment_set", {
            "preset": "courtyard",
            "backgroundColor": [0.12, 0.10, 0.08],
            "exposureStops": -0.62,
            "ambientIntensity": 0.28,
            "hdriRotationDegrees": 45.0,
            "hdriBackgroundBlur": 0.35,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "PendantWarmLight", "kind": "point", "position": [0.0, 1.68, 0.0], "color": [1.0, 0.72, 0.36], "intensity": 12.0, "range": 7.5, "castsShadows": True}),
        ("add_area_light", {"name": "WindowSunSoftbox", "position": [3.4, 2.2, 2.2], "target": [0.0, 0.55, 0.0], "width": 2.4, "height": 2.0, "color": [1.0, 0.88, 0.70], "intensity": 8.0, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.018,
            "fogColor": [0.85, 0.72, 0.54],
            "fogHeightFalloff": 0.25,
            "fogBaseHeight": 0.5,
            "fogStartDistance": 2.4,
            "fogMaxOpacity": 0.35
        }),
        ("object_add_camera", {"name": "LoungeHeroCam", "position": [0.22, 1.32, 3.35], "target": [-0.08, 0.85, -0.35], "focalLengthMM": 35.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "LoungeHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 3.2, "focusDistance": 3.4, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("MidCenturyLounge", calls)


def build_iridescent_art_gallery():
    macpoly_path = os.path.join(EXAMPLES, "IridescentArtGallery.macpoly")
    usdz_path = os.path.join(EXAMPLES, "IridescentArtGallery.usdz")
    png_path = os.path.join(EXAMPLES, "IridescentArtGallery.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "IridescentArtGallery"}),
        # Contemporary Museum PBR 2.0 + V3.4 Physical Thin-Film Airy Iridescence materials
        ("material_create", {"name": "GalleryBasalt", "baseColor": [0.06, 0.065, 0.075, 1.0], "metallic": 0.08, "roughness": 0.16, "clearcoat": 0.75, "clearcoatRoughness": 0.08}),
        ("material_create", {"name": "GalleryStone", "baseColor": [0.76, 0.75, 0.72, 1.0], "metallic": 0.0, "roughness": 0.55}),
        ("material_create", {"name": "AnodizedRibbon", "baseColor": [0.84, 0.86, 0.90, 1.0], "metallic": 0.98, "roughness": 0.12, "iridescence": 1.0, "iridescenceThicknessNM": 430.0}),
        ("material_create", {"name": "OilSlickTitanium", "baseColor": [0.78, 0.80, 0.85, 1.0], "metallic": 0.98, "roughness": 0.14, "iridescence": 1.0, "iridescenceThicknessNM": 590.0}),
        ("material_create", {"name": "SoapBubbleCrystal", "baseColor": [0.98, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.015, "transmission": 0.95, "ior": 1.40, "dispersion": 0.55, "iridescence": 1.0, "iridescenceThicknessNM": 520.0, "clearcoat": 1.0}),
        ("material_create", {"name": "IridescentPearl", "baseColor": [0.94, 0.92, 0.96, 1.0], "metallic": 0.18, "roughness": 0.10, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "iridescence": 0.96, "iridescenceThicknessNM": 470.0}),
        ("material_create", {"name": "GalleryBrass", "baseColor": [0.92, 0.72, 0.34, 1.0], "metallic": 0.96, "roughness": 0.18}),
        # Honed basalt museum pedestals
        ("object_add_rounded_box", {"name": "CenterPedestal", "width": 1.10, "height": 0.72, "depth": 1.10, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 0.36, 0.0], "material": "GalleryBasalt"}),
        ("object_add_rounded_box", {"name": "LeftPedestal", "width": 0.86, "height": 0.54, "depth": 0.86, "bevelRadius": 0.03, "segments": 2, "translation": [-1.85, 0.27, 0.25], "material": "GalleryBasalt"}),
        ("object_add_rounded_box", {"name": "RightPedestal", "width": 0.86, "height": 0.54, "depth": 0.86, "bevelRadius": 0.03, "segments": 2, "translation": [1.85, 0.27, 0.25], "material": "GalleryBasalt"}),
        # Centerpiece: Twisted Anodized Titanium Infinity Ribbon Sculpture + Floating Iridescent Pearl Orb!
        ("object_add_rounded_box", {"name": "TwistedMonolith", "width": 0.42, "height": 1.65, "depth": 0.42, "bevelRadius": 0.08, "segments": 3, "translation": [0.0, 1.56, 0.0], "material": "AnodizedRibbon"}),
        ("modifier_add", {"object": "TwistedMonolith", "kind": "subdivide", "levels": 1}),
        ("modifier_add", {"object": "TwistedMonolith", "kind": "simpleDeform", "deformMode": "twist", "axis": "y", "factor": 2.4}),
        ("object_add_primitive", {"kind": "torus", "name": "CenterHaloRing", "majorRadius": 0.78, "minorRadius": 0.042, "majorSegments": 56, "minorSegments": 18, "translation": [0.0, 1.62, 0.0], "rotationDegrees": [68.0, 22.0, 0.0], "material": "OilSlickTitanium"}),
        # Left Sculpture: Soap-Bubble Iridescent Crystal Sphere nestled on a brushed-brass cradle ring!
        ("object_add_primitive", {"kind": "torus", "name": "BubbleCradle", "majorRadius": 0.26, "minorRadius": 0.028, "majorSegments": 40, "minorSegments": 14, "translation": [-1.85, 0.57, 0.25], "material": "GalleryBrass"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "IridescentBubbleSphere", "radius": 0.42, "segments": 40, "rings": 28, "translation": [-1.85, 0.99, 0.25], "material": "SoapBubbleCrystal"}),
        # Right Sculpture: Iridescent Pearl Torus Knot / Helical Coil + Oil-Slick Spur Gear!
        ("object_add_helix", {"name": "IridescentHelixSculpture", "radius": 0.30, "pitch": 0.24, "turns": 3.0, "wireRadius": 0.068, "translation": [1.85, 0.62, 0.25], "material": "IridescentPearl"}),
        ("object_add_gear", {"name": "AnodizedGearHalo", "teeth": 20, "outerRadius": 0.44, "innerRadius": 0.35, "thickness": 0.08, "boreRadius": 0.18, "translation": [1.85, 1.25, -0.15], "rotationDegrees": [90.0, 18.0, 0.0], "material": "OilSlickTitanium"}),
        # Architectural Gallery Archway & Fluted Columns behind the sculptures
        ("object_add_archway", {"name": "GalleryArch", "style": "semicircular", "span": 3.6, "height": 3.8, "depth": 0.46, "archThickness": 0.34, "segments": 24, "translation": [0.0, 0.0, -2.2], "material": "GalleryStone"}),
        ("object_add_fluted_column", {"name": "GalleryCol_L", "radius": 0.22, "height": 3.6, "flutes": 18, "translation": [-3.0, 0.0, -2.0], "material": "GalleryStone"}),
        ("object_add_fluted_column", {"name": "GalleryCol_R", "radius": 0.22, "height": 3.6, "flutes": 18, "translation": [3.0, 0.0, -2.0], "material": "GalleryStone"}),
        ("studio_stage_scene", {"style": "darkDramatic", "includeCyclorama": True}),
        ("object_add_camera", {"name": "GalleryHeroCam", "position": [0.0, 1.60, 6.15], "target": [0.0, 1.35, 0.0], "focalLengthMM": 36.0, "setActive": True}),
        ("animation_create_turntable", {"mode": "spinObject", "object": "TwistedMonolith", "frameCount": 96, "fps": 24, "clipName": "MonolithSpin"}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "GalleryHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.8, "focusDistance": 6.15, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("IridescentArtGallery", calls)


def build_grand_chess_atelier():
    macpoly_path = os.path.join(EXAMPLES, "GrandChessAtelier.macpoly")
    usdz_path = os.path.join(EXAMPLES, "GrandChessAtelier.usdz")
    png_path = os.path.join(EXAMPLES, "GrandChessAtelier.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "GrandChessAtelier"}),
        # Complete 8x8 Marble/Obsidian Chessboard + 32 Brushed 18k Gold & Anodized Titanium Staunton Pieces!
        ("scene_add_chess_set", {"style": "luxuryGoldObsidian", "boardSize": 0.64, "midGamePose": True}),
        # Accent props beside the chessboard: fallen captured pawn + crystal wine glass + glowing bokeh embers!
        ("material_create", {"name": "TableWalnut", "baseColor": [0.12, 0.065, 0.035, 1.0], "metallic": 0.0, "roughness": 0.24, "clearcoat": 0.65, "clearcoatRoughness": 0.08}),
        ("material_create", {"name": "CrystalGobletGlass", "baseColor": [0.97, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.015, "transmission": 0.96, "ior": 1.54, "dispersion": 0.45, "clearcoat": 1.0}),
        ("material_create", {"name": "WarmCandleBokeh", "baseColor": [1.0, 0.78, 0.36, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [3.5, 1.9, 0.55]}),
        ("object_add_primitive", {"kind": "plane", "name": "StudyTable", "size": 4.0, "translation": [0.0, -0.001, 0.0], "material": "TableWalnut"}),
        # Fallen captured anodized black pawn resting dramatically on the walnut table beside the board
        ("object_add_chess_piece", {"piece": "pawn", "name": "CapturedPawn", "height": 0.058, "translation": [0.43, 0.018, 0.16], "rotationDegrees": [90.0, 34.0, 12.0], "material": "ChessPiecesAnodized"}),
        # Crystal Wine Glass perched on the table corner catching golden reflections
        ("object_add_wine_glass", {"name": "AtelierWineGlass", "height": 0.22, "bowlRadius": 0.046, "stemHeight": 0.095, "footRadius": 0.038, "translation": [-0.46, 0.0, -0.22], "material": "CrystalGobletGlass"}),
        # Warm glowing fireplace/candle orbs far behind the board for 7-blade cinema bokeh!
        ("object_add_primitive", {"kind": "uvSphere", "name": "CandleBokeh1", "radius": 0.032, "translation": [-0.45, 0.28, -1.15], "material": "WarmCandleBokeh"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "CandleBokeh2", "radius": 0.028, "translation": [0.35, 0.34, -1.30], "material": "WarmCandleBokeh"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "CandleBokeh3", "radius": 0.025, "translation": [0.02, 0.42, -1.45], "material": "WarmCandleBokeh"}),
        # Warm dramatic studio lighting + shallow f/2.0 cinema macro camera focused right on the Gold Queen & Obsidian Knight duel!
        ("environment_set", {
            "preset": "studio",
            "backgroundColor": [0.03, 0.032, 0.042],
            "exposureStops": -0.20,
            "ambientIntensity": 0.22,
            "hdriRotationDegrees": 35.0,
            "hdriVisibleInBackground": False
        }),
        ("add_area_light", {"name": "KeySoftboxWarm", "position": [0.85, 0.72, 0.55], "target": [0.0, 0.06, 0.0], "width": 0.55, "height": 0.45, "color": [1.0, 0.86, 0.66], "intensity": 10.5, "castsShadows": True}),
        ("add_area_light", {"name": "RimSoftboxCool", "position": [-0.90, 0.60, -0.65], "target": [0.0, 0.06, 0.0], "width": 0.60, "height": 0.45, "color": [0.64, 0.80, 1.0], "intensity": 7.5, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema"}),
        ("object_add_camera", {"name": "ChessMacroCam", "position": [0.46, 0.28, 0.62], "target": [0.0, 0.075, -0.02], "focalLengthMM": 68.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ChessMacroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.0, "focusDistance": 0.78, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("GrandChessAtelier", calls)


def build_concert_grand_piano():
    macpoly_path = os.path.join(EXAMPLES, "ConcertGrandPiano.macpoly")
    usdz_path = os.path.join(EXAMPLES, "ConcertGrandPiano.usdz")
    png_path = os.path.join(EXAMPLES, "ConcertGrandPiano.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "ConcertGrandPiano"}),
        # Carnegie Hall / Abbey Road Concert Stage PBR 2.0 materials
        ("material_create", {"name": "StageWalnut", "baseColor": [0.16, 0.085, 0.04, 1.0], "metallic": 0.0, "roughness": 0.16, "clearcoat": 0.85, "clearcoatRoughness": 0.06}),
        ("material_create", {"name": "PianoEbonyLacquer", "baseColor": [0.022, 0.024, 0.028, 1.0], "metallic": 0.04, "roughness": 0.06, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "CastGoldHarp", "baseColor": [0.94, 0.72, 0.30, 1.0], "metallic": 0.96, "roughness": 0.18}),
        ("material_create", {"name": "IvoryKeys", "baseColor": [0.95, 0.93, 0.88, 1.0], "metallic": 0.0, "roughness": 0.14, "clearcoat": 0.65}),
        ("material_create", {"name": "CognacLeather", "baseColor": [0.34, 0.14, 0.06, 1.0], "metallic": 0.0, "roughness": 0.42, "clearcoat": 0.20}),
        ("material_create", {"name": "HallMarble", "baseColor": [0.74, 0.68, 0.60, 1.0], "metallic": 0.0, "roughness": 0.48}),
        ("material_create", {"name": "StageCurtain", "baseColor": [0.36, 0.04, 0.06, 1.0], "metallic": 0.0, "roughness": 0.88, "sheenColor": [0.72, 0.14, 0.18], "sheenRoughness": 0.42}),
        ("material_create", {"name": "HallSconceGlow", "baseColor": [1.0, 0.82, 0.44, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [4.0, 2.2, 0.65]}),
        # Polished dark walnut concert stage floor
        ("object_add_primitive", {"kind": "plane", "name": "ConcertStage", "size": 18.0, "translation": [0.0, 0.0, 0.0], "material": "StageWalnut"}),
        # Hero Steinway-style Concert Grand Piano angled dramatically so open lid faces the audience/camera!
        ("object_add_grand_piano", {"name": "SteinwayConcertGrand", "length": 2.35, "width": 1.54, "lidAngleDegrees": 38.0, "translation": [-0.15, 0.0, 0.0], "rotationDegrees": [0.0, -34.0, 0.0], "bodyMaterial": "PianoEbonyLacquer", "brassMaterial": "CastGoldHarp", "keysMaterial": "IvoryKeys"}),
        # Tufted Cognac Leather Concert Bench placed naturally in front of the keyboard
        ("object_add_piano_bench", {"name": "ConcertPianoBench", "width": 0.88, "depth": 0.38, "height": 0.49, "translation": [-0.82, 0.0, 0.98], "rotationDegrees": [0.0, -34.0, 0.0], "woodMaterial": "PianoEbonyLacquer", "leatherMaterial": "CognacLeather"}),
        # Classical Concert Hall Architectural Backdrop (Archway, Fluted Columns, Crimson Velvet Curtain, Warm Sconces)
        ("object_add_archway", {"name": "HallProsceniumArch", "style": "semicircular", "span": 4.8, "height": 4.6, "depth": 0.55, "archThickness": 0.42, "segments": 26, "translation": [0.0, 0.0, -3.2], "material": "HallMarble"}),
        ("object_add_fluted_column", {"name": "HallCol_L", "radius": 0.24, "height": 4.4, "flutes": 20, "translation": [-3.6, 0.0, -2.9], "material": "HallMarble"}),
        ("object_add_fluted_column", {"name": "HallCol_R", "radius": 0.24, "height": 4.4, "flutes": 20, "translation": [3.6, 0.0, -2.9], "material": "HallMarble"}),
        ("object_add_rounded_box", {"name": "BackVelvetCurtain", "width": 11.0, "height": 5.2, "depth": 0.20, "bevelRadius": 0.04, "segments": 2, "translation": [0.0, 2.6, -4.4], "material": "StageCurtain"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "HallSconce_L", "radius": 0.14, "translation": [-2.95, 2.75, -2.65], "material": "HallSconceGlow"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "HallSconce_R", "radius": 0.14, "translation": [2.95, 2.75, -2.65], "material": "HallSconceGlow"}),
        # Dramatic Concert Hall Spotlight + Warm Rim Softbox + Subtle Golden Stage Atmosphere Haze!
        ("environment_set", {
            "preset": "studio",
            "backgroundColor": [0.03, 0.025, 0.028],
            "exposureStops": -0.25,
            "ambientIntensity": 0.16,
            "hdriRotationDegrees": 25.0,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "OverheadStageSpot", "kind": "spot", "position": [0.6, 4.8, 1.4], "target": [-0.1, 0.85, 0.1], "color": [1.0, 0.88, 0.68], "intensity": 145.0, "range": 14.0, "innerConeDegrees": 18.0, "outerConeDegrees": 38.0, "castsShadows": True}),
        ("add_area_light", {"name": "StageKeySoftbox", "position": [2.8, 2.6, 2.4], "target": [0.0, 0.9, 0.0], "width": 1.8, "height": 1.4, "color": [1.0, 0.90, 0.74], "intensity": 11.5, "castsShadows": True}),
        ("add_area_light", {"name": "CoolBlueStageRim", "position": [-3.4, 2.4, -1.2], "target": [0.0, 0.9, 0.0], "width": 1.8, "height": 1.4, "color": [0.48, 0.68, 1.0], "intensity": 7.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.026,
            "fogColor": [0.24, 0.18, 0.12],
            "fogHeightFalloff": 0.18,
            "fogBaseHeight": 0.5,
            "fogStartDistance": 2.8,
            "fogMaxOpacity": 0.45
        }),
        ("object_add_camera", {"name": "ConcertHeroCam", "position": [2.75, 1.88, 4.25], "target": [-0.20, 1.12, -0.25], "focalLengthMM": 36.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ConcertHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.8, "focusDistance": 5.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("ConcertGrandPiano", calls)


def build_coastal_lighthouse_storm():
    macpoly_path = os.path.join(EXAMPLES, "CoastalLighthouseStorm.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CoastalLighthouseStorm.usdz")
    png_path = os.path.join(EXAMPLES, "CoastalLighthouseStorm.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "CoastalLighthouseStorm"}),
        # Dramatic North Atlantic Twilight Lighthouse PBR 2.0 materials
        ("material_create", {"name": "AtlanticOcean", "baseColor": [0.015, 0.045, 0.075, 1.0], "metallic": 0.08, "roughness": 0.045, "clearcoat": 1.0, "clearcoatRoughness": 0.03}),
        ("material_create", {"name": "BasaltSeaCliff", "baseColor": [0.14, 0.15, 0.17, 1.0], "metallic": 0.02, "roughness": 0.84}),
        ("material_create", {"name": "WhitewashMasonry", "baseColor": [0.88, 0.86, 0.82, 1.0], "metallic": 0.0, "roughness": 0.62}),
        ("material_create", {"name": "SignalCrimson", "baseColor": [0.74, 0.10, 0.08, 1.0], "metallic": 0.04, "roughness": 0.36, "clearcoat": 0.35}),
        ("material_create", {"name": "FresnelBeaconGlow", "baseColor": [1.0, 0.90, 0.55, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [10.0, 6.8, 2.2]}),
        ("material_create", {"name": "SlateRoof", "baseColor": [0.11, 0.13, 0.16, 1.0], "metallic": 0.06, "roughness": 0.58}),
        ("material_create", {"name": "WarmCottageWindow", "baseColor": [1.0, 0.78, 0.36, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [4.2, 2.1, 0.55]}),
        ("material_create", {"name": "CoveBoatWood", "baseColor": [0.30, 0.15, 0.07, 1.0], "metallic": 0.0, "roughness": 0.42, "clearcoat": 0.35}),
        ("material_create", {"name": "CoastalPineBark", "baseColor": [0.18, 0.12, 0.08, 1.0], "metallic": 0.0, "roughness": 0.88}),
        ("material_create", {"name": "CoastalPineNeedles", "baseColor": [0.08, 0.22, 0.13, 1.0], "metallic": 0.0, "roughness": 0.72}),
        # Dark reflective twilight North Atlantic sea
        ("object_add_primitive", {"kind": "plane", "name": "NorthAtlanticSea", "size": 90.0, "translation": [0.0, 0.0, -10.0], "material": "AtlanticOcean"}),
        # Rugged Basalt Sea-Cliff Island rising 3.4m out of the waves
        ("object_add_cliff_island", {"name": "MainHeadlandCliff", "radius": 6.8, "height": 3.4, "plateauRadius": 3.2, "seed": 421, "segments": 40, "translation": [0.0, -0.35, -3.5], "material": "BasaltSeaCliff"}),
        # Secondary sea-stack rock outcrops flanking the cove
        ("object_add_cliff_island", {"name": "SeaStack_L", "radius": 2.6, "height": 2.1, "plateauRadius": 0.85, "seed": 109, "segments": 24, "translation": [-8.2, -0.4, -7.0], "material": "BasaltSeaCliff"}),
        ("object_add_cliff_island", {"name": "SeaStack_R", "radius": 2.9, "height": 2.4, "plateauRadius": 0.95, "seed": 307, "segments": 24, "translation": [8.6, -0.4, -8.5], "material": "BasaltSeaCliff"}),
        # Towering Red & White Striped Coastal Lighthouse perched on the headland summit!
        ("object_add_lighthouse", {"name": "CapeStarlightTower", "height": 9.6, "baseRadius": 1.38, "topRadius": 0.84, "stripes": 5, "segments": 32, "translation": [-0.55, 3.00, -3.6], "whiteMaterial": "WhitewashMasonry", "redMaterial": "SignalCrimson", "beaconMaterial": "FresnelBeaconGlow"}),
        # Keeper's Stone Cottage nestled beside the tower with warm glowing windows
        ("object_add_rounded_box", {"name": "KeepersCottage", "width": 2.4, "height": 1.75, "depth": 1.85, "bevelRadius": 0.06, "segments": 2, "translation": [1.55, 3.85, -3.35], "rotationDegrees": [0.0, -16.0, 0.0], "material": "WhitewashMasonry"}),
        ("object_add_primitive", {"kind": "cone", "name": "CottageRoof", "radiusBottom": 1.88, "radiusTop": 0.08, "height": 1.15, "segments": 4, "translation": [1.55, 5.25, -3.35], "rotationDegrees": [0.0, 29.0, 0.0], "material": "SlateRoof"}),
        ("object_add_rounded_box", {"name": "CottageWin1", "width": 0.45, "height": 0.56, "depth": 0.14, "bevelRadius": 0.02, "segments": 2, "translation": [1.18, 4.02, -2.42], "rotationDegrees": [0.0, -16.0, 0.0], "material": "WarmCottageWindow"}),
        ("object_add_rounded_box", {"name": "CottageWin2", "width": 0.45, "height": 0.56, "depth": 0.14, "bevelRadius": 0.02, "segments": 2, "translation": [2.02, 4.02, -2.65], "rotationDegrees": [0.0, -16.0, 0.0], "material": "WarmCottageWindow"}),
        # Windswept coastal pines clinging to the cliff edge
        ("object_add_procedural_tree", {"name": "CliffPine_L", "height": 2.4, "trunkRadius": 0.09, "branchDepth": 2, "seed": 505, "translation": [-2.45, 2.95, -2.6], "barkMaterial": "CoastalPineBark", "foliageMaterial": "CoastalPineNeedles"}),
        # Wooden fishing boat moored in the sheltered foreground cove
        ("object_add_boat_hull", {"name": "CoveSkiff", "length": 3.8, "beam": 1.05, "height": 0.50, "prowCurve": 0.42, "segments": 20, "translation": [4.6, -0.05, 5.8], "rotationDegrees": [0.0, -48.0, 0.0], "material": "CoveBoatWood"}),
        # Dramatic Blue-Hour Twilight Ocean Mist + Blazing Fresnel Beacon Light + Moonlight Rim!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.03, 0.05, 0.10],
            "exposureStops": -0.42,
            "ambientIntensity": 0.22,
            "hdriRotationDegrees": 115.0,
            "hdriBackgroundBlur": 0.22,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "FresnelBeaconLight", "kind": "point", "position": [-0.55, 11.2, -2.5], "color": [1.0, 0.78, 0.34], "intensity": 120.0, "range": 28.0, "castsShadows": True}),
        ("object_add_light", {"name": "CottageLantern", "kind": "point", "position": [1.65, 4.15, -1.9], "color": [1.0, 0.65, 0.25], "intensity": 4.5, "range": 8.0, "castsShadows": True}),
        ("object_add_light", {"name": "TwilightSeaRim", "kind": "directional", "position": [-14.0, 14.0, 12.0], "target": [0.0, 4.5, -3.5], "color": [0.52, 0.70, 1.0], "intensity": 1.35, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.034,
            "fogColor": [0.10, 0.15, 0.28],
            "fogHeightFalloff": 0.18,
            "fogBaseHeight": 0.25,
            "fogStartDistance": 5.5,
            "fogMaxOpacity": 0.85
        }),
        ("object_add_camera", {"name": "LighthouseHeroCam", "position": [6.4, 3.8, 17.5], "target": [0.2, 5.4, -3.2], "focalLengthMM": 28.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "LighthouseHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 6, "denoise": True, "apertureFStop": 4.0, "focusDistance": 20.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CoastalLighthouseStorm", calls)


def build_renaissance_cathedral():
    macpoly_path = os.path.join(EXAMPLES, "RenaissanceCathedral.macpoly")
    usdz_path = os.path.join(EXAMPLES, "RenaissanceCathedral.usdz")
    png_path = os.path.join(EXAMPLES, "RenaissanceCathedral.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "RenaissanceCathedral"}),
        # All 5 V3.8 Zero-Texture 3D Procedural Surface Shaders in one monumental nave!
        ("material_create", {"name": "NaveCheckerMarble", "baseColor": [0.90, 0.88, 0.84, 1.0], "metallic": 0.0, "roughness": 0.06, "clearcoat": 0.95, "clearcoatRoughness": 0.03, "surfacePattern": "checker", "patternScale": 0.95}),
        ("material_create", {"name": "CarraraMarble", "baseColor": [0.92, 0.90, 0.86, 1.0], "metallic": 0.0, "roughness": 0.16, "clearcoat": 0.45, "clearcoatRoughness": 0.08, "surfacePattern": "marble", "patternScale": 0.85}),
        ("material_create", {"name": "NeroMarquina", "baseColor": [0.055, 0.06, 0.072, 1.0], "metallic": 0.0, "roughness": 0.14, "clearcoat": 0.72, "clearcoatRoughness": 0.05, "surfacePattern": "marble", "patternScale": 0.95}),
        ("material_create", {"name": "SanctuaryTerrazzo", "baseColor": [0.84, 0.79, 0.72, 1.0], "metallic": 0.0, "roughness": 0.16, "clearcoat": 0.55, "clearcoatRoughness": 0.07, "surfacePattern": "terrazzo", "patternScale": 1.65}),
        ("material_create", {"name": "ChoirWalnut", "baseColor": [0.30, 0.16, 0.075, 1.0], "metallic": 0.0, "roughness": 0.30, "clearcoat": 0.50, "clearcoatRoughness": 0.12, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "BrushedAltarGold", "baseColor": [0.96, 0.78, 0.34, 1.0], "metallic": 0.98, "roughness": 0.18, "surfacePattern": "brushedMetal", "patternScale": 4.2}),
        ("material_create", {"name": "ReliquaryDiamond", "baseColor": [0.97, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.015, "transmission": 0.96, "ior": 2.417, "dispersion": 0.92}),
        # Richly saturated glowing stained glass (avoid clipping to white!)
        ("material_create", {"name": "RoseGlassGold", "baseColor": [1.0, 0.74, 0.20, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [2.8, 1.65, 0.25]}),
        ("material_create", {"name": "RoseGlassRuby", "baseColor": [0.88, 0.08, 0.12, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [2.4, 0.14, 0.18]}),
        ("material_create", {"name": "RoseGlassSapphire", "baseColor": [0.08, 0.26, 0.92, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [0.18, 0.62, 2.8]}),
        ("material_create", {"name": "CandleFlame", "baseColor": [1.0, 0.80, 0.36, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [4.5, 2.4, 0.55]}),
        # Polished checkerboard Italian marble nave floor + enclosing side nave walls
        ("object_add_rounded_box", {"name": "NaveFloor", "width": 16.0, "height": 0.20, "depth": 26.0, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, -0.10, -2.0], "material": "NaveCheckerMarble"}),
        ("object_add_rounded_box", {"name": "NaveWall_L", "width": 0.45, "height": 10.5, "depth": 22.0, "bevelRadius": 0.03, "segments": 2, "translation": [-6.2, 5.25, -1.0], "material": "NeroMarquina"}),
        ("object_add_rounded_box", {"name": "NaveWall_R", "width": 0.45, "height": 10.5, "depth": 22.0, "bevelRadius": 0.03, "segments": 2, "translation": [6.2, 5.25, -1.0], "material": "NeroMarquina"}),
        ("object_add_rounded_box", {"name": "NaveVaultCeiling", "width": 13.5, "height": 0.40, "depth": 22.0, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 9.6, -1.0], "material": "NeroMarquina"}),
        # Stepped Venetian Terrazzo sanctuary dais
        ("object_add_rounded_box", {"name": "ChancelStep1", "width": 8.4, "height": 0.24, "depth": 6.4, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 0.12, -5.6], "material": "SanctuaryTerrazzo"}),
        ("object_add_rounded_box", {"name": "ChancelStep2", "width": 6.2, "height": 0.24, "depth": 4.4, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 0.36, -6.0], "material": "SanctuaryTerrazzo"}),
        # Soaring Gothic pointed Carrara marble nave arches elevated onto vaulted piers
        ("object_add_archway", {"name": "NaveArch_Front", "style": "gothic", "span": 7.6, "openingHeight": 6.6, "thickness": 0.70, "depth": 0.85, "segments": 32, "translation": [0.0, 0.0, 2.0], "material": "CarraraMarble"}),
        ("object_add_archway", {"name": "NaveArch_Mid", "style": "gothic", "span": 7.6, "openingHeight": 6.6, "thickness": 0.70, "depth": 0.85, "segments": 32, "translation": [0.0, 0.0, -2.6], "material": "CarraraMarble"}),
        ("object_add_archway", {"name": "NaveArch_Apse", "style": "gothic", "span": 7.6, "openingHeight": 6.6, "thickness": 0.70, "depth": 0.90, "segments": 32, "translation": [0.0, 0.0, -7.2], "material": "CarraraMarble"}),
        # Flanking Carrara fluted nave colonnade
        ("object_add_fluted_column", {"name": "NaveCol_L1", "height": 5.2, "radius": 0.34, "flutes": 20, "translation": [-4.25, 0.0, -0.3], "material": "CarraraMarble"}),
        ("object_add_fluted_column", {"name": "NaveCol_R1", "height": 5.2, "radius": 0.34, "flutes": 20, "translation": [4.25, 0.0, -0.3], "material": "CarraraMarble"}),
        ("object_add_fluted_column", {"name": "NaveCol_L2", "height": 5.2, "radius": 0.34, "flutes": 20, "translation": [-4.25, 0.0, -4.9], "material": "CarraraMarble"}),
        ("object_add_fluted_column", {"name": "NaveCol_R2", "height": 5.2, "radius": 0.34, "flutes": 20, "translation": [4.25, 0.0, -4.9], "material": "CarraraMarble"}),
        # Dark gold-veined Nero Marquina apse wall housing the stained-glass rose window with gold tracery spokes
        ("object_add_rounded_box", {"name": "ApseWall", "width": 13.5, "height": 10.5, "depth": 0.55, "bevelRadius": 0.04, "segments": 2, "translation": [0.0, 5.25, -9.8], "material": "NeroMarquina"}),
        ("object_add_primitive", {"kind": "torus", "name": "RoseFrameOuter", "majorRadius": 1.88, "minorRadius": 0.14, "segments": 40, "translation": [0.0, 4.15, -9.45], "rotationDegrees": [90.0, 0.0, 0.0], "material": "CarraraMarble"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RoseGlassDiscOuter", "radius": 1.78, "height": 0.08, "segments": 36, "translation": [0.0, 4.15, -9.49], "rotationDegrees": [90.0, 0.0, 0.0], "material": "RoseGlassSapphire"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RoseGlassDiscMid", "radius": 1.18, "height": 0.10, "segments": 32, "translation": [0.0, 4.15, -9.47], "rotationDegrees": [90.0, 0.0, 0.0], "material": "RoseGlassRuby"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RoseGlassDiscCore", "radius": 0.56, "height": 0.12, "segments": 28, "translation": [0.0, 4.15, -9.45], "rotationDegrees": [90.0, 0.0, 0.0], "material": "RoseGlassGold"}),
        ("object_add_primitive", {"kind": "torus", "name": "RoseTraceryRing1", "majorRadius": 1.18, "minorRadius": 0.06, "segments": 32, "translation": [0.0, 4.15, -9.38], "rotationDegrees": [90.0, 0.0, 0.0], "material": "BrushedAltarGold"}),
        ("object_add_primitive", {"kind": "torus", "name": "RoseTraceryRing2", "majorRadius": 0.56, "minorRadius": 0.05, "segments": 28, "translation": [0.0, 4.15, -9.36], "rotationDegrees": [90.0, 0.0, 0.0], "material": "BrushedAltarGold"}),
        ("object_add_rounded_box", {"name": "RoseMullionV", "width": 0.08, "height": 3.55, "depth": 0.08, "bevelRadius": 0.015, "segments": 2, "translation": [0.0, 4.15, -9.37], "material": "BrushedAltarGold"}),
        ("object_add_rounded_box", {"name": "RoseMullionH", "width": 3.55, "height": 0.08, "depth": 0.08, "bevelRadius": 0.015, "segments": 2, "translation": [0.0, 4.15, -9.37], "material": "BrushedAltarGold"}),
        ("object_add_rounded_box", {"name": "RoseMullionD1", "width": 3.55, "height": 0.07, "depth": 0.07, "bevelRadius": 0.015, "segments": 2, "translation": [0.0, 4.15, -9.37], "rotationDegrees": [0.0, 0.0, 45.0], "material": "BrushedAltarGold"}),
        ("object_add_rounded_box", {"name": "RoseMullionD2", "width": 3.55, "height": 0.07, "depth": 0.07, "bevelRadius": 0.015, "segments": 2, "translation": [0.0, 4.15, -9.37], "rotationDegrees": [0.0, 0.0, -45.0], "material": "BrushedAltarGold"}),
        # Carved Walnut High Altar Table & Flanking Sanctuary Choir Pews
        ("object_add_rounded_box", {"name": "AltarBase", "width": 2.9, "height": 0.92, "depth": 1.18, "bevelRadius": 0.04, "segments": 2, "translation": [0.0, 0.94, -5.85], "material": "ChoirWalnut"}),
        ("object_add_rounded_box", {"name": "AltarMensa", "width": 3.25, "height": 0.13, "depth": 1.38, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 1.46, -5.85], "material": "CarraraMarble"}),
        ("object_add_rounded_box", {"name": "Pew_L1", "width": 2.25, "height": 0.72, "depth": 0.54, "bevelRadius": 0.04, "segments": 2, "translation": [-2.45, 0.36, 0.2], "material": "ChoirWalnut"}),
        ("object_add_rounded_box", {"name": "Pew_R1", "width": 2.25, "height": 0.72, "depth": 0.54, "bevelRadius": 0.04, "segments": 2, "translation": [2.45, 0.36, 0.2], "material": "ChoirWalnut"}),
        ("object_add_rounded_box", {"name": "Pew_L2", "width": 2.25, "height": 0.72, "depth": 0.54, "bevelRadius": 0.04, "segments": 2, "translation": [-2.45, 0.36, -1.6], "material": "ChoirWalnut"}),
        ("object_add_rounded_box", {"name": "Pew_R2", "width": 2.25, "height": 0.72, "depth": 0.54, "bevelRadius": 0.04, "segments": 2, "translation": [2.45, 0.36, -1.6], "material": "ChoirWalnut"}),
        # Brushed-Gold Reliquary Pedestal + Brilliant Spectral Diamond Crown + Symmetrical Gold Sanctuary Candelabras
        ("object_add_primitive", {"kind": "cylinder", "name": "ReliquaryPedestal", "radius": 0.22, "height": 0.26, "segments": 32, "translation": [0.0, 1.65, -5.85], "material": "BrushedAltarGold"}),
        ("object_add_gemstone", {"name": "SanctuaryRelicGem", "cut": "brilliant", "radius": 0.34, "crownHeight": 0.17, "pavilionDepth": 0.32, "translation": [0.0, 1.80, -5.85], "material": "ReliquaryDiamond"}),
        ("object_add_primitive", {"kind": "torus", "name": "RelicHalo", "majorRadius": 0.58, "minorRadius": 0.04, "segments": 36, "translation": [0.0, 2.22, -5.85], "rotationDegrees": [90.0, 0.0, 0.0], "material": "BrushedAltarGold"}),
        ("object_add_lantern_post", {"name": "SanctuaryCandelabra_L", "height": 2.55, "baseRadius": 0.15, "armReach": 0.36, "translation": [-2.35, 0.48, -5.6], "ironMaterial": "BrushedAltarGold", "glassMaterial": "CandleFlame"}),
        ("object_add_lantern_post", {"name": "SanctuaryCandelabra_R", "height": 2.55, "baseRadius": 0.15, "armReach": 0.36, "translation": [2.35, 0.48, -5.6], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "BrushedAltarGold", "glassMaterial": "CandleFlame"}),
        # Dramatic Chiaroscuro Cathedral Lighting + Subtle Golden Incense Mist
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.015, 0.014, 0.022],
            "exposureStops": -0.45,
            "ambientIntensity": 0.12,
            "hdriRotationDegrees": 45.0,
            "hdriBackgroundBlur": 0.30,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "AltarSanctuarySpot", "kind": "spot", "position": [0.0, 6.2, -3.2], "target": [0.0, 1.5, -5.85], "color": [1.0, 0.86, 0.58], "intensity": 165.0, "range": 18.0, "innerConeDegrees": 18.0, "outerConeDegrees": 42.0, "castsShadows": True}),
        ("add_area_light", {"name": "ClerestoryKey_L", "position": [-4.8, 5.8, -0.5], "target": [0.6, 1.2, -4.5], "width": 2.4, "height": 1.6, "color": [1.0, 0.88, 0.66], "intensity": 10.5, "castsShadows": True}),
        ("add_area_light", {"name": "ClerestoryFill_R", "position": [4.8, 4.8, 1.8], "target": [-0.6, 1.2, -3.5], "width": 2.2, "height": 1.6, "color": [0.45, 0.66, 1.0], "intensity": 4.2, "castsShadows": False}),
        ("object_add_light", {"name": "CandleGlow_L", "kind": "point", "position": [-2.0, 2.75, -5.5], "color": [1.0, 0.72, 0.30], "intensity": 8.5, "range": 9.0, "castsShadows": False}),
        ("object_add_light", {"name": "CandleGlow_R", "kind": "point", "position": [2.0, 2.75, -5.5], "color": [1.0, 0.72, 0.30], "intensity": 8.5, "range": 9.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.020,
            "fogColor": [0.14, 0.10, 0.07],
            "fogHeightFalloff": 0.16,
            "fogBaseHeight": 0.6,
            "fogStartDistance": 4.2,
            "fogMaxOpacity": 0.42
        }),
        ("object_add_camera", {"name": "CathedralNaveCam", "position": [0.35, 1.68, 5.2], "target": [0.0, 2.45, -6.5], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CathedralNaveCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 11.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("RenaissanceCathedral", calls)


def build_botanical_conservatory():
    macpoly_path = os.path.join(EXAMPLES, "BotanicalConservatory.macpoly")
    usdz_path = os.path.join(EXAMPLES, "BotanicalConservatory.usdz")
    png_path = os.path.join(EXAMPLES, "BotanicalConservatory.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "BotanicalConservatory"}),
        # Sunlit Victorian Botanical Conservatory PBR 2.0 + V3.9 Micro-Bumped 3D Procedural Materials
        ("material_create", {"name": "ConservatoryTerrazzo", "baseColor": [0.85, 0.80, 0.72, 1.0], "metallic": 0.0, "roughness": 0.18, "clearcoat": 0.55, "clearcoatRoughness": 0.07, "surfacePattern": "terrazzo", "patternScale": 1.45}),
        ("material_create", {"name": "PromenadeChecker", "baseColor": [0.90, 0.88, 0.84, 1.0], "metallic": 0.0, "roughness": 0.06, "clearcoat": 0.90, "clearcoatRoughness": 0.03, "surfacePattern": "checker", "patternScale": 1.25}),
        ("material_create", {"name": "FountainMarble", "baseColor": [0.92, 0.90, 0.86, 1.0], "metallic": 0.0, "roughness": 0.16, "clearcoat": 0.45, "clearcoatRoughness": 0.08, "surfacePattern": "marble", "patternScale": 1.15}),
        ("material_create", {"name": "GardenStoneWall", "baseColor": [0.68, 0.64, 0.58, 1.0], "metallic": 0.0, "roughness": 0.68, "surfacePattern": "marble", "patternScale": 0.65}),
        ("material_create", {"name": "AquaFountainWater", "baseColor": [0.12, 0.62, 0.68, 1.0], "metallic": 0.02, "roughness": 0.02, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "transmission": 0.86, "ior": 1.333}),
        ("material_create", {"name": "ConservatoryGlass", "baseColor": [0.88, 0.96, 0.95, 1.0], "metallic": 0.0, "roughness": 0.035, "clearcoat": 0.90, "transmission": 0.92, "ior": 1.50}),
        ("material_create", {"name": "VerdigrisIron", "baseColor": [0.14, 0.34, 0.28, 1.0], "metallic": 0.84, "roughness": 0.28, "surfacePattern": "brushedMetal", "patternScale": 3.8}),
        ("material_create", {"name": "TuscanTerracotta", "baseColor": [0.62, 0.24, 0.12, 1.0], "metallic": 0.0, "roughness": 0.58}),
        ("material_create", {"name": "RichPottingSoil", "baseColor": [0.10, 0.065, 0.04, 1.0], "metallic": 0.0, "roughness": 0.94}),
        ("material_create", {"name": "BotanicalBark", "baseColor": [0.24, 0.14, 0.075, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "woodGrain", "patternScale": 3.0}),
        ("material_create", {"name": "EmeraldCanopy", "baseColor": [0.08, 0.36, 0.14, 1.0], "metallic": 0.0, "roughness": 0.54}),
        ("material_create", {"name": "SpringFoliage", "baseColor": [0.20, 0.48, 0.15, 1.0], "metallic": 0.0, "roughness": 0.50}),
        ("material_create", {"name": "LoungeTeak", "baseColor": [0.36, 0.19, 0.08, 1.0], "metallic": 0.0, "roughness": 0.30, "clearcoat": 0.45, "surfacePattern": "woodGrain", "patternScale": 2.8}),
        ("material_create", {"name": "SageVelvet", "baseColor": [0.14, 0.34, 0.24, 1.0], "metallic": 0.0, "roughness": 0.84}),
        ("material_create", {"name": "WarmLanternBulb", "baseColor": [1.0, 0.86, 0.52, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [4.5, 2.7, 0.85]}),
        # Terrazzo Rotunda Floor + Inlaid Checkerboard Marble Walkway + Lush Garden Backdrop Parapet
        ("object_add_rounded_box", {"name": "RotundaFloor", "width": 22.0, "height": 0.20, "depth": 22.0, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, -0.10, 0.0], "material": "ConservatoryTerrazzo"}),
        ("object_add_rounded_box", {"name": "PromenadeWalkway", "width": 3.2, "height": 0.03, "depth": 14.0, "bevelRadius": 0.01, "segments": 2, "translation": [0.0, 0.015, 2.5], "material": "PromenadeChecker"}),
        ("object_add_rounded_box", {"name": "GardenParapet_L", "width": 5.5, "height": 1.35, "depth": 0.42, "bevelRadius": 0.04, "segments": 2, "translation": [-5.8, 0.675, -5.8], "material": "GardenStoneWall"}),
        ("object_add_rounded_box", {"name": "GardenParapet_R", "width": 5.5, "height": 1.35, "depth": 0.42, "bevelRadius": 0.04, "segments": 2, "translation": [5.8, 0.675, -5.8], "material": "GardenStoneWall"}),
        # Scenic distant botanical garden trees beyond the conservatory archway
        ("object_add_procedural_tree", {"name": "OuterGardenTree_L", "height": 5.2, "trunkRadius": 0.18, "branchDepth": 3, "seed": 701, "translation": [-4.5, 0.0, -9.2], "barkMaterial": "BotanicalBark", "foliageMaterial": "EmeraldCanopy"}),
        ("object_add_procedural_tree", {"name": "OuterGardenTree_R", "height": 5.5, "trunkRadius": 0.18, "branchDepth": 3, "seed": 809, "translation": [4.8, 0.0, -9.6], "barkMaterial": "BotanicalBark", "foliageMaterial": "SpringFoliage"}),
        ("object_add_procedural_tree", {"name": "OuterGardenTree_C", "height": 4.6, "trunkRadius": 0.15, "branchDepth": 3, "seed": 911, "translation": [0.4, 0.0, -11.5], "barkMaterial": "BotanicalBark", "foliageMaterial": "EmeraldCanopy"}),
        # Monumental Centerpiece: 2-Tier Carrara Marble Courtyard Fountain with Aqua Water & Plume!
        ("object_add_fountain", {"name": "GrandCourtyardFountain", "basinRadius": 1.62, "height": 2.40, "tiers": 2, "segments": 40, "translation": [0.0, 0.0, -0.85], "stoneMaterial": "FountainMarble", "waterMaterial": "AquaFountainWater"}),
        # Soaring Crystal Geodesic Conservatory Glass Dome elevated atop the 4.2m fluted colonnade!
        ("object_add_geodesic_dome", {"name": "GlassConservatoryDome", "radius": 6.4, "subdivisions": 2, "hemisphere": True, "wallThickness": 0.05, "translation": [0.0, 4.25, -1.2], "material": "ConservatoryGlass"}),
        ("object_add_primitive", {"kind": "torus", "name": "DomeCorniceRing", "majorRadius": 6.4, "minorRadius": 0.12, "segments": 48, "translation": [0.0, 4.25, -1.2], "material": "VerdigrisIron"}),
        # Classical Marble Conservatory Archway & Fluted Columns supporting the glass dome cornice
        ("object_add_archway", {"name": "ConservatoryArch_Back", "style": "semicircular", "span": 6.2, "openingHeight": 4.25, "thickness": 0.50, "depth": 0.62, "segments": 32, "translation": [0.0, 0.0, -5.6], "material": "FountainMarble"}),
        ("object_add_fluted_column", {"name": "RotundaCol_L1", "height": 4.25, "radius": 0.26, "flutes": 18, "translation": [-4.4, 0.0, -3.6], "material": "FountainMarble"}),
        ("object_add_fluted_column", {"name": "RotundaCol_R1", "height": 4.25, "radius": 0.26, "flutes": 18, "translation": [4.4, 0.0, -3.6], "material": "FountainMarble"}),
        ("object_add_fluted_column", {"name": "RotundaCol_L2", "height": 4.25, "radius": 0.26, "flutes": 18, "translation": [-5.2, 0.0, 0.5], "material": "FountainMarble"}),
        ("object_add_fluted_column", {"name": "RotundaCol_R2", "height": 4.25, "radius": 0.26, "flutes": 18, "translation": [5.2, 0.0, 0.5], "material": "FountainMarble"}),
        # Four Neoclassical Botanical Urn Planters with Thriving Branching Trees!
        ("object_add_planter", {"name": "UrnPlanter_FL", "radius": 0.54, "height": 0.78, "segments": 32, "translation": [-3.05, 0.0, 1.35], "potMaterial": "TuscanTerracotta", "soilMaterial": "RichPottingSoil"}),
        ("object_add_procedural_tree", {"name": "ConservatoryTree_FL", "height": 2.45, "trunkRadius": 0.08, "branchDepth": 3, "seed": 117, "translation": [-3.05, 0.70, 1.35], "barkMaterial": "BotanicalBark", "foliageMaterial": "EmeraldCanopy"}),
        ("object_add_planter", {"name": "UrnPlanter_FR", "radius": 0.54, "height": 0.78, "segments": 32, "translation": [3.05, 0.0, 1.35], "potMaterial": "TuscanTerracotta", "soilMaterial": "RichPottingSoil"}),
        ("object_add_procedural_tree", {"name": "ConservatoryTree_FR", "height": 2.40, "trunkRadius": 0.08, "branchDepth": 3, "seed": 233, "translation": [3.05, 0.70, 1.35], "barkMaterial": "BotanicalBark", "foliageMaterial": "SpringFoliage"}),
        ("object_add_planter", {"name": "UrnPlanter_BL", "radius": 0.58, "height": 0.84, "segments": 32, "translation": [-3.25, 0.0, -3.55], "potMaterial": "FountainMarble", "soilMaterial": "RichPottingSoil"}),
        ("object_add_procedural_tree", {"name": "ConservatoryTree_BL", "height": 2.85, "trunkRadius": 0.095, "branchDepth": 3, "seed": 319, "translation": [-3.25, 0.76, -3.55], "barkMaterial": "BotanicalBark", "foliageMaterial": "SpringFoliage"}),
        ("object_add_planter", {"name": "UrnPlanter_BR", "radius": 0.58, "height": 0.84, "segments": 32, "translation": [3.25, 0.0, -3.55], "potMaterial": "FountainMarble", "soilMaterial": "RichPottingSoil"}),
        ("object_add_procedural_tree", {"name": "ConservatoryTree_BR", "height": 2.80, "trunkRadius": 0.095, "branchDepth": 3, "seed": 411, "translation": [3.25, 0.76, -3.55], "barkMaterial": "BotanicalBark", "foliageMaterial": "EmeraldCanopy"}),
        # Flanking Garden Teak & Sage Velvet Lounge Chairs + Verdigris Conservatory Lantern Posts
        ("object_add_midcentury_chair", {"name": "GardenChair_L", "translation": [-2.70, 0.0, -0.85], "rotationDegrees": [0.0, 58.0, 0.0], "woodMaterial": "LoungeTeak", "upholsteryMaterial": "SageVelvet"}),
        ("object_add_midcentury_chair", {"name": "GardenChair_R", "translation": [2.70, 0.0, -0.85], "rotationDegrees": [0.0, -58.0, 0.0], "woodMaterial": "LoungeTeak", "upholsteryMaterial": "SageVelvet"}),
        ("object_add_lantern_post", {"name": "ConservatoryLamp_L", "height": 2.85, "baseRadius": 0.15, "armReach": 0.36, "translation": [-2.15, 0.0, -4.65], "ironMaterial": "VerdigrisIron", "glassMaterial": "WarmLanternBulb"}),
        ("object_add_lantern_post", {"name": "ConservatoryLamp_R", "height": 2.85, "baseRadius": 0.15, "armReach": 0.36, "translation": [2.15, 0.0, -4.65], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "VerdigrisIron", "glassMaterial": "WarmLanternBulb"}),
        # Warm Golden Afternoon Courtyard Sun + Delicate Botanical Mist
        ("environment_set", {
            "preset": "courtyard",
            "backgroundColor": [0.40, 0.56, 0.76],
            "exposureStops": -0.52,
            "ambientIntensity": 0.30,
            "hdriRotationDegrees": 38.0,
            "hdriBackgroundBlur": 0.16,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "GoldenAfternoonSun", "kind": "directional", "position": [13.0, 9.5, 6.5], "target": [0.0, 1.0, -1.0], "color": [1.0, 0.89, 0.70], "intensity": 3.4, "castsShadows": True}),
        ("add_area_light", {"name": "ZenithGlassFill", "position": [-3.0, 6.8, 2.5], "target": [0.0, 1.0, -0.8], "width": 3.5, "height": 2.5, "color": [0.76, 0.90, 1.0], "intensity": 3.2, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.014,
            "fogColor": [0.68, 0.76, 0.78],
            "fogHeightFalloff": 0.24,
            "fogBaseHeight": 0.4,
            "fogStartDistance": 7.5,
            "fogMaxOpacity": 0.42
        }),
        ("object_add_camera", {"name": "ConservatoryHeroCam", "position": [0.60, 1.92, 5.65], "target": [0.0, 1.72, -1.4], "focalLengthMM": 24.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ConservatoryHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 3.8, "focusDistance": 6.6, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("BotanicalConservatory", calls)


def build_kyoto_autumn_temple():
    macpoly_path = os.path.join(EXAMPLES, "KyotoAutumnTemple.macpoly")
    usdz_path = os.path.join(EXAMPLES, "KyotoAutumnTemple.usdz")
    png_path = os.path.join(EXAMPLES, "KyotoAutumnTemple.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "KyotoAutumnTemple"}),
        # Kyoto Golden-Hour Autumn Temple PBR 2.0 + 3D Procedural Micro-Bump Materials
        ("material_create", {"name": "MirrorPondWater", "baseColor": [0.02, 0.045, 0.055, 1.0], "metallic": 0.06, "roughness": 0.02, "clearcoat": 1.0, "clearcoatRoughness": 0.015}),
        ("material_create", {"name": "KyotoSlateTile", "baseColor": [0.11, 0.13, 0.16, 1.0], "metallic": 0.12, "roughness": 0.36, "clearcoat": 0.35, "surfacePattern": "checker", "patternScale": 4.2}),
        ("material_create", {"name": "TempleCedarWood", "baseColor": [0.28, 0.14, 0.065, 1.0], "metallic": 0.0, "roughness": 0.44, "clearcoat": 0.30, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "VermilionLacquer", "baseColor": [0.76, 0.09, 0.045, 1.0], "metallic": 0.04, "roughness": 0.22, "clearcoat": 0.78, "clearcoatRoughness": 0.06}),
        ("material_create", {"name": "ObsidianCap", "baseColor": [0.025, 0.026, 0.030, 1.0], "metallic": 0.08, "roughness": 0.34, "clearcoat": 0.22}),
        ("material_create", {"name": "TempleGranite", "baseColor": [0.34, 0.33, 0.31, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "marble", "patternScale": 1.5}),
        ("material_create", {"name": "WarmShojiGlow", "baseColor": [1.0, 0.76, 0.34, 1.0], "metallic": 0.0, "roughness": 0.22, "emissive": [2.2, 1.05, 0.22]}),
        ("material_create", {"name": "GildedFinialGold", "baseColor": [0.96, 0.78, 0.30, 1.0], "metallic": 0.98, "roughness": 0.18, "surfacePattern": "brushedMetal", "patternScale": 4.0}),
        ("material_create", {"name": "MapleBark", "baseColor": [0.18, 0.12, 0.08, 1.0], "metallic": 0.0, "roughness": 0.85, "surfacePattern": "woodGrain", "patternScale": 3.0}),
        ("material_create", {"name": "CrimsonMaple", "baseColor": [0.74, 0.08, 0.04, 1.0], "metallic": 0.0, "roughness": 0.58}),
        ("material_create", {"name": "AmberMaple", "baseColor": [0.88, 0.42, 0.05, 1.0], "metallic": 0.0, "roughness": 0.56}),
        ("material_create", {"name": "MistyMountainRock", "baseColor": [0.16, 0.18, 0.22, 1.0], "metallic": 0.0, "roughness": 0.88}),
        # Mirror-calm Kyoto temple pond
        ("object_add_primitive", {"kind": "plane", "name": "TempleMirrorPond", "size": 90.0, "translation": [0.0, 0.0, -8.0], "material": "MirrorPondWater"}),
        # Distant misty Kyoto mountain ridge silhouette
        ("object_add_cliff_island", {"name": "ArashiyamaPeak_L", "radius": 11.0, "height": 8.5, "plateauRadius": 2.4, "seed": 211, "segments": 32, "translation": [-13.5, -0.5, -24.0], "material": "MistyMountainRock"}),
        ("object_add_cliff_island", {"name": "ArashiyamaPeak_R", "radius": 12.5, "height": 9.8, "plateauRadius": 2.6, "seed": 313, "segments": 32, "translation": [12.0, -0.5, -26.0], "material": "MistyMountainRock"}),
        # Granite Temple Sanctuary Island Platform rising gently out of the pond
        ("object_add_rounded_box", {"name": "TempleGraniteBase", "width": 8.6, "height": 0.85, "depth": 7.6, "bevelRadius": 0.08, "segments": 2, "translation": [-0.5, 0.35, -5.8], "material": "TempleGranite"}),
        ("object_add_rounded_box", {"name": "TempleVerandaDeck", "width": 6.4, "height": 0.24, "depth": 6.0, "bevelRadius": 0.04, "segments": 2, "translation": [-0.5, 0.88, -5.8], "material": "TempleCedarWood"}),
        # 3-Tiered Kyoto Autumn Pagoda: dark timber walls + warm glowing amber shoji lattice windows!
        # Tier 1
        ("object_add_rounded_box", {"name": "PagodaCore_T1", "width": 4.2, "height": 2.05, "depth": 4.2, "bevelRadius": 0.04, "segments": 2, "translation": [-0.5, 2.02, -5.8], "material": "TempleCedarWood"}),
        ("object_add_rounded_box", {"name": "PagodaShoji_T1_L", "width": 1.15, "height": 1.35, "depth": 4.30, "bevelRadius": 0.02, "segments": 2, "translation": [-1.50, 2.02, -5.8], "material": "WarmShojiGlow"}),
        ("object_add_rounded_box", {"name": "PagodaShoji_T1_C", "width": 1.05, "height": 1.35, "depth": 4.30, "bevelRadius": 0.02, "segments": 2, "translation": [-0.50, 2.02, -5.8], "material": "WarmShojiGlow"}),
        ("object_add_rounded_box", {"name": "PagodaShoji_T1_R", "width": 1.15, "height": 1.35, "depth": 4.30, "bevelRadius": 0.02, "segments": 2, "translation": [0.50, 2.02, -5.8], "material": "WarmShojiGlow"}),
        ("object_add_rounded_box", {"name": "PagodaFrame_T1A", "width": 4.45, "height": 0.14, "depth": 4.45, "bevelRadius": 0.02, "segments": 2, "translation": [-0.5, 2.02, -5.8], "material": "TempleCedarWood"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "PagodaCol_FL", "radius": 0.13, "height": 2.15, "segments": 16, "translation": [-2.75, 2.05, -3.55], "material": "VermilionLacquer"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "PagodaCol_FR", "radius": 0.13, "height": 2.15, "segments": 16, "translation": [1.75, 2.05, -3.55], "material": "VermilionLacquer"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "PagodaCol_BL", "radius": 0.13, "height": 2.15, "segments": 16, "translation": [-2.75, 2.05, -8.05], "material": "VermilionLacquer"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "PagodaCol_BR", "radius": 0.13, "height": 2.15, "segments": 16, "translation": [1.75, 2.05, -8.05], "material": "VermilionLacquer"}),
        ("object_add_pagoda_roof", {"name": "PagodaRoof_T1", "width": 6.8, "depth": 6.8, "height": 1.35, "eaveFlare": 0.36, "segments": 14, "translation": [-0.5, 2.95, -5.8], "tileMaterial": "KyotoSlateTile", "soffitMaterial": "TempleCedarWood"}),
        # Tier 2
        ("object_add_rounded_box", {"name": "PagodaCore_T2", "width": 3.2, "height": 1.65, "depth": 3.2, "bevelRadius": 0.04, "segments": 2, "translation": [-0.5, 4.95, -5.8], "material": "TempleCedarWood"}),
        ("object_add_rounded_box", {"name": "PagodaShoji_T2_L", "width": 0.95, "height": 1.05, "depth": 3.30, "bevelRadius": 0.02, "segments": 2, "translation": [-1.20, 4.95, -5.8], "material": "WarmShojiGlow"}),
        ("object_add_rounded_box", {"name": "PagodaShoji_T2_R", "width": 0.95, "height": 1.05, "depth": 3.30, "bevelRadius": 0.02, "segments": 2, "translation": [0.20, 4.95, -5.8], "material": "WarmShojiGlow"}),
        ("object_add_rounded_box", {"name": "PagodaTrim_T2", "width": 3.45, "height": 0.14, "depth": 3.45, "bevelRadius": 0.02, "segments": 2, "translation": [-0.5, 4.95, -5.8], "material": "VermilionLacquer"}),
        ("object_add_pagoda_roof", {"name": "PagodaRoof_T2", "width": 5.4, "depth": 5.4, "height": 1.25, "eaveFlare": 0.40, "segments": 14, "translation": [-0.5, 5.65, -5.8], "tileMaterial": "KyotoSlateTile", "soffitMaterial": "TempleCedarWood"}),
        # Tier 3
        ("object_add_rounded_box", {"name": "PagodaCore_T3", "width": 2.2, "height": 1.35, "depth": 2.2, "bevelRadius": 0.04, "segments": 2, "translation": [-0.5, 7.35, -5.8], "material": "TempleCedarWood"}),
        ("object_add_rounded_box", {"name": "PagodaShoji_T3", "width": 1.25, "height": 0.82, "depth": 2.30, "bevelRadius": 0.02, "segments": 2, "translation": [-0.5, 7.35, -5.8], "material": "WarmShojiGlow"}),
        ("object_add_pagoda_roof", {"name": "PagodaRoof_T3", "width": 4.2, "depth": 4.2, "height": 1.20, "eaveFlare": 0.44, "segments": 14, "translation": [-0.5, 7.95, -5.8], "tileMaterial": "KyotoSlateTile", "soffitMaterial": "TempleCedarWood"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "SorinGoldSpire", "radius": 0.07, "height": 1.75, "segments": 16, "translation": [-0.5, 10.18, -5.8], "material": "GildedFinialGold"}),
        ("object_add_primitive", {"kind": "sphere", "name": "SorinGoldOrb", "radius": 0.18, "segments": 20, "translation": [-0.5, 9.52, -5.8], "material": "GildedFinialGold"}),
        # Iconic Vermilion & Obsidian Shinto Torii Gate standing in the mirror pond!
        ("object_add_torii_gate", {"name": "LakeShintoTorii", "span": 3.6, "height": 4.5, "pillarRadius": 0.19, "segments": 24, "translation": [4.1, -0.05, 0.2], "rotationDegrees": [0.0, -28.0, 0.0], "vermilionMaterial": "VermilionLacquer", "capMaterial": "ObsidianCap"}),
        # Graceful Wooden Arched Temple Footbridge leading to the sanctuary island
        ("object_add_arched_bridge", {"name": "TemplePondBridge", "span": 5.2, "width": 1.65, "archRise": 0.85, "deckThickness": 0.18, "parapetHeight": 0.62, "segments": 28, "translation": [-2.8, 0.0, 0.8], "rotationDegrees": [0.0, 72.0, 0.0], "material": "VermilionLacquer"}),
        # Blazing Crimson & Amber Japanese Autumn Maples flanking the temple island!
        ("object_add_procedural_tree", {"name": "AutumnMaple_L", "height": 4.4, "trunkRadius": 0.15, "branchDepth": 3, "seed": 401, "translation": [-5.2, 0.65, -4.4], "barkMaterial": "MapleBark", "foliageMaterial": "CrimsonMaple"}),
        ("object_add_procedural_tree", {"name": "AutumnMaple_R", "height": 4.1, "trunkRadius": 0.14, "branchDepth": 3, "seed": 509, "translation": [4.3, 0.65, -6.2], "barkMaterial": "MapleBark", "foliageMaterial": "AmberMaple"}),
        ("object_add_procedural_tree", {"name": "AutumnMaple_FG", "height": 3.5, "trunkRadius": 0.12, "branchDepth": 3, "seed": 617, "translation": [-6.2, 0.0, 2.2], "barkMaterial": "MapleBark", "foliageMaterial": "AmberMaple"}),
        # Warm glowing temple entrance lanterns
        ("object_add_lantern_post", {"name": "ShrineLamp_L", "height": 2.4, "baseRadius": 0.14, "armReach": 0.30, "translation": [-2.2, 0.78, -2.3], "ironMaterial": "ObsidianCap", "glassMaterial": "WarmShojiGlow"}),
        ("object_add_lantern_post", {"name": "ShrineLamp_R", "height": 2.4, "baseRadius": 0.14, "armReach": 0.30, "translation": [1.4, 0.78, -2.3], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "ObsidianCap", "glassMaterial": "WarmShojiGlow"}),
        # Golden Sunset Atmosphere + Warm Reflections & Kyoto Evening Mist!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.16, 0.10, 0.14],
            "exposureStops": -0.40,
            "ambientIntensity": 0.24,
            "hdriRotationDegrees": 155.0,
            "hdriBackgroundBlur": 0.20,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "KyotoSunsetSun", "kind": "directional", "position": [-16.0, 7.5, 10.0], "target": [0.0, 3.0, -5.0], "color": [1.0, 0.68, 0.36], "intensity": 2.8, "castsShadows": True}),
        ("object_add_light", {"name": "ShojiSanctuaryWarmth", "kind": "point", "position": [-0.5, 2.6, -2.6], "color": [1.0, 0.74, 0.34], "intensity": 22.0, "range": 14.0, "castsShadows": True}),
        ("object_add_light", {"name": "ToriiRimGlow", "kind": "point", "position": [4.1, 3.4, 1.4], "color": [1.0, 0.65, 0.32], "intensity": 12.0, "range": 10.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema"}),
        ("configure_atmosphere", {
            "fogDensity": 0.022,
            "fogColor": [0.42, 0.22, 0.19],
            "fogHeightFalloff": 0.14,
            "fogBaseHeight": 0.4,
            "fogStartDistance": 8.0,
            "fogMaxOpacity": 0.76
        }),
        ("object_add_camera", {"name": "KyotoHeroCam", "position": [2.8, 2.65, 13.4], "target": [0.3, 4.15, -4.6], "focalLengthMM": 28.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "KyotoHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 17.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("KyotoAutumnTemple", calls)


def build_jade_tea_ceremony():
    macpoly_path = os.path.join(EXAMPLES, "JadeTeaCeremony.macpoly")
    usdz_path = os.path.join(EXAMPLES, "JadeTeaCeremony.usdz")
    png_path = os.path.join(EXAMPLES, "JadeTeaCeremony.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "JadeTeaCeremony"}),
        # V4.1 Physically-Based Subsurface Scattering (SSS) Imperial Jade, Beeswax & Celadon Porcelain!
        ("material_create", {"name": "ImperialJade", "baseColor": [0.022, 0.15, 0.075, 1.0], "metallic": 0.0, "roughness": 0.10, "clearcoat": 0.92, "clearcoatRoughness": 0.04, "surfacePattern": "marble", "patternScale": 3.4, "subsurface": 0.48, "subsurfaceColor": [0.05, 0.54, 0.22]}),
        ("material_create", {"name": "CeladonPorcelain", "baseColor": [0.64, 0.76, 0.68, 1.0], "metallic": 0.0, "roughness": 0.12, "clearcoat": 0.90, "clearcoatRoughness": 0.04, "subsurface": 0.36, "subsurfaceColor": [0.35, 0.74, 0.52]}),
        ("material_create", {"name": "WarmBeeswax", "baseColor": [0.80, 0.56, 0.22, 1.0], "metallic": 0.0, "roughness": 0.30, "clearcoat": 0.25, "clearcoatRoughness": 0.16, "subsurface": 0.70, "subsurfaceColor": [1.0, 0.34, 0.05]}),
        ("material_create", {"name": "AlabasterOrb", "baseColor": [0.84, 0.78, 0.70, 1.0], "metallic": 0.0, "roughness": 0.20, "clearcoat": 0.40, "surfacePattern": "marble", "patternScale": 2.4, "subsurface": 0.52, "subsurfaceColor": [0.95, 0.52, 0.22]}),
        ("material_create", {"name": "CandleWick", "baseColor": [0.04, 0.035, 0.03, 1.0], "metallic": 0.0, "roughness": 0.95}),
        ("material_create", {"name": "CandleFlameGlow", "baseColor": [1.0, 0.88, 0.48, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [14.0, 7.8, 1.8]}),
        ("material_create", {"name": "CeremonyWalnut", "baseColor": [0.18, 0.09, 0.04, 1.0], "metallic": 0.0, "roughness": 0.24, "clearcoat": 0.65, "clearcoatRoughness": 0.08, "surfacePattern": "woodGrain", "patternScale": 2.8}),
        ("material_create", {"name": "DarkEmperadorTable", "baseColor": [0.035, 0.038, 0.045, 1.0], "metallic": 0.0, "roughness": 0.14, "clearcoat": 0.72, "clearcoatRoughness": 0.06, "surfacePattern": "marble", "patternScale": 1.4}),
        ("material_create", {"name": "BrushedBrassTrim", "baseColor": [0.92, 0.74, 0.34, 1.0], "metallic": 0.96, "roughness": 0.20, "surfacePattern": "brushedMetal", "patternScale": 5.0}),
        ("material_create", {"name": "MatchaTeaSurface", "baseColor": [0.10, 0.32, 0.07, 1.0], "metallic": 0.0, "roughness": 0.04, "clearcoat": 1.0}),
        # Dark Nero Marquina Marble Table + Carved Walnut Tea Ceremony Tray with Brass Rim
        ("object_add_rounded_box", {"name": "MarbleCeremonyTable", "width": 8.0, "height": 0.20, "depth": 6.0, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, -0.10, 0.0], "material": "DarkEmperadorTable"}),
        ("object_add_rounded_box", {"name": "WalnutTeaTray", "width": 2.25, "height": 0.08, "depth": 1.38, "bevelRadius": 0.025, "segments": 2, "translation": [0.0, 0.04, 0.0], "material": "CeremonyWalnut"}),
        ("object_add_rounded_box", {"name": "TrayBrassInlay", "width": 2.30, "height": 0.03, "depth": 1.43, "bevelRadius": 0.01, "segments": 2, "translation": [0.0, 0.025, 0.0], "material": "BrushedBrassTrim"}),
        # Hero Centerpiece: Backlit Luminous Imperial Jade Teapot (V4.1 Subsurface Scattering!)
        ("object_add_ceramic_teapot", {"name": "ImperialJadeTeapot", "bodyRadius": 0.36, "height": 0.52, "segments": 40, "translation": [-0.14, 0.08, -0.02], "rotationDegrees": [0.0, -22.0, 0.0], "bodyMaterial": "ImperialJade", "lidMaterial": "ImperialJade"}),
        # Matching Translucent Celadon Porcelain Teacups with Matcha Tea
        ("object_add_planter", {"name": "CeladonCup_1", "radius": 0.13, "height": 0.17, "segments": 32, "translation": [0.56, 0.08, 0.24], "potMaterial": "CeladonPorcelain", "soilMaterial": "MatchaTeaSurface"}),
        ("object_add_planter", {"name": "CeladonCup_2", "radius": 0.12, "height": 0.16, "segments": 32, "translation": [0.22, 0.08, 0.42], "potMaterial": "CeladonPorcelain", "soilMaterial": "MatchaTeaSurface"}),
        # Three Sculpted Beeswax Pillar Candles radiating warm golden-orange Subsurface Scattering glow!
        ("object_add_pillar_candle", {"name": "BeeswaxCandle_Tall", "radius": 0.105, "height": 0.46, "segments": 32, "translation": [-0.90, 0.08, -0.26], "waxMaterial": "WarmBeeswax", "wickMaterial": "CandleWick", "flameMaterial": "CandleFlameGlow"}),
        ("object_add_pillar_candle", {"name": "BeeswaxCandle_Mid", "radius": 0.09, "height": 0.29, "segments": 32, "translation": [-0.68, 0.08, -0.40], "waxMaterial": "WarmBeeswax", "wickMaterial": "CandleWick", "flameMaterial": "CandleFlameGlow"}),
        ("object_add_pillar_candle", {"name": "BeeswaxCandle_Right", "radius": 0.095, "height": 0.35, "segments": 32, "translation": [0.90, 0.08, -0.26], "waxMaterial": "WarmBeeswax", "wickMaterial": "CandleWick", "flameMaterial": "CandleFlameGlow"}),
        # Luminous Alabaster Zen Stone Sphere beside the tray
        ("object_add_primitive", {"kind": "sphere", "name": "AlabasterZenStone", "radius": 0.145, "segments": 32, "translation": [0.74, 0.225, -0.02], "material": "AlabasterOrb"}),
        # Background dark marble backdrop wall
        ("object_add_rounded_box", {"name": "BackdropScreen", "width": 7.5, "height": 3.8, "depth": 0.15, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, 1.85, -2.6], "material": "DarkEmperadorTable"}),
        # Dramatic Backlit Chiaroscuro Studio Lighting engineered to showcase V4.1 Subsurface Scattering!
        ("environment_set", {
            "preset": "keyFillRim",
            "backgroundColor": [0.015, 0.018, 0.022],
            "exposureStops": -0.35,
            "ambientIntensity": 0.12,
            "hdriRotationDegrees": 140.0,
            "hdriBackgroundBlur": 0.35,
            "hdriVisibleInBackground": False
        }),
        # Focused golden backlight behind the jade teapot & alabaster stone -> rich emerald translucent glow!
        ("add_area_light", {"name": "SubsurfaceBacklight", "position": [-0.20, 0.65, -1.55], "target": [0.0, 0.30, 0.05], "width": 1.15, "height": 0.75, "color": [1.0, 0.86, 0.56], "intensity": 6.8, "castsShadows": True}),
        ("add_area_light", {"name": "SoftKeyTopRight", "position": [1.55, 1.50, 1.35], "target": [-0.05, 0.28, 0.0], "width": 1.1, "height": 0.85, "color": [0.96, 0.98, 1.0], "intensity": 4.2, "castsShadows": True}),
        # Warm point lights right at the candle flames so the beeswax pillars glow with honey-amber SSS!
        ("object_add_light", {"name": "CandleFlameLight_L", "kind": "point", "position": [-0.88, 0.56, -0.26], "color": [1.0, 0.62, 0.18], "intensity": 1.8, "range": 3.0, "castsShadows": False}),
        ("object_add_light", {"name": "CandleFlameLight_R", "kind": "point", "position": [0.90, 0.46, -0.26], "color": [1.0, 0.62, 0.18], "intensity": 1.5, "range": 2.8, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema"}),
        ("object_add_camera", {"name": "TeaMacroCam", "position": [0.34, 0.92, 3.08], "target": [0.0, 0.28, -0.04], "focalLengthMM": 48.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "TeaMacroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.2, "focusDistance": 3.16, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("JadeTeaCeremony", calls)


def build_hypercar_studio_reveal():
    macpoly_path = os.path.join(EXAMPLES, "HypercarStudioReveal.macpoly")
    usdz_path = os.path.join(EXAMPLES, "HypercarStudioReveal.usdz")
    png_path = os.path.join(EXAMPLES, "HypercarStudioReveal.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "HypercarStudioReveal"}),
        # Automotive Keynote Studio PBR 2.0 Materials + V4.2 AgX Cinema Filmic View Transform!
        ("material_create", {"name": "LiquidCrimsonPaint", "baseColor": [0.68, 0.025, 0.035, 1.0], "metallic": 0.72, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.025}),
        ("material_create", {"name": "TintedCanopyGlass", "baseColor": [0.03, 0.04, 0.06, 1.0], "metallic": 0.12, "roughness": 0.03, "clearcoat": 1.0, "clearcoatRoughness": 0.015}),
        ("material_create", {"name": "ForgedCarbonAero", "baseColor": [0.045, 0.048, 0.054, 1.0], "metallic": 0.18, "roughness": 0.28, "clearcoat": 0.45, "surfacePattern": "checker", "patternScale": 24.0}),
        ("material_create", {"name": "SignatureLEDBlade", "baseColor": [1.0, 0.96, 0.88, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [14.0, 12.5, 10.0]}),
        ("material_create", {"name": "PerformanceTire", "baseColor": [0.035, 0.036, 0.040, 1.0], "metallic": 0.0, "roughness": 0.68}),
        ("material_create", {"name": "ForgedBrushedRim", "baseColor": [0.84, 0.86, 0.90, 1.0], "metallic": 0.98, "roughness": 0.16, "surfacePattern": "brushedMetal", "patternScale": 6.5}),
        ("material_create", {"name": "GoldBrakeCaliper", "baseColor": [0.96, 0.68, 0.16, 1.0], "metallic": 0.92, "roughness": 0.18, "clearcoat": 0.8}),
        ("material_create", {"name": "StudioObsidianFloor", "baseColor": [0.04, 0.044, 0.052, 1.0], "metallic": 0.04, "roughness": 0.10, "clearcoat": 0.88, "clearcoatRoughness": 0.04, "surfacePattern": "marble", "patternScale": 0.65}),
        ("material_create", {"name": "TurntableRimGlow", "baseColor": [0.22, 0.68, 1.0, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [2.2, 5.4, 9.0]}),
        ("material_create", {"name": "SoftboxLightStrip", "baseColor": [1.0, 0.98, 0.95, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [7.5, 7.2, 6.8]}),
        # Dark Mirror-Polished Reveal Stage + Circular Turntable Plinth with Cyan Halo Ring
        ("object_add_rounded_box", {"name": "KeynoteStageFloor", "width": 24.0, "height": 0.20, "depth": 24.0, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, -0.10, 0.0], "material": "StudioObsidianFloor"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RevealTurntable", "radius": 3.45, "height": 0.12, "segments": 64, "translation": [0.0, 0.06, 0.0], "material": "StudioObsidianFloor"}),
        ("object_add_primitive", {"kind": "torus", "name": "TurntableNeonRing", "majorRadius": 3.48, "minorRadius": 0.028, "segments": 64, "translation": [0.0, 0.11, 0.0], "material": "TurntableRimGlow"}),
        # Sculpted Liquid-Crimson Concept Hypercar resting on the turntable (rotated 3/4 hero angle)
        ("object_add_concept_supercar", {"name": "ApexV12Hypercar", "length": 4.65, "width": 2.04, "height": 1.16, "segments": 28, "translation": [0.0, 0.12, 0.0], "bodyMaterial": "LiquidCrimsonPaint", "glassMaterial": "TintedCanopyGlass", "ledMaterial": "SignatureLEDBlade", "carbonMaterial": "ForgedCarbonAero"}),
        # Four Forged Split-Spoke Alloy Wheels positioned cleanly inside the sculpted wheel arches!
        ("object_add_alloy_wheel", {"name": "Wheel_FL", "radius": 0.365, "width": 0.28, "spokes": 5, "segments": 32, "translation": [ 0.90, 0.12,  1.29], "tireMaterial": "PerformanceTire", "rimMaterial": "ForgedBrushedRim", "brakeMaterial": "GoldBrakeCaliper"}),
        ("object_add_alloy_wheel", {"name": "Wheel_FR", "radius": 0.365, "width": 0.28, "spokes": 5, "segments": 32, "translation": [-0.90, 0.12,  1.29], "tireMaterial": "PerformanceTire", "rimMaterial": "ForgedBrushedRim", "brakeMaterial": "GoldBrakeCaliper"}),
        ("object_add_alloy_wheel", {"name": "Wheel_RL", "radius": 0.385, "width": 0.32, "spokes": 5, "segments": 32, "translation": [ 0.92, 0.12, -1.29], "tireMaterial": "PerformanceTire", "rimMaterial": "ForgedBrushedRim", "brakeMaterial": "GoldBrakeCaliper"}),
        ("object_add_alloy_wheel", {"name": "Wheel_RR", "radius": 0.385, "width": 0.32, "spokes": 5, "segments": 32, "translation": [-0.92, 0.12, -1.29], "tireMaterial": "PerformanceTire", "rimMaterial": "ForgedBrushedRim", "brakeMaterial": "GoldBrakeCaliper"}),
        # Overhead Architectural LED Light Ribbons (creating iconic studio specular stripes across the bodywork!)
        ("object_add_rounded_box", {"name": "LightRibbon_Center", "width": 0.38, "height": 0.06, "depth": 6.8, "bevelRadius": 0.01, "segments": 2, "translation": [0.0, 3.65, 0.0], "material": "SoftboxLightStrip"}),
        ("object_add_rounded_box", {"name": "LightRibbon_SideL", "width": 0.28, "height": 0.06, "depth": 6.2, "bevelRadius": 0.01, "segments": 2, "translation": [2.25, 3.25, 0.0], "rotationDegrees": [0.0, 0.0, -18.0], "material": "SoftboxLightStrip"}),
        ("object_add_rounded_box", {"name": "LightRibbon_SideR", "width": 0.28, "height": 0.06, "depth": 6.2, "bevelRadius": 0.01, "segments": 2, "translation": [-2.25, 3.25, 0.0], "rotationDegrees": [0.0, 0.0, 18.0], "material": "SoftboxLightStrip"}),
        # Dramatic Keynote Studio Lighting + V4.2 AgX Cinema Filmic View Transform!
        ("environment_set", {
            "preset": "keyFillRim",
            "backgroundColor": [0.015, 0.018, 0.026],
            "exposureStops": -0.25,
            "ambientIntensity": 0.18,
            "hdriRotationDegrees": 50.0,
            "hdriBackgroundBlur": 0.30,
            "hdriVisibleInBackground": False
        }),
        ("add_area_light", {"name": "OverheadKeyRibbon", "position": [0.4, 3.55, 0.4], "target": [0.0, 0.65, 0.0], "width": 1.6, "height": 5.2, "color": [1.0, 0.98, 0.95], "intensity": 9.5, "castsShadows": True}),
        ("add_area_light", {"name": "FrontRimSoftbox", "position": [3.8, 1.75, 3.4], "target": [0.0, 0.60, 0.2], "width": 2.4, "height": 1.3, "color": [0.85, 0.92, 1.0], "intensity": 8.0, "castsShadows": True}),
        ("add_area_light", {"name": "RearWarmAccent", "position": [-3.6, 1.65, -2.8], "target": [0.0, 0.65, -0.3], "width": 2.2, "height": 1.2, "color": [1.0, 0.72, 0.48], "intensity": 6.5, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx"}),
        ("configure_atmosphere", {
            "fogDensity": 0.018,
            "fogColor": [0.05, 0.07, 0.12],
            "fogHeightFalloff": 0.22,
            "fogBaseHeight": 0.2,
            "fogStartDistance": 4.5,
            "fogMaxOpacity": 0.45
        }),
        ("object_add_camera", {"name": "HypercarHeroCam", "position": [3.85, 1.32, 4.35], "target": [0.0, 0.58, 0.05], "focalLengthMM": 42.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "HypercarHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 3.2, "focusDistance": 5.65, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("HypercarStudioReveal", calls)


def build_highland_castle_keep():
    macpoly_path = os.path.join(EXAMPLES, "HighlandCastleKeep.macpoly")
    usdz_path = os.path.join(EXAMPLES, "HighlandCastleKeep.usdz")
    png_path = os.path.join(EXAMPLES, "HighlandCastleKeep.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "HighlandCastleKeep"}),
        # Scottish Highland Fortress PBR 2.0 + V4.3 3D Running-Bond Ashlar Stone Masonry (`brick`)!
        ("material_create", {"name": "HighlandLochWater", "baseColor": [0.015, 0.032, 0.052, 1.0], "metallic": 0.06, "roughness": 0.025, "clearcoat": 1.0, "clearcoatRoughness": 0.018}),
        ("material_create", {"name": "CastleAshlarStone", "baseColor": [0.46, 0.43, 0.38, 1.0], "metallic": 0.0, "roughness": 0.76, "surfacePattern": "brick", "patternScale": 0.78}),
        ("material_create", {"name": "KeepSlateSpire", "baseColor": [0.10, 0.13, 0.19, 1.0], "metallic": 0.10, "roughness": 0.42, "clearcoat": 0.30, "surfacePattern": "checker", "patternScale": 3.2}),
        ("material_create", {"name": "CragBasaltRock", "baseColor": [0.16, 0.17, 0.16, 1.0], "metallic": 0.0, "roughness": 0.88, "surfacePattern": "marble", "patternScale": 0.55}),
        ("material_create", {"name": "TorchlitWindow", "baseColor": [1.0, 0.76, 0.30, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [8.5, 4.2, 0.95]}),
        ("material_create", {"name": "HighlandPineBark", "baseColor": [0.18, 0.12, 0.075, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "woodGrain", "patternScale": 2.8}),
        ("material_create", {"name": "HighlandPineGreen", "baseColor": [0.07, 0.19, 0.10, 1.0], "metallic": 0.0, "roughness": 0.72}),
        ("material_create", {"name": "IronBrazier", "baseColor": [0.06, 0.065, 0.072, 1.0], "metallic": 0.86, "roughness": 0.42}),
        # Mirror-calm Scottish Highland Loch
        ("object_add_primitive", {"kind": "plane", "name": "HighlandLoch", "size": 110.0, "translation": [0.0, 0.0, -14.0], "material": "HighlandLochWater"}),
        # Rugged Basalt Fortress Crag Island + Distant Misty Highland Munros
        ("object_add_cliff_island", {"name": "CastleCragIsland", "radius": 10.5, "height": 3.2, "plateauRadius": 7.6, "seed": 777, "segments": 40, "translation": [0.0, -0.35, -7.5], "material": "CragBasaltRock"}),
        ("object_add_cliff_island", {"name": "HighlandMunro_L", "radius": 18.0, "height": 14.5, "plateauRadius": 3.2, "seed": 223, "segments": 36, "translation": [-22.0, -0.5, -34.0], "material": "CragBasaltRock"}),
        ("object_add_cliff_island", {"name": "HighlandMunro_R", "radius": 20.0, "height": 16.0, "plateauRadius": 3.6, "seed": 337, "segments": 36, "translation": [21.0, -0.5, -38.0], "material": "CragBasaltRock"}),
        # Grand Central Highland Stone Keep + Flanking Conical-Spire Turret Towers!
        ("object_add_castle_tower", {"name": "GrandCentralKeep", "radius": 2.75, "height": 10.2, "merlons": 12, "hasSpireRoof": True, "segments": 32, "translation": [0.0, 2.75, -9.2], "stoneMaterial": "CastleAshlarStone", "roofMaterial": "KeepSlateSpire"}),
        ("object_add_castle_tower", {"name": "WestWatchTurret", "radius": 1.65, "height": 7.2, "merlons": 9, "hasSpireRoof": True, "segments": 28, "translation": [-4.8, 2.75, -6.2], "stoneMaterial": "CastleAshlarStone", "roofMaterial": "KeepSlateSpire"}),
        ("object_add_castle_tower", {"name": "EastWatchTurret", "radius": 1.65, "height": 7.2, "merlons": 9, "hasSpireRoof": True, "segments": 28, "translation": [4.8, 2.75, -6.2], "stoneMaterial": "CastleAshlarStone", "roofMaterial": "KeepSlateSpire"}),
        ("object_add_castle_tower", {"name": "RearRampartTower", "radius": 1.45, "height": 8.4, "merlons": 8, "hasSpireRoof": False, "segments": 24, "translation": [-3.4, 2.75, -11.4], "stoneMaterial": "CastleAshlarStone", "roofMaterial": "KeepSlateSpire"}),
        # Crenelated Stone Curtain Walls linking the towers + Central Gothic Gatehouse Arch!
        ("object_add_battlement_wall", {"name": "CurtainWall_FL", "length": 3.8, "height": 4.2, "thickness": 1.05, "merlons": 4, "translation": [-2.75, 2.75, -5.8], "material": "CastleAshlarStone"}),
        ("object_add_battlement_wall", {"name": "CurtainWall_FR", "length": 3.8, "height": 4.2, "thickness": 1.05, "merlons": 4, "translation": [2.75, 2.75, -5.8], "material": "CastleAshlarStone"}),
        ("object_add_archway", {"name": "GatehouseArch", "style": "gothic", "span": 2.6, "openingHeight": 3.4, "thickness": 0.65, "depth": 1.35, "segments": 24, "translation": [0.0, 2.75, -5.65], "material": "CastleAshlarStone"}),
        # Warm Torchlit Arrow-Slit & Keep Hall Windows!
        ("object_add_rounded_box", {"name": "KeepWindow_Main", "width": 0.85, "height": 1.45, "depth": 0.40, "bevelRadius": 0.03, "segments": 2, "translation": [0.0, 9.2, -6.62], "material": "TorchlitWindow"}),
        ("object_add_rounded_box", {"name": "KeepWindow_LowL", "width": 0.55, "height": 1.05, "depth": 0.40, "bevelRadius": 0.03, "segments": 2, "translation": [-1.25, 6.8, -6.92], "rotationDegrees": [0.0, -25.0, 0.0], "material": "TorchlitWindow"}),
        ("object_add_rounded_box", {"name": "KeepWindow_LowR", "width": 0.55, "height": 1.05, "depth": 0.40, "bevelRadius": 0.03, "segments": 2, "translation": [1.25, 6.8, -6.92], "rotationDegrees": [0.0, 25.0, 0.0], "material": "TorchlitWindow"}),
        ("object_add_rounded_box", {"name": "TurretWindow_W", "width": 0.48, "height": 0.92, "depth": 0.35, "bevelRadius": 0.02, "segments": 2, "translation": [-4.8, 7.2, -4.65], "material": "TorchlitWindow"}),
        ("object_add_rounded_box", {"name": "TurretWindow_E", "width": 0.48, "height": 0.92, "depth": 0.35, "bevelRadius": 0.02, "segments": 2, "translation": [4.8, 7.2, -4.65], "material": "TorchlitWindow"}),
        # Iconic Arched Stone Loch Causeway Bridge leading straight into the castle gatehouse!
        ("object_add_arched_bridge", {"name": "LochCausewayBridge", "span": 9.8, "width": 2.4, "archRise": 1.75, "deckThickness": 0.32, "parapetHeight": 0.78, "segments": 32, "translation": [0.0, 0.0, 4.4], "rotationDegrees": [0.0, 90.0, 0.0], "material": "CastleAshlarStone"}),
        # Twin Burning Gatehouse Torches & Highland Pine Cluster on the crag edge
        ("object_add_lantern_post", {"name": "GateTorch_L", "height": 2.6, "baseRadius": 0.14, "armReach": 0.30, "translation": [-1.85, 2.75, -4.45], "ironMaterial": "IronBrazier", "glassMaterial": "TorchlitWindow"}),
        ("object_add_lantern_post", {"name": "GateTorch_R", "height": 2.6, "baseRadius": 0.14, "armReach": 0.30, "translation": [1.85, 2.75, -4.45], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "IronBrazier", "glassMaterial": "TorchlitWindow"}),
        ("object_add_procedural_tree", {"name": "HighlandPine_L", "height": 3.8, "trunkRadius": 0.12, "branchDepth": 3, "seed": 811, "translation": [-7.4, 2.4, -5.2], "barkMaterial": "HighlandPineBark", "foliageMaterial": "HighlandPineGreen"}),
        ("object_add_procedural_tree", {"name": "HighlandPine_R", "height": 3.4, "trunkRadius": 0.11, "branchDepth": 3, "seed": 919, "translation": [7.2, 2.4, -5.5], "barkMaterial": "HighlandPineBark", "foliageMaterial": "HighlandPineGreen"}),
        # Dramatic Scottish Highland Golden-Blue Twilight + AgX Cinema Filmic View Transform!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.04, 0.06, 0.11],
            "exposureStops": -0.30,
            "ambientIntensity": 0.24,
            "hdriRotationDegrees": 135.0,
            "hdriBackgroundBlur": 0.20,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "HighlandSunsetKey", "kind": "directional", "position": [-20.0, 12.0, 14.0], "target": [0.0, 6.0, -8.0], "color": [1.0, 0.74, 0.44], "intensity": 2.6, "castsShadows": True}),
        ("object_add_light", {"name": "GateTorchWarmth", "kind": "point", "position": [0.0, 5.0, -4.0], "color": [1.0, 0.65, 0.24], "intensity": 34.0, "range": 16.0, "castsShadows": True}),
        ("object_add_light", {"name": "KeepHallGlow", "kind": "point", "position": [0.0, 9.2, -5.8], "color": [1.0, 0.70, 0.28], "intensity": 22.0, "range": 14.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx"}),
        ("configure_atmosphere", {
            "fogDensity": 0.024,
            "fogColor": [0.16, 0.20, 0.30],
            "fogHeightFalloff": 0.12,
            "fogBaseHeight": 0.6,
            "fogStartDistance": 9.0,
            "fogMaxOpacity": 0.82
        }),
        ("object_add_camera", {"name": "HighlandHeroCam", "position": [8.6, 5.4, 17.8], "target": [-0.3, 6.8, -7.8], "focalLengthMM": 30.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "HighlandHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 25.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("HighlandCastleKeep", calls)


def build_leica_optical_atelier():
    macpoly_path = os.path.join(EXAMPLES, "LeicaOpticalAtelier.macpoly")
    usdz_path = os.path.join(EXAMPLES, "LeicaOpticalAtelier.usdz")
    png_path = os.path.join(EXAMPLES, "LeicaOpticalAtelier.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "LeicaOpticalAtelier"}),
        # Precision German Optical Atelier PBR 2.0 + Twill Carbon + Iridescent Anti-Reflective Lens Coating!
        ("material_create", {"name": "SatinTitaniumPlate", "baseColor": [0.80, 0.81, 0.83, 1.0], "metallic": 0.96, "roughness": 0.20, "surfacePattern": "brushedMetal", "patternScale": 7.5}),
        ("material_create", {"name": "TwillCarbonGrip", "baseColor": [0.055, 0.06, 0.068, 1.0], "metallic": 0.20, "roughness": 0.26, "clearcoat": 0.68, "clearcoatRoughness": 0.08, "surfacePattern": "carbonWeave", "patternScale": 5.5}),
        ("material_create", {"name": "AnodizedBlackBarrel", "baseColor": [0.04, 0.042, 0.048, 1.0], "metallic": 0.88, "roughness": 0.25, "surfacePattern": "brushedMetal", "patternScale": 9.0}),
        ("material_create", {"name": "MachinedBrassCollar", "baseColor": [0.94, 0.74, 0.30, 1.0], "metallic": 0.98, "roughness": 0.15, "surfacePattern": "brushedMetal", "patternScale": 6.5}),
        ("material_create", {"name": "CrimsonDotBadge", "baseColor": [0.80, 0.035, 0.045, 1.0], "metallic": 0.15, "roughness": 0.10, "clearcoat": 1.0}),
        ("material_create", {"name": "MultiCoatedLensGlass", "baseColor": [0.05, 0.16, 0.26, 1.0], "metallic": 0.48, "roughness": 0.018, "clearcoat": 1.0, "clearcoatRoughness": 0.01, "transmission": 0.24, "ior": 1.72, "dispersion": 0.55, "iridescence": 1.0, "iridescenceThicknessNM": 485.0}),
        ("material_create", {"name": "ViewfinderGlass", "baseColor": [0.04, 0.10, 0.16, 1.0], "metallic": 0.65, "roughness": 0.018, "clearcoat": 1.0, "clearcoatRoughness": 0.01, "iridescence": 0.95, "iridescenceThicknessNM": 420.0}),
        ("material_create", {"name": "ArtisanWalnutDesk", "baseColor": [0.22, 0.12, 0.055, 1.0], "metallic": 0.0, "roughness": 0.24, "clearcoat": 0.55, "clearcoatRoughness": 0.10, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "DarkSlateBackdrop", "baseColor": [0.03, 0.036, 0.046, 1.0], "metallic": 0.0, "roughness": 0.52, "surfacePattern": "marble", "patternScale": 0.9}),
        ("material_create", {"name": "AmberFilmReel", "baseColor": [0.86, 0.42, 0.06, 1.0], "metallic": 0.0, "roughness": 0.20, "clearcoat": 0.72, "subsurface": 0.82, "subsurfaceColor": [1.0, 0.46, 0.08]}),
        ("material_create", {"name": "WarmBokehAccent", "baseColor": [1.0, 0.82, 0.46, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [11.0, 6.8, 2.0]}),
        ("material_create", {"name": "CoolBokehAccent", "baseColor": [0.55, 0.80, 1.0, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [3.2, 6.0, 11.0]}),
        # Micro-Bumped Walnut Optical Workbench + Dark Marble Studio Backdrop
        ("object_add_rounded_box", {"name": "WalnutWorkbench", "width": 9.0, "height": 0.20, "depth": 6.5, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, -0.10, 0.0], "material": "ArtisanWalnutDesk"}),
        ("object_add_rounded_box", {"name": "AtelierBackdrop", "width": 9.0, "height": 4.6, "depth": 0.16, "bevelRadius": 0.02, "segments": 2, "translation": [0.0, 2.2, -2.9], "material": "DarkSlateBackdrop"}),
        # Hero Leica-Style Satin-Titanium & 2x2 Twill Carbon Rangefinder Camera Body!
        ("object_add_vintage_camera", {"name": "RangefinderHero", "width": 1.46, "height": 0.82, "depth": 0.36, "segments": 28, "translation": [-0.22, 0.0, 0.0], "rotationDegrees": [0.0, 18.0, 0.0], "metalMaterial": "SatinTitaniumPlate", "gripMaterial": "TwillCarbonGrip", "glassMaterial": "ViewfinderGlass"}),
        # Coaxially Mounted 50mm f/1.4 Prime Cinema Lens extending cleanly along camera's rotated +Z axis (Ry=+18 * Rx=+90)!
        ("object_add_camera_lens", {"name": "Mounted50mmLens", "radius": 0.275, "length": 0.56, "segments": 40, "translation": [-0.162, 0.353, 0.180], "rotationDegrees": [90.0, 18.0, 0.0], "barrelMaterial": "AnodizedBlackBarrel", "ringMaterial": "MachinedBrassCollar", "glassMaterial": "MultiCoatedLensGlass"}),
        # Iconic Crimson Red Dot Badge flush on front upper-left of camera body
        ("object_add_primitive", {"kind": "sphere", "name": "SignatureRedDot", "radius": 0.044, "segments": 20, "translation": [-0.605, 0.505, 0.304], "material": "CrimsonDotBadge"}),
        # Secondary Upright 90mm Telephoto Prime Lens displaying its shimmering iridescent multi-coated front element!
        ("object_add_camera_lens", {"name": "Telephoto90mmLens", "radius": 0.29, "length": 0.78, "segments": 40, "translation": [1.06, 0.0, 0.02], "barrelMaterial": "AnodizedBlackBarrel", "ringMaterial": "SatinTitaniumPlate", "glassMaterial": "MultiCoatedLensGlass"}),
        # Vintage 35mm Amber Subsurface-Scattering Film Canister with Machined Brass Cap
        ("object_add_primitive", {"kind": "cylinder", "name": "FilmCanister35mm", "radius": 0.145, "height": 0.42, "segments": 28, "translation": [-1.32, 0.21, 0.28], "material": "AmberFilmReel"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "FilmCanisterCap", "radius": 0.158, "height": 0.06, "segments": 28, "translation": [-1.32, 0.43, 0.28], "material": "MachinedBrassCollar"}),
        # Background warm & cool atelier bokeh orbs (create dreamy 7-blade f/2.2 optical bokeh!)
        ("object_add_primitive", {"kind": "sphere", "name": "BokehBulb_L", "radius": 0.08, "segments": 16, "translation": [-1.65, 1.15, -2.45], "material": "WarmBokehAccent"}),
        ("object_add_primitive", {"kind": "sphere", "name": "BokehBulb_CL", "radius": 0.06, "segments": 16, "translation": [-0.55, 1.38, -2.55], "material": "CoolBokehAccent"}),
        ("object_add_primitive", {"kind": "sphere", "name": "BokehBulb_C", "radius": 0.075, "segments": 16, "translation": [0.48, 1.25, -2.50], "material": "WarmBokehAccent"}),
        ("object_add_primitive", {"kind": "sphere", "name": "BokehBulb_R", "radius": 0.085, "segments": 16, "translation": [1.72, 1.05, -2.40], "material": "WarmBokehAccent"}),
        # Dramatic Leica Product-Photography Studio Lighting + V4.2 AgX Cinema Filmic View Transform!
        ("environment_set", {
            "preset": "keyFillRim",
            "backgroundColor": [0.015, 0.018, 0.024],
            "exposureStops": -0.20,
            "ambientIntensity": 0.20,
            "hdriRotationDegrees": 55.0,
            "hdriBackgroundBlur": 0.35,
            "hdriVisibleInBackground": False
        }),
        ("add_area_light", {"name": "OpticalKeySoftbox", "position": [1.35, 1.95, 2.20], "target": [0.0, 0.42, 0.15], "width": 1.8, "height": 1.2, "color": [1.0, 0.96, 0.90], "intensity": 9.5, "castsShadows": True}),
        ("add_area_light", {"name": "FrontLensGlintCard", "position": [-0.65, 1.15, 2.35], "target": [0.15, 0.45, 0.35], "width": 1.4, "height": 0.7, "color": [0.82, 0.94, 1.0], "intensity": 4.2, "castsShadows": False}),
        ("add_area_light", {"name": "CoolTitaniumRim", "position": [-2.4, 1.55, -1.0], "target": [0.0, 0.45, 0.0], "width": 1.8, "height": 1.0, "color": [0.60, 0.80, 1.0], "intensity": 8.0, "castsShadows": False}),
        ("add_area_light", {"name": "WarmDeskAccent", "position": [2.0, 0.95, -1.4], "target": [0.4, 0.35, -0.1], "width": 1.2, "height": 0.8, "color": [1.0, 0.76, 0.42], "intensity": 5.5, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx"}),
        ("object_add_camera", {"name": "OpticalMacroCam", "position": [0.36, 1.04, 3.68], "target": [-0.05, 0.44, 0.05], "focalLengthMM": 42.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "OpticalMacroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.2, "focusDistance": 3.68, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("LeicaOpticalAtelier", calls)


def build_stradivarius_luthier_atelier():
    macpoly_path = os.path.join(EXAMPLES, "StradivariusLuthierAtelier.macpoly")
    usdz_path = os.path.join(EXAMPLES, "StradivariusLuthierAtelier.usdz")
    png_path = os.path.join(EXAMPLES, "StradivariusLuthierAtelier.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "StradivariusLuthierAtelier"}),
        # Cremona Luthier Varnish + African Ebony + Spun Brass + Beeswax SSS + Arctic Aurora Night Sky!
        ("material_create", {"name": "CremonaAmberMaple", "baseColor": [0.56, 0.16, 0.032, 1.0], "metallic": 0.0, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "surfacePattern": "woodGrain", "patternScale": 4.8}),
        ("material_create", {"name": "AfricanEbony", "baseColor": [0.022, 0.022, 0.026, 1.0], "metallic": 0.05, "roughness": 0.24, "clearcoat": 0.45}),
        ("material_create", {"name": "ViolinGoldStrings", "baseColor": [0.95, 0.78, 0.36, 1.0], "metallic": 0.94, "roughness": 0.18}),
        ("material_create", {"name": "PernambucoWood", "baseColor": [0.32, 0.075, 0.035, 1.0], "metallic": 0.0, "roughness": 0.22, "clearcoat": 0.85, "surfacePattern": "woodGrain", "patternScale": 6.0}),
        ("material_create", {"name": "IvoryHorsehair", "baseColor": [0.92, 0.89, 0.80, 1.0], "metallic": 0.08, "roughness": 0.36}),
        ("material_create", {"name": "LuthierWalnutBench", "baseColor": [0.16, 0.085, 0.042, 1.0], "metallic": 0.0, "roughness": 0.28, "clearcoat": 0.45, "clearcoatRoughness": 0.12, "surfacePattern": "woodGrain", "patternScale": 2.2}),
        ("material_create", {"name": "AtelierStoneArch", "baseColor": [0.22, 0.21, 0.22, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "brick", "patternScale": 1.4}),
        ("material_create", {"name": "CrimsonVelvetStand", "baseColor": [0.34, 0.025, 0.045, 1.0], "metallic": 0.0, "roughness": 0.82, "sheen": 0.85, "sheenRoughness": 0.35, "sheenColor": [0.78, 0.18, 0.25]}),
        ("material_create", {"name": "HoneyBeeswaxSSS", "baseColor": [0.92, 0.64, 0.20, 1.0], "metallic": 0.0, "roughness": 0.30, "subsurface": 0.90, "subsurfaceColor": [1.0, 0.48, 0.08]}),
        ("material_create", {"name": "CharredWick", "baseColor": [0.03, 0.025, 0.02, 1.0], "metallic": 0.0, "roughness": 0.92}),
        ("material_create", {"name": "CandleFlameGlow", "baseColor": [1.0, 0.88, 0.48, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [18.0, 10.5, 2.2]}),
        ("material_create", {"name": "LeadCrystalGlass", "baseColor": [0.98, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.01, "clearcoat": 1.0, "transmission": 0.96, "ior": 1.56, "dispersion": 0.75}),
        ("material_create", {"name": "FjordPeakRock", "baseColor": [0.04, 0.06, 0.10, 1.0], "metallic": 0.0, "roughness": 0.85, "surfacePattern": "marble", "patternScale": 0.6}),
        ("material_create", {"name": "SpunBrassLamp", "baseColor": [0.92, 0.72, 0.30, 1.0], "metallic": 0.96, "roughness": 0.18, "surfacePattern": "brushedMetal", "patternScale": 5.5}),
        ("material_create", {"name": "EdisonBulbGlow", "baseColor": [1.0, 0.84, 0.50, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [12.0, 7.6, 2.6]}),
        # Micro-Bumped Walnut Luthier's Workbench
        ("object_add_rounded_box", {"name": "WalnutWorkbench", "width": 8.0, "height": 0.22, "depth": 3.4, "bevelRadius": 0.025, "segments": 2, "translation": [0.0, -0.11, 0.35], "material": "LuthierWalnutBench"}),
        # Distant Arctic Fjord Peaks outside the archway silhouette beneath the dancing Northern Lights!
        ("object_add_cliff_island", {"name": "ArcticFjordPeak_L", "radius": 11.0, "height": 5.8, "plateauRadius": 1.6, "seed": 401, "segments": 32, "translation": [-5.2, -3.2, -17.5], "material": "FjordPeakRock"}),
        ("object_add_cliff_island", {"name": "ArcticFjordPeak_R", "radius": 12.0, "height": 6.6, "plateauRadius": 1.8, "seed": 509, "segments": 32, "translation": [5.8, -3.4, -19.0], "material": "FjordPeakRock"}),
        # Grand Ashlar-Stone Atelier Window Archway framing the Arctic Aurora & Starfield Night Sky!
        ("object_add_archway", {"name": "AtelierWindowArch", "style": "gothic", "span": 3.1, "openingHeight": 2.45, "thickness": 0.55, "depth": 0.42, "segments": 28, "translation": [0.0, 0.0, -1.65], "material": "AtelierStoneArch"}),
        ("object_add_rounded_box", {"name": "AtelierWall_L", "width": 3.4, "height": 4.2, "depth": 0.40, "bevelRadius": 0.02, "segments": 2, "translation": [-3.45, 2.0, -1.65], "material": "AtelierStoneArch"}),
        ("object_add_rounded_box", {"name": "AtelierWall_R", "width": 3.4, "height": 4.2, "depth": 0.40, "bevelRadius": 0.02, "segments": 2, "translation": [3.45, 2.0, -1.65], "material": "AtelierStoneArch"}),
        # Crimson Velvet Exhibition Cradle supporting the Hero Stradivarius Concert Violin!
        ("object_add_rounded_box", {"name": "VelvetViolinCradle", "width": 0.58, "height": 0.08, "depth": 0.48, "bevelRadius": 0.025, "segments": 2, "translation": [-0.05, 0.04, 0.15], "material": "CrimsonVelvetStand"}),
        # HERO: Stradivarius 1715 Concert Violin standing proudly angled toward camera so arched varnish belly, scroll, pegs, F-holes & 4 gold strings shine!
        ("object_add_violin", {"name": "Stradivarius1715", "length": 1.56, "width": 0.56, "bodyDepth": 0.125, "segments": 40, "translation": [-0.05, 0.08, 0.18], "rotationDegrees": [-24.0, -14.0, -8.0], "woodMaterial": "CremonaAmberMaple", "ebonyMaterial": "AfricanEbony", "accentMaterial": "ViolinGoldStrings"}),
        # Pernambuco Concert Bow leaning gracefully beside the Stradivarius so its cambered stick, frog & white horsehair ribbon silhouette against the Aurora!
        ("object_add_violin_bow", {"name": "TourtePernambucoBow", "length": 1.44, "segments": 20, "translation": [0.44, 0.04, 0.14], "rotationDegrees": [-16.0, -28.0, 15.0], "woodMaterial": "PernambucoWood", "hairMaterial": "IvoryHorsehair"}),
        # Glowing Subsurface-Scattering Honey Beeswax Pillar Candle on the left
        ("object_add_pillar_candle", {"name": "LuthierBeeswaxCandle", "radius": 0.14, "height": 0.48, "segments": 32, "translation": [-1.05, 0.0, -0.05], "waxMaterial": "HoneyBeeswaxSSS", "wickMaterial": "CharredWick", "flameMaterial": "CandleFlameGlow"}),
        # Hand-Blown Spectral Crystal Wine Glass on the right catching Aurora reflections!
        ("object_add_wine_glass", {"name": "CrystalWineGlass", "height": 0.46, "bowlRadius": 0.12, "segments": 32, "translation": [0.98, 0.0, 0.15], "material": "LeadCrystalGlass"}),
        # Spun-Brass Pendant Lamp suspended in the upper-right studio frame
        ("object_add_pendant_lamp", {"name": "LuthierBrassLamp", "shadeRadius": 0.32, "shadeHeight": 0.24, "cordLength": 0.95, "segments": 28, "translation": [1.05, 1.52, 0.10], "shadeMaterial": "SpunBrassLamp", "bulbMaterial": "EdisonBulbGlow"}),
        # V4.5 Arctic Aurora Borealis & Pinpoint Starfield Night Sky HDRI visible straight through the Gothic archway!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.005, 0.012, 0.028],
            "exposureStops": 0.05,
            "ambientIntensity": 0.40,
            "hdriRotationDegrees": 22.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        # Warm Cremona Luthier Candle + Overhead Desk Lamp vs Cool Emerald-Sapphire Aurora Rim!
        ("object_add_light", {"name": "CandleWarmLight", "kind": "point", "position": [-1.05, 0.62, 0.02], "color": [1.0, 0.66, 0.24], "intensity": 11.5, "range": 5.5, "castsShadows": True}),
        ("add_area_light", {"name": "LuthierKeyLamp", "position": [1.05, 1.45, 0.55], "target": [-0.05, 0.65, 0.15], "width": 0.85, "height": 0.85, "color": [1.0, 0.86, 0.62], "intensity": 11.5, "castsShadows": True}),
        ("add_area_light", {"name": "AuroraWindowBounce", "position": [0.0, 2.35, -1.55], "target": [0.0, 0.55, 0.30], "width": 2.2, "height": 1.0, "color": [0.18, 0.95, 0.68], "intensity": 4.2, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx"}),
        ("object_add_camera", {"name": "LuthierHeroCam", "position": [0.22, 0.92, 3.08], "target": [-0.02, 0.74, -0.10], "focalLengthMM": 34.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "LuthierHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 3.05, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("StradivariusLuthierAtelier", calls)


def build_mediterranean_sailing_sunset():
    macpoly_path = os.path.join(EXAMPLES, "MediterraneanSailingSunset.macpoly")
    usdz_path = os.path.join(EXAMPLES, "MediterraneanSailingSunset.usdz")
    png_path = os.path.join(EXAMPLES, "MediterraneanSailingSunset.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "MediterraneanSailingSunset"}),
        # Mediterranean Golden-Hour Harbor PBR 2.0 + SSS Backlit Sails + V4.6 Anamorphic Cinema Glare!
        ("material_create", {"name": "AegeanSunsetWater", "baseColor": [0.012, 0.036, 0.068, 1.0], "metallic": 0.08, "roughness": 0.03, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "NavyYachtHull", "baseColor": [0.03, 0.08, 0.22, 1.0], "metallic": 0.18, "roughness": 0.08, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "CarbonSparMast", "baseColor": [0.05, 0.055, 0.065, 1.0], "metallic": 0.55, "roughness": 0.24, "surfacePattern": "carbonWeave", "patternScale": 4.5}),
        ("material_create", {"name": "BacklitCanvasSail", "baseColor": [0.96, 0.93, 0.86, 1.0], "metallic": 0.0, "roughness": 0.42, "subsurface": 0.85, "subsurfaceColor": [1.0, 0.72, 0.34]}),
        ("material_create", {"name": "WeatheredPierTimber", "baseColor": [0.24, 0.16, 0.095, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "CastIronBollard", "baseColor": [0.06, 0.065, 0.075, 1.0], "metallic": 0.88, "roughness": 0.38}),
        ("material_create", {"name": "HarborLanternGlass", "baseColor": [1.0, 0.84, 0.44, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [18.0, 10.5, 2.8]}),
        ("material_create", {"name": "CoastalLimestone", "baseColor": [0.42, 0.36, 0.29, 1.0], "metallic": 0.0, "roughness": 0.84, "surfacePattern": "marble", "patternScale": 0.45}),
        ("material_create", {"name": "WhitewashLighthouse", "baseColor": [0.92, 0.90, 0.86, 1.0], "metallic": 0.0, "roughness": 0.48}),
        ("material_create", {"name": "TerracottaRoof", "baseColor": [0.68, 0.22, 0.12, 1.0], "metallic": 0.0, "roughness": 0.56}),
        # Mirror-calm Aegean Sea catching blazing golden sunset & sail reflections
        ("object_add_primitive", {"kind": "plane", "name": "AegeanSea", "size": 140.0, "translation": [0.0, 0.0, -18.0], "material": "AegeanSunsetWater"}),
        # Foreground Weathered Timber Harbor Pier extending from lower-left cleanly into frame + Harbor Lantern mounted squarely on pier deck!
        ("object_add_harbor_pier", {"name": "HarborTimberPier", "length": 8.8, "width": 2.8, "deckHeight": 0.72, "pilings": 5, "translation": [-4.2, 0.0, 2.8], "rotationDegrees": [0.0, 22.0, 0.0], "woodMaterial": "WeatheredPierTimber", "ironMaterial": "CastIronBollard"}),
        ("object_add_lantern_post", {"name": "PierBeaconLantern", "height": 2.65, "baseRadius": 0.14, "armReach": 0.34, "translation": [-3.45, 0.72, 2.35], "rotationDegrees": [0.0, -35.0, 0.0], "ironMaterial": "CastIronBollard", "glassMaterial": "HarborLanternGlass"}),
        # HERO: Luxury Sailing Yacht gliding across the cove with billowing golden-backlit SSS sails!
        ("object_add_sailing_yacht", {"name": "AegeanStarYacht", "length": 7.4, "beam": 2.15, "mastHeight": 8.0, "segments": 28, "translation": [2.2, 0.0, -5.8], "rotationDegrees": [0.0, -56.0, 5.5], "hullMaterial": "NavyYachtHull", "mastMaterial": "CarbonSparMast", "sailMaterial": "BacklitCanvasSail"}),
        # Secondary Distant Sailing Yacht silhouetted near the golden horizon!
        ("object_add_sailing_yacht", {"name": "HorizonSloop", "length": 5.2, "beam": 1.55, "mastHeight": 5.8, "segments": 20, "translation": [-9.5, 0.0, -22.5], "rotationDegrees": [0.0, 48.0, -4.0], "hullMaterial": "WhitewashLighthouse", "mastMaterial": "CarbonSparMast", "sailMaterial": "BacklitCanvasSail"}),
        # Distant Mediterranean Limestone Headland & Beacon Lighthouse across the bay!
        ("object_add_cliff_island", {"name": "CapeLimestoneHeadland", "radius": 14.0, "height": 6.4, "plateauRadius": 4.2, "seed": 619, "segments": 36, "translation": [17.5, -0.4, -27.0], "material": "CoastalLimestone"}),
        ("object_add_lighthouse", {"name": "CapeHarborLighthouse", "height": 7.4, "baseRadius": 1.25, "segments": 28, "translation": [16.2, 5.75, -25.8], "towerMaterial": "WhitewashLighthouse", "accentMaterial": "TerracottaRoof", "beaconMaterial": "HarborLanternGlass"}),
        # Golden Mediterranean Sunset Sky + V4.6 Panavision Anamorphic Streak Glare + Subtle Chromatic Aberration + AgX Cinema!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.18, 0.10, 0.08],
            "exposureStops": -0.25,
            "ambientIntensity": 0.34,
            "hdriRotationDegrees": 152.0,
            "hdriBackgroundBlur": 0.04,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "MediterraneanSunsetKey", "kind": "directional", "position": [-18.0, 7.5, -28.0], "target": [1.5, 2.5, -4.0], "color": [1.0, 0.64, 0.28], "intensity": 3.4, "castsShadows": True}),
        ("object_add_light", {"name": "PierLanternWarmth", "kind": "point", "position": [-2.55, 3.15, -0.20], "color": [1.0, 0.72, 0.30], "intensity": 16.0, "range": 10.0, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "anamorphicGlare": 0.68, "chromaticAberration": 0.20, "vignetteIntensity": 0.20}),
        ("configure_atmosphere", {
            "fogDensity": 0.014,
            "fogColor": [0.52, 0.34, 0.28],
            "fogHeightFalloff": 0.14,
            "fogBaseHeight": 0.5,
            "fogStartDistance": 11.0,
            "fogMaxOpacity": 0.72
        }),
        ("object_add_camera", {"name": "HarborSunsetCam", "position": [-1.2, 2.95, 11.8], "target": [1.3, 3.85, -5.8], "focalLengthMM": 27.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "HarborSunsetCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 17.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("MediterraneanSailingSunset", calls)


def build_art_deco_starport_noir():
    macpoly_path = os.path.join(EXAMPLES, "ArtDecoStarportNoir.macpoly")
    usdz_path = os.path.join(EXAMPLES, "ArtDecoStarportNoir.usdz")
    png_path = os.path.join(EXAMPLES, "ArtDecoStarportNoir.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "ArtDecoStarportNoir"}),
        # 1930s Retro-Futuristic Art-Deco Metropolis Starport PBR 2.0 + Chrome + Aurora Sky + Anamorphic Glare!
        ("material_create", {"name": "StarportObsidianMarble", "baseColor": [0.025, 0.030, 0.042, 1.0], "metallic": 0.14, "roughness": 0.06, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "surfacePattern": "marble", "patternScale": 0.55}),
        ("material_create", {"name": "StarlinerMirrorChrome", "baseColor": [0.88, 0.90, 0.94, 1.0], "metallic": 1.0, "roughness": 0.08, "surfacePattern": "brushedMetal", "patternScale": 5.0}),
        ("material_create", {"name": "ArtDecoCrimsonTrim", "baseColor": [0.76, 0.055, 0.065, 1.0], "metallic": 0.45, "roughness": 0.14, "clearcoat": 1.0}),
        ("material_create", {"name": "ArtDecoBrushedGold", "baseColor": [0.96, 0.76, 0.30, 1.0], "metallic": 0.98, "roughness": 0.18, "surfacePattern": "brushedMetal", "patternScale": 6.0}),
        ("material_create", {"name": "PlasmaIonCore", "baseColor": [0.35, 0.92, 1.0, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [5.5, 18.0, 24.0]}),
        ("material_create", {"name": "MetropolisLimestone", "baseColor": [0.22, 0.21, 0.23, 1.0], "metallic": 0.06, "roughness": 0.58, "surfacePattern": "brick", "patternScale": 1.1}),
        ("material_create", {"name": "ArtDecoGoldWindows", "baseColor": [1.0, 0.80, 0.36, 1.0], "metallic": 0.0, "roughness": 0.10, "emissive": [3.0, 1.9, 0.52]}),
        ("material_create", {"name": "LaunchPadHaloCyan", "baseColor": [0.25, 0.88, 1.0, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [2.2, 9.5, 14.0]}),
        # Wet Reflective Obsidian Marble Starport Concourse + Illuminated Launchpad Ring
        ("object_add_primitive", {"kind": "plane", "name": "StarportConcourse", "size": 90.0, "translation": [0.0, 0.0, -10.0], "material": "StarportObsidianMarble"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "LaunchpadPlinth", "radius": 3.4, "height": 0.24, "segments": 48, "translation": [0.0, 0.12, 0.0], "material": "MetropolisLimestone"}),
        ("object_add_primitive", {"kind": "torus", "name": "LaunchpadHaloRing", "majorRadius": 3.45, "minorRadius": 0.065, "majorSegments": 64, "minorSegments": 16, "translation": [0.0, 0.24, 0.0], "material": "LaunchPadHaloCyan"}),
        # HERO: 1930s Chrome & Crimson Art-Deco Streamliner Retro Rocket standing on Launchpad!
        ("object_add_retro_rocket", {"name": "MetropolisStarliner", "height": 7.6, "radius": 1.08, "segments": 40, "translation": [0.0, 0.24, 0.0], "rotationDegrees": [0.0, 22.0, 0.0], "hullMaterial": "StarlinerMirrorChrome", "trimMaterial": "ArtDecoCrimsonTrim", "glowMaterial": "PlasmaIonCore"}),
        # Soaring Art-Deco Metropolis Skyline rising behind the Starport!
        ("object_add_art_deco_skyscraper", {"name": "ChryslerHeroTower_L", "width": 5.4, "depth": 5.4, "height": 24.0, "tiers": 5, "translation": [-9.5, 0.0, -16.5], "rotationDegrees": [0.0, 12.0, 0.0], "masonryMaterial": "MetropolisLimestone", "windowMaterial": "ArtDecoGoldWindows", "spireMaterial": "ArtDecoBrushedGold"}),
        ("object_add_art_deco_skyscraper", {"name": "EmpireHeroTower_R", "width": 5.8, "depth": 5.8, "height": 27.5, "tiers": 5, "translation": [10.2, 0.0, -18.0], "rotationDegrees": [0.0, -15.0, 0.0], "masonryMaterial": "MetropolisLimestone", "windowMaterial": "ArtDecoGoldWindows", "spireMaterial": "ArtDecoBrushedGold"}),
        ("object_add_art_deco_skyscraper", {"name": "DistantDecoSpire_C", "width": 4.6, "depth": 4.6, "height": 21.0, "tiers": 4, "translation": [1.8, 0.0, -28.0], "masonryMaterial": "MetropolisLimestone", "windowMaterial": "ArtDecoGoldWindows", "spireMaterial": "StarlinerMirrorChrome"}),
        ("object_add_art_deco_skyscraper", {"name": "FarWestTower", "width": 4.4, "depth": 4.4, "height": 18.5, "tiers": 4, "translation": [-18.5, 0.0, -25.0], "masonryMaterial": "MetropolisLimestone", "windowMaterial": "ArtDecoGoldWindows", "spireMaterial": "ArtDecoBrushedGold"}),
        # Twin Art-Deco Starport Gate Columns flanking the concourse
        ("object_add_fluted_column", {"name": "StarportPylon_L", "height": 4.2, "radius": 0.42, "flutes": 14, "translation": [-5.2, 0.0, 1.5], "material": "ArtDecoBrushedGold"}),
        ("object_add_fluted_column", {"name": "StarportPylon_R", "height": 4.2, "radius": 0.42, "flutes": 14, "translation": [5.2, 0.0, 1.5], "material": "ArtDecoBrushedGold"}),
        # V4.5 Arctic Aurora Starry Night Sky + V4.6 Panavision Anamorphic Glare + AgX Cinema!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.008, 0.012, 0.028],
            "exposureStops": -0.10,
            "ambientIntensity": 0.30,
            "hdriRotationDegrees": 35.0,
            "hdriBackgroundBlur": 0.05,
            "hdriVisibleInBackground": True
        }),
        ("add_area_light", {"name": "StarportWarmKey", "position": [6.5, 6.2, 7.5], "target": [0.0, 3.6, 0.0], "width": 4.0, "height": 3.0, "color": [1.0, 0.80, 0.46], "intensity": 42.0, "castsShadows": True}),
        ("add_area_light", {"name": "StarportCyanRim", "position": [-7.5, 5.4, -5.5], "target": [0.0, 3.8, 0.0], "width": 4.5, "height": 3.0, "color": [0.22, 0.85, 1.0], "intensity": 36.0, "castsShadows": False}),
        ("object_add_light", {"name": "PlasmaUnderGlow", "kind": "point", "position": [0.0, 0.65, 0.3], "color": [0.25, 0.92, 1.0], "intensity": 28.0, "range": 10.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "anamorphicGlare": 0.52, "chromaticAberration": 0.18, "vignetteIntensity": 0.24}),
        ("configure_atmosphere", {
            "fogDensity": 0.015,
            "fogColor": [0.08, 0.14, 0.24],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 1.0,
            "fogStartDistance": 10.0,
            "fogMaxOpacity": 0.68
        }),
        ("object_add_camera", {"name": "StarportHeroCam", "position": [4.2, 2.75, 11.8], "target": [0.0, 4.6, -2.0], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "StarportHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 3.5, "focusDistance": 12.2, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("ArtDecoStarportNoir", calls)


def build_alpine_express_viaduct():
    macpoly_path = os.path.join(EXAMPLES, "AlpineExpressViaduct.macpoly")
    usdz_path = os.path.join(EXAMPLES, "AlpineExpressViaduct.usdz")
    png_path = os.path.join(EXAMPLES, "AlpineExpressViaduct.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "AlpineExpressViaduct"}),
        # V4.8 Rippled Glacial Lake (`waterRipples`) + Hand-Hammered Brass (`hammeredMetal`) + Ashlar Viaduct (`brick`) + Steam Locomotive!
        ("material_create", {"name": "RippledGlacialLake", "baseColor": [0.015, 0.042, 0.072, 1.0], "metallic": 0.12, "roughness": 0.020, "clearcoat": 1.0, "clearcoatRoughness": 0.012, "surfacePattern": "waterRipples", "patternScale": 0.65}),
        ("material_create", {"name": "ViaductAshlarStone", "baseColor": [0.46, 0.42, 0.36, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "brick", "patternScale": 0.65}),
        ("material_create", {"name": "RailwaySteelTrack", "baseColor": [0.34, 0.35, 0.38, 1.0], "metallic": 0.92, "roughness": 0.28}),
        ("material_create", {"name": "LocoMidnightIron", "baseColor": [0.045, 0.048, 0.055, 1.0], "metallic": 0.72, "roughness": 0.30, "clearcoat": 0.45}),
        ("material_create", {"name": "HammeredExpressBrass", "baseColor": [0.95, 0.72, 0.26, 1.0], "metallic": 0.98, "roughness": 0.16, "surfacePattern": "hammeredMetal", "patternScale": 3.4}),
        ("material_create", {"name": "ExpressCrimsonCoach", "baseColor": [0.58, 0.055, 0.065, 1.0], "metallic": 0.18, "roughness": 0.16, "clearcoat": 0.92}),
        ("material_create", {"name": "HeadlampBlazeGold", "baseColor": [1.0, 0.88, 0.48, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [22.0, 14.5, 4.0]}),
        ("material_create", {"name": "CoachWarmWindows", "baseColor": [1.0, 0.80, 0.36, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [3.2, 1.85, 0.48]}),
        ("material_create", {"name": "AlpineSteamPlume", "baseColor": [0.96, 0.90, 0.84, 1.0], "metallic": 0.0, "roughness": 0.92, "subsurface": 0.90, "subsurfaceColor": [1.0, 0.72, 0.42]}),
        ("material_create", {"name": "HighlandPeakRock", "baseColor": [0.18, 0.19, 0.21, 1.0], "metallic": 0.0, "roughness": 0.88, "surfacePattern": "marble", "patternScale": 0.40}),
        ("material_create", {"name": "PineBark", "baseColor": [0.18, 0.12, 0.075, 1.0], "metallic": 0.0, "roughness": 0.85, "surfacePattern": "woodGrain", "patternScale": 2.8}),
        ("material_create", {"name": "AlpineSpruceFoliage", "baseColor": [0.06, 0.17, 0.09, 1.0], "metallic": 0.0, "roughness": 0.74}),
        # V4.8 Multi-Octave Rippled Alpine Glacial Lake (shimmering broken sunset reflections!)
        ("object_add_primitive", {"kind": "plane", "name": "GlacialValleyLake", "size": 140.0, "translation": [0.0, 0.0, -14.0], "material": "RippledGlacialLake"}),
        # Flanking Alpine Valley Cliffs & Distant Sunset Peaks
        ("object_add_cliff_island", {"name": "WestValleyRidge", "radius": 18.0, "height": 11.2, "plateauRadius": 6.5, "seed": 113, "segments": 36, "translation": [-26.0, -0.5, -10.5], "material": "HighlandPeakRock"}),
        ("object_add_cliff_island", {"name": "EastValleyRidge", "radius": 18.0, "height": 11.4, "plateauRadius": 6.5, "seed": 227, "segments": 36, "translation": [26.0, -0.5, -10.5], "material": "HighlandPeakRock"}),
        ("object_add_cliff_island", {"name": "DistantGlacierPeak_L", "radius": 24.0, "height": 22.0, "plateauRadius": 3.5, "seed": 541, "segments": 36, "translation": [-18.0, -0.8, -46.0], "material": "HighlandPeakRock"}),
        ("object_add_cliff_island", {"name": "DistantGlacierPeak_R", "radius": 26.0, "height": 24.0, "plateauRadius": 3.8, "seed": 647, "segments": 36, "translation": [22.0, -0.8, -50.0], "material": "HighlandPeakRock"}),
        # Towering 5-Arch Ashlar-Stone Railway Viaduct spanning the rippled valley lake!
        ("object_add_stone_viaduct", {"name": "GlenfinnanExpressViaduct", "span": 34.0, "width": 3.8, "height": 9.6, "arches": 5, "segments": 20, "translation": [0.0, 0.0, -8.0], "stoneMaterial": "ViaductAshlarStone", "railMaterial": "RailwaySteelTrack"}),
        # HERO: Express 4-6-0 Steam Locomotive thundering Eastward (+X, rotated Y +90 deg) across the viaduct with hammered-brass fittings & blazing headlamp!
        ("object_add_steam_locomotive", {"name": "HighlandExpressEngine", "length": 9.2, "width": 2.45, "height": 3.75, "segments": 28, "translation": [3.6, 9.74, -8.0], "rotationDegrees": [0.0, 90.0, 0.0], "ironMaterial": "LocoMidnightIron", "brassMaterial": "HammeredExpressBrass", "lampMaterial": "HeadlampBlazeGold"}),
        # Trailing Crimson First-Class Pullmann Passenger Coach with glowing warm dining-car windows!
        ("object_add_rounded_box", {"name": "CrimsonPullmanCoach", "width": 8.6, "height": 2.95, "depth": 2.45, "bevelRadius": 0.14, "segments": 2, "translation": [-6.2, 11.45, -8.0], "material": "ExpressCrimsonCoach"}),
        ("object_add_rounded_box", {"name": "PullmanRoof", "width": 8.85, "height": 0.28, "depth": 2.62, "bevelRadius": 0.08, "segments": 2, "translation": [-6.2, 13.0, -8.0], "material": "LocoMidnightIron"}),
        ("object_add_rounded_box", {"name": "PullmanWindows", "width": 7.4, "height": 0.92, "depth": 2.50, "bevelRadius": 0.03, "segments": 2, "translation": [-6.2, 11.78, -8.0], "material": "CoachWarmWindows"}),
        # Organic sculpted billowing steam plume (3D fBM noise-displaced cloud clusters trailing cleanly behind stack!)
        ("object_add_primitive", {"kind": "sphere", "name": "SteamPuff_1", "radius": 0.52, "segments": 24, "translation": [6.3, 14.0, -8.0], "material": "AlpineSteamPlume"}),
        ("object_add_primitive", {"kind": "sphere", "name": "SteamPuff_2", "radius": 0.82, "segments": 24, "translation": [5.4, 14.55, -8.15], "material": "AlpineSteamPlume"}),
        ("object_add_primitive", {"kind": "sphere", "name": "SteamPuff_3", "radius": 0.98, "segments": 24, "translation": [4.1, 14.95, -7.85], "material": "AlpineSteamPlume"}),
        ("object_add_primitive", {"kind": "sphere", "name": "SteamPuff_4", "radius": 1.15, "segments": 24, "translation": [2.5, 15.25, -8.25], "material": "AlpineSteamPlume"}),
        ("object_add_primitive", {"kind": "sphere", "name": "SteamPuff_5", "radius": 1.05, "segments": 24, "translation": [0.9, 15.45, -7.95], "material": "AlpineSteamPlume"}),
        ("modifier_add", {"object": "SteamPuff_2", "kind": "displace", "displaceStrength": 0.24, "displaceFrequency": 2.4}),
        ("modifier_add", {"object": "SteamPuff_3", "kind": "displace", "displaceStrength": 0.30, "displaceFrequency": 2.0}),
        ("modifier_add", {"object": "SteamPuff_4", "kind": "displace", "displaceStrength": 0.34, "displaceFrequency": 1.8}),
        ("modifier_add", {"object": "SteamPuff_5", "kind": "displace", "displaceStrength": 0.32, "displaceFrequency": 1.9}),
        # Foreground Evergreen Alpine Pines on the valley slopes
        ("object_add_procedural_tree", {"name": "ValleySpruce_L", "height": 6.2, "trunkRadius": 0.16, "branchDepth": 3, "seed": 701, "translation": [-14.5, 5.2, -3.5], "barkMaterial": "PineBark", "foliageMaterial": "AlpineSpruceFoliage"}),
        ("object_add_procedural_tree", {"name": "ValleySpruce_R", "height": 5.8, "trunkRadius": 0.15, "branchDepth": 3, "seed": 809, "translation": [15.5, 5.4, -3.0], "barkMaterial": "PineBark", "foliageMaterial": "AlpineSpruceFoliage"}),
        # Golden Alpine Sunset + V4.6 Panavision Anamorphic Glare + AgX Cinema + Exponential Valley Mist!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.16, 0.09, 0.08],
            "exposureStops": -0.25,
            "ambientIntensity": 0.30,
            "hdriRotationDegrees": 150.0,
            "hdriBackgroundBlur": 0.05,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AlpineSunsetKey", "kind": "directional", "position": [-24.0, 14.0, 18.0], "target": [2.0, 10.0, -8.0], "color": [1.0, 0.72, 0.38], "intensity": 3.2, "castsShadows": True}),
        ("object_add_light", {"name": "HeadlampBeamPoint", "kind": "point", "position": [8.6, 12.2, -8.0], "color": [1.0, 0.84, 0.44], "intensity": 24.0, "range": 14.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "anamorphicGlare": 0.56, "chromaticAberration": 0.16, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.011,
            "fogColor": [0.46, 0.32, 0.28],
            "fogHeightFalloff": 0.12,
            "fogBaseHeight": 1.2,
            "fogStartDistance": 18.0,
            "fogMaxOpacity": 0.68
        }),
        ("object_add_camera", {"name": "ViaductHeroCam", "position": [16.5, 4.4, 17.5], "target": [0.2, 7.2, -8.0], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ViaductHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.5, "focusDistance": 28.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("AlpineExpressViaduct", calls)


def build_sahara_oasis_twilight():
    macpoly_path = os.path.join(EXAMPLES, "SaharaOasisTwilight.macpoly")
    usdz_path = os.path.join(EXAMPLES, "SaharaOasisTwilight.usdz")
    png_path = os.path.join(EXAMPLES, "SaharaOasisTwilight.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "SaharaOasisTwilight"}),
        # Nile Temple Oasis PBR 2.0 + Hand-Hammered 24k Gold Capstones + Rippled Oasis Water + AgX Cinema!
        ("material_create", {"name": "NileOasisWater", "baseColor": [0.014, 0.048, 0.068, 1.0], "metallic": 0.12, "roughness": 0.018, "clearcoat": 1.0, "clearcoatRoughness": 0.012, "surfacePattern": "waterRipples", "patternScale": 0.85}),
        ("material_create", {"name": "SaharaGoldSand", "baseColor": [0.68, 0.48, 0.24, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "marble", "patternScale": 0.35}),
        ("material_create", {"name": "GizaLimestone", "baseColor": [0.72, 0.58, 0.36, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "brick", "patternScale": 0.55}),
        ("material_create", {"name": "AswanRoseGranite", "baseColor": [0.36, 0.22, 0.17, 1.0], "metallic": 0.05, "roughness": 0.44, "surfacePattern": "terrazzo", "patternScale": 1.6}),
        ("material_create", {"name": "Hammered24kElectrum", "baseColor": [1.0, 0.78, 0.24, 1.0], "metallic": 1.0, "roughness": 0.14, "surfacePattern": "hammeredMetal", "patternScale": 3.2}),
        ("material_create", {"name": "TempleBrazierFire", "baseColor": [1.0, 0.84, 0.38, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [20.0, 11.2, 2.4]}),
        ("material_create", {"name": "DarkBronzeBrazier", "baseColor": [0.10, 0.075, 0.05, 1.0], "metallic": 0.90, "roughness": 0.34}),
        ("material_create", {"name": "OasisPalmBark", "baseColor": [0.24, 0.15, 0.08, 1.0], "metallic": 0.0, "roughness": 0.88, "surfacePattern": "woodGrain", "patternScale": 3.0}),
        ("material_create", {"name": "OasisDatePalmGreen", "baseColor": [0.10, 0.28, 0.11, 1.0], "metallic": 0.0, "roughness": 0.65}),
        # Desert Floor + Inset Shimmering Rippled Nile Oasis Reflecting Pool framed by Travertine Curbs!
        ("object_add_primitive", {"kind": "plane", "name": "SaharaDesertFloor", "size": 160.0, "translation": [0.0, -0.05, -20.0], "material": "SaharaGoldSand"}),
        ("object_add_rounded_box", {"name": "NileReflectingPool", "width": 8.4, "height": 0.08, "depth": 22.0, "bevelRadius": 0.01, "segments": 1, "translation": [0.0, 0.02, 1.5], "material": "NileOasisWater"}),
        ("object_add_rounded_box", {"name": "PoolCurb_L", "width": 0.75, "height": 0.36, "depth": 22.0, "bevelRadius": 0.04, "segments": 2, "translation": [-4.4, 0.14, 1.5], "material": "GizaLimestone"}),
        ("object_add_rounded_box", {"name": "PoolCurb_R", "width": 0.75, "height": 0.36, "depth": 22.0, "bevelRadius": 0.04, "segments": 2, "translation": [4.4, 0.14, 1.5], "material": "GizaLimestone"}),
        # Towering Great Pyramid with 24k Hand-Hammered Gold Capstone + Flanking Distant Pyramid!
        ("object_add_pyramid", {"name": "GreatGoldenPyramid", "baseWidth": 22.0, "height": 16.2, "steps": 9, "translation": [0.0, 0.0, -24.5], "stoneMaterial": "GizaLimestone", "goldMaterial": "Hammered24kElectrum"}),
        ("object_add_pyramid", {"name": "CompanionPyramid_L", "baseWidth": 14.0, "height": 10.5, "steps": 7, "translation": [-19.5, 0.0, -34.0], "stoneMaterial": "GizaLimestone", "goldMaterial": "Hammered24kElectrum"}),
        # Twin Monolithic Aswan Rose-Granite & 24k Gold Obelisks flanking the Temple Processional Pool!
        ("object_add_obelisk", {"name": "WestTempleObelisk", "baseWidth": 1.35, "height": 8.6, "translation": [-4.8, 0.0, -6.2], "stoneMaterial": "AswanRoseGranite", "goldMaterial": "Hammered24kElectrum"}),
        ("object_add_obelisk", {"name": "EastTempleObelisk", "baseWidth": 1.35, "height": 8.6, "translation": [4.8, 0.0, -6.2], "stoneMaterial": "AswanRoseGranite", "goldMaterial": "Hammered24kElectrum"}),
        # Flanking Fluted Limestone Temple Colonnade & Burning Bronze Torch Braziers!
        ("object_add_fluted_column", {"name": "TempleCol_FL", "height": 5.2, "radius": 0.44, "flutes": 14, "translation": [-6.2, 0.0, 1.8], "material": "GizaLimestone"}),
        ("object_add_fluted_column", {"name": "TempleCol_FR", "height": 5.2, "radius": 0.44, "flutes": 14, "translation": [6.2, 0.0, 1.8], "material": "GizaLimestone"}),
        ("object_add_lantern_post", {"name": "OasisTorch_L", "height": 2.9, "baseRadius": 0.16, "armReach": 0.34, "translation": [-4.4, 0.32, 0.5], "ironMaterial": "DarkBronzeBrazier", "glassMaterial": "TempleBrazierFire"}),
        ("object_add_lantern_post", {"name": "OasisTorch_R", "height": 2.9, "baseRadius": 0.16, "armReach": 0.34, "translation": [4.4, 0.32, 0.5], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "DarkBronzeBrazier", "glassMaterial": "TempleBrazierFire"}),
        # Flanking Oasis Palm Trees silhouetted against the golden sunset!
        ("object_add_procedural_tree", {"name": "OasisTree_L", "height": 5.6, "trunkRadius": 0.15, "branchDepth": 3, "seed": 419, "translation": [-8.2, 0.0, -2.5], "barkMaterial": "OasisPalmBark", "foliageMaterial": "OasisDatePalmGreen"}),
        ("object_add_procedural_tree", {"name": "OasisTree_R", "height": 5.2, "trunkRadius": 0.14, "branchDepth": 3, "seed": 521, "translation": [8.4, 0.0, -3.2], "barkMaterial": "OasisPalmBark", "foliageMaterial": "OasisDatePalmGreen"}),
        # Blazing Sahara Golden Sunset + V4.6 Panavision Anamorphic Glare + AgX Cinema + Warm Desert Haze!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.22, 0.11, 0.07],
            "exposureStops": -0.25,
            "ambientIntensity": 0.30,
            "hdriRotationDegrees": 132.0,
            "hdriBackgroundBlur": 0.05,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "SaharaSunsetKey", "kind": "directional", "position": [-26.0, 11.0, 14.0], "target": [0.0, 7.0, -22.0], "color": [1.0, 0.68, 0.30], "intensity": 3.5, "castsShadows": True}),
        ("object_add_light", {"name": "TorchWarmGlow_L", "kind": "point", "position": [-4.2, 3.0, 0.5], "color": [1.0, 0.66, 0.22], "intensity": 20.0, "range": 12.0, "castsShadows": True}),
        ("object_add_light", {"name": "TorchWarmGlow_R", "kind": "point", "position": [4.2, 3.0, 0.5], "color": [1.0, 0.66, 0.22], "intensity": 20.0, "range": 12.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "anamorphicGlare": 0.62, "chromaticAberration": 0.16, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.012,
            "fogColor": [0.58, 0.36, 0.22],
            "fogHeightFalloff": 0.10,
            "fogBaseHeight": 1.0,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.70
        }),
        ("object_add_camera", {"name": "OasisHeroCam", "position": [2.2, 2.35, 13.8], "target": [0.0, 5.2, -16.0], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "OasisHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 22.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("SaharaOasisTwilight", calls)


def build_cappadocia_sunrise_balloons():
    macpoly_path = os.path.join(EXAMPLES, "CappadociaSunriseBalloons.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CappadociaSunriseBalloons.usdz")
    png_path = os.path.join(EXAMPLES, "CappadociaSunriseBalloons.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "CappadociaSunriseBalloons"}),
        # V5.0 30th Flagship Showcase! Backlit SSS Silk Hot-Air Balloon Fleet + Hex Mosaic Gold Trim + Rippled Canyon River + AgX Sunrise!
        ("material_create", {"name": "CanyonSunriseRiver", "baseColor": [0.015, 0.045, 0.072, 1.0], "metallic": 0.12, "roughness": 0.020, "clearcoat": 1.0, "clearcoatRoughness": 0.014, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        ("material_create", {"name": "AnatoliaSandstone", "baseColor": [0.58, 0.36, 0.22, 1.0], "metallic": 0.0, "roughness": 0.84, "surfacePattern": "marble", "patternScale": 0.32}),
        ("material_create", {"name": "SilkCrimsonSSS", "baseColor": [0.78, 0.08, 0.12, 1.0], "metallic": 0.0, "roughness": 0.38, "subsurface": 0.88, "subsurfaceColor": [1.0, 0.38, 0.14], "surfacePattern": "hexMosaic", "patternScale": 1.8}),
        ("material_create", {"name": "SilkSapphireSSS", "baseColor": [0.09, 0.30, 0.72, 1.0], "metallic": 0.0, "roughness": 0.38, "subsurface": 0.86, "subsurfaceColor": [0.28, 0.68, 1.0], "surfacePattern": "checker", "patternScale": 1.6}),
        ("material_create", {"name": "SilkAmberGoldSSS", "baseColor": [0.92, 0.54, 0.08, 1.0], "metallic": 0.0, "roughness": 0.38, "subsurface": 0.90, "subsurfaceColor": [1.0, 0.78, 0.22], "surfacePattern": "hexMosaic", "patternScale": 1.5}),
        ("material_create", {"name": "SilkEmeraldSSS", "baseColor": [0.08, 0.52, 0.36, 1.0], "metallic": 0.0, "roughness": 0.38, "subsurface": 0.86, "subsurfaceColor": [0.24, 0.92, 0.58]}),
        ("material_create", {"name": "WickerAndGoldTrim", "baseColor": [0.82, 0.58, 0.22, 1.0], "metallic": 0.55, "roughness": 0.32, "surfacePattern": "hammeredMetal", "patternScale": 3.5}),
        ("material_create", {"name": "PropaneBurnerFlame", "baseColor": [1.0, 0.88, 0.48, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [22.0, 13.5, 3.2]}),
        # Shimmering V4.8 Rippled Canyon Valley River
        ("object_add_primitive", {"kind": "plane", "name": "CappadociaRiver", "size": 180.0, "translation": [0.0, 0.0, -25.0], "material": "CanyonSunriseRiver"}),
        # Sculpted Cappadocia Sandstone Mesas & Fairy-Chimney Formations flanking the canyon!
        ("object_add_cliff_island", {"name": "MesaLeft_FG", "radius": 15.0, "height": 8.4, "plateauRadius": 4.2, "seed": 313, "segments": 36, "translation": [-19.0, -0.4, -14.0], "material": "AnatoliaSandstone"}),
        ("object_add_cliff_island", {"name": "MesaRight_FG", "radius": 16.0, "height": 9.2, "plateauRadius": 4.8, "seed": 419, "segments": 36, "translation": [20.5, -0.4, -16.0], "material": "AnatoliaSandstone"}),
        ("object_add_cliff_island", {"name": "FairyChimney_C", "radius": 6.2, "height": 7.6, "plateauRadius": 1.1, "seed": 523, "segments": 28, "translation": [4.5, -0.3, -24.0], "material": "AnatoliaSandstone"}),
        ("object_add_cliff_island", {"name": "DistantPlateau_L", "radius": 24.0, "height": 14.5, "plateauRadius": 8.0, "seed": 631, "segments": 36, "translation": [-26.0, -0.6, -48.0], "material": "AnatoliaSandstone"}),
        ("object_add_cliff_island", {"name": "DistantPlateau_R", "radius": 26.0, "height": 15.5, "plateauRadius": 9.0, "seed": 743, "segments": 36, "translation": [24.0, -0.6, -52.0], "material": "AnatoliaSandstone"}),
        # FLEET OF 5 BACKLIT SSS MONTGOLFIER HOT-AIR BALLOONS SOARING AT GOLDEN SUNRISE!
        ("object_add_hot_air_balloon", {"name": "HeroCrimsonBalloon", "envelopeRadius": 3.0, "height": 9.2, "segments": 48, "translation": [-2.2, 5.2, -9.5], "silkMaterial": "SilkCrimsonSSS", "basketMaterial": "WickerAndGoldTrim", "flameMaterial": "PropaneBurnerFlame"}),
        ("object_add_hot_air_balloon", {"name": "SapphireMidBalloon", "envelopeRadius": 2.6, "height": 8.0, "segments": 44, "translation": [6.4, 8.8, -14.5], "silkMaterial": "SilkSapphireSSS", "basketMaterial": "WickerAndGoldTrim", "flameMaterial": "PropaneBurnerFlame"}),
        ("object_add_hot_air_balloon", {"name": "AmberSunriseBalloon", "envelopeRadius": 2.4, "height": 7.4, "segments": 40, "translation": [-9.8, 10.6, -21.0], "silkMaterial": "SilkAmberGoldSSS", "basketMaterial": "WickerAndGoldTrim", "flameMaterial": "PropaneBurnerFlame"}),
        ("object_add_hot_air_balloon", {"name": "EmeraldValleyBalloon", "envelopeRadius": 2.2, "height": 6.8, "segments": 36, "translation": [1.8, 12.4, -27.5], "silkMaterial": "SilkEmeraldSSS", "basketMaterial": "WickerAndGoldTrim", "flameMaterial": "PropaneBurnerFlame"}),
        ("object_add_hot_air_balloon", {"name": "HorizonCrimsonBalloon", "envelopeRadius": 2.1, "height": 6.5, "segments": 32, "translation": [12.5, 11.2, -32.0], "silkMaterial": "SilkCrimsonSSS", "basketMaterial": "WickerAndGoldTrim", "flameMaterial": "PropaneBurnerFlame"}),
        # Golden Cappadocia Dawn Sky + V4.6 Panavision Anamorphic Burner Flares + AgX Cinema + Warm Valley Sunrise Mist!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.24, 0.13, 0.09],
            "exposureStops": -0.22,
            "ambientIntensity": 0.34,
            "hdriRotationDegrees": 140.0,
            "hdriBackgroundBlur": 0.05,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "CappadociaDawnKey", "kind": "directional", "position": [-24.0, 10.0, -30.0], "target": [0.0, 8.0, -10.0], "color": [1.0, 0.68, 0.32], "intensity": 3.6, "castsShadows": True}),
        ("object_add_light", {"name": "HeroBurnerGlow", "kind": "point", "position": [-2.2, 7.6, -9.5], "color": [1.0, 0.72, 0.24], "intensity": 28.0, "range": 12.0, "castsShadows": False}),
        ("object_add_light", {"name": "SapphireBurnerGlow", "kind": "point", "position": [6.4, 10.8, -14.5], "color": [1.0, 0.72, 0.24], "intensity": 22.0, "range": 10.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "anamorphicGlare": 0.58, "chromaticAberration": 0.15, "vignetteIntensity": 0.20}),
        ("configure_atmosphere", {
            "fogDensity": 0.011,
            "fogColor": [0.64, 0.42, 0.30],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 1.2,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.72
        }),
        ("object_add_camera", {"name": "CappadociaHeroCam", "position": [1.2, 4.2, 11.2], "target": [0.2, 8.8, -14.0], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CappadociaHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 21.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CappadociaSunriseBalloons", calls)


def build_versailles_crystal_ballroom():
    macpoly_path = os.path.join(EXAMPLES, "VersaillesCrystalBallroom.macpoly")
    usdz_path = os.path.join(EXAMPLES, "VersaillesCrystalBallroom.usdz")
    png_path = os.path.join(EXAMPLES, "VersaillesCrystalBallroom.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "VersaillesCrystalBallroom"}),
        # V5.1 Versailles Crystal Ballroom Showcase: Crystal Chandelier + Carved Marble Fireplace + Walnut Grand Bookshelves + Grand Piano + Kodak 2383 Cinema Grade!
        ("material_create", {"name": "BallroomCheckeredMarble", "baseColor": [0.84, 0.81, 0.76, 1.0], "metallic": 0.0, "roughness": 0.065, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "surfacePattern": "checker", "patternScale": 0.75}),
        ("material_create", {"name": "CarraraHearthMarble", "baseColor": [0.92, 0.90, 0.86, 1.0], "metallic": 0.0, "roughness": 0.12, "clearcoat": 0.55, "clearcoatRoughness": 0.08, "surfacePattern": "marble", "patternScale": 1.55}),
        ("material_create", {"name": "PalacePlasterWall", "baseColor": [0.42, 0.37, 0.32, 1.0], "metallic": 0.0, "roughness": 0.58, "surfacePattern": "marble", "patternScale": 0.45}),
        ("material_create", {"name": "AntiqueSalonMirror", "baseColor": [0.94, 0.92, 0.88, 1.0], "metallic": 0.98, "roughness": 0.025}),
        ("material_create", {"name": "GildedVersaillesBrass", "baseColor": [0.95, 0.76, 0.34, 1.0], "metallic": 0.97, "roughness": 0.14, "surfacePattern": "hammeredMetal", "patternScale": 3.8}),
        ("material_create", {"name": "BohemianLeadCrystal", "baseColor": [0.98, 0.99, 1.0, 1.0], "metallic": 0.0, "roughness": 0.018, "transmission": 0.96, "ior": 1.72, "dispersion": 0.88}),
        ("material_create", {"name": "FrenchWalnutCase", "baseColor": [0.22, 0.11, 0.05, 1.0], "metallic": 0.0, "roughness": 0.20, "clearcoat": 0.50, "clearcoatRoughness": 0.10, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "MoroccanLeatherTomes", "baseColor": [0.34, 0.07, 0.08, 1.0], "metallic": 0.0, "roughness": 0.44, "sheenColor": [0.45, 0.18, 0.14], "sheenRoughness": 0.50}),
        ("material_create", {"name": "ForgedHearthIron", "baseColor": [0.08, 0.07, 0.07, 1.0], "metallic": 0.72, "roughness": 0.44}),
        ("material_create", {"name": "HearthFireFlames", "baseColor": [1.0, 0.62, 0.18, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [28.0, 11.2, 2.0]}),
        ("material_create", {"name": "ChandelierCandleGlow", "baseColor": [1.0, 0.90, 0.62, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [24.0, 15.5, 5.4]}),
        ("material_create", {"name": "SteinwayEbonyLacquer", "baseColor": [0.018, 0.018, 0.022, 1.0], "metallic": 0.0, "roughness": 0.032, "clearcoat": 1.0, "clearcoatRoughness": 0.012}),
        ("material_create", {"name": "EmeraldVelvetSalon", "baseColor": [0.04, 0.22, 0.16, 1.0], "metallic": 0.0, "roughness": 0.76, "sheenColor": [0.16, 0.58, 0.42], "sheenRoughness": 0.36}),
        ("material_create", {"name": "CrimsonHexCarpet", "baseColor": [0.30, 0.05, 0.07, 1.0], "metallic": 0.0, "roughness": 0.78, "sheenColor": [0.65, 0.22, 0.16], "sheenRoughness": 0.42, "surfacePattern": "hexMosaic", "patternScale": 3.4}),
        ("material_create", {"name": "BeeswaxCandleSSS", "baseColor": [0.96, 0.85, 0.62, 1.0], "metallic": 0.0, "roughness": 0.32, "subsurface": 0.88, "subsurfaceColor": [1.0, 0.64, 0.20]}),
        # Polished Checkered Marble Floor + Royal Crimson Hex-Mosaic Salon Rug
        ("object_add_primitive", {"kind": "plane", "name": "BallroomFloor", "size": 24.0, "translation": [0.0, 0.0, -2.0], "material": "BallroomCheckeredMarble"}),
        ("object_add_primitive", {"kind": "cube", "name": "HearthSalonRug", "size": 1.0, "translation": [0.0, 0.008, -2.25], "scale": [4.8, 0.016, 3.2], "material": "CrimsonHexCarpet"}),
        # Complete Enclosed Grand Palace Salon Walls, Ceiling & Gilded Wainscoting Dado Rail
        ("object_add_primitive", {"kind": "cube", "name": "PalaceBackWall", "size": 1.0, "translation": [0.0, 3.2, -5.55], "scale": [14.0, 6.4, 0.30], "material": "PalacePlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "PalaceLeftWall", "size": 1.0, "translation": [-6.3, 3.2, -1.0], "scale": [0.30, 6.4, 14.0], "material": "PalacePlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "PalaceRightWall", "size": 1.0, "translation": [6.3, 3.2, -1.0], "scale": [0.30, 6.4, 14.0], "material": "PalacePlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "PalaceFrontWall", "size": 1.0, "translation": [0.0, 3.2, 6.4], "scale": [14.0, 6.4, 0.30], "material": "PalacePlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "PalaceCeiling", "size": 1.0, "translation": [0.0, 6.35, -1.2], "scale": [14.0, 0.25, 16.0], "material": "PalacePlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "GildedDadoRail", "size": 1.0, "translation": [0.0, 1.05, -5.38], "scale": [12.4, 0.09, 0.08], "material": "GildedVersaillesBrass"}),
        ("object_add_primitive", {"kind": "cube", "name": "GildedCrownMolding", "size": 1.0, "translation": [0.0, 5.95, -5.36], "scale": [12.6, 0.18, 0.16], "material": "GildedVersaillesBrass"}),
        # Fluted Classical Marble Pilaster Columns framing the Salon
        ("object_add_fluted_column", {"name": "BallroomColumn_L1", "radius": 0.26, "height": 5.95, "flutes": 16, "translation": [-5.1, 0.0, -5.05], "material": "CarraraHearthMarble"}),
        ("object_add_fluted_column", {"name": "BallroomColumn_R1", "radius": 0.26, "height": 5.95, "flutes": 16, "translation": [5.1, 0.0, -5.05], "material": "CarraraHearthMarble"}),
        ("object_add_fluted_column", {"name": "BallroomColumn_L2", "radius": 0.24, "height": 5.95, "flutes": 16, "translation": [-1.72, 0.0, -5.08], "material": "CarraraHearthMarble"}),
        ("object_add_fluted_column", {"name": "BallroomColumn_R2", "radius": 0.24, "height": 5.95, "flutes": 16, "translation": [1.72, 0.0, -5.08], "material": "CarraraHearthMarble"}),
        # V5.1 HERO 1: Carved Carrara Marble Fireplace & Blazing Hearth + Gilt-Framed Overmantel Mirror!
        ("object_add_fireplace", {"name": "VersaillesMarbleHearth", "width": 2.75, "height": 3.15, "depth": 0.80, "translation": [0.0, 0.0, -4.92], "marbleMaterial": "CarraraHearthMarble", "ironMaterial": "ForgedHearthIron", "fireMaterial": "HearthFireFlames"}),
        ("object_add_primitive", {"kind": "cube", "name": "OvermantelMirrorGlass", "size": 1.0, "translation": [0.0, 2.46, -4.70], "scale": [1.82, 1.12, 0.03], "material": "AntiqueSalonMirror"}),
        ("object_add_primitive", {"kind": "cube", "name": "OvermantelMirrorFrame", "size": 1.0, "translation": [0.0, 2.46, -4.725], "scale": [1.96, 1.24, 0.04], "material": "GildedVersaillesBrass"}),
        # Mantlepiece Accents: Twin SSS Beeswax Pillar Candles + Sparkling Brilliant Diamond Finial!
        ("object_add_pillar_candle", {"name": "MantelCandle_L", "radius": 0.065, "height": 0.34, "translation": [-1.02, 1.76, -4.64], "waxMaterial": "BeeswaxCandleSSS", "wickMaterial": "ForgedHearthIron", "flameMaterial": "ChandelierCandleGlow"}),
        ("object_add_pillar_candle", {"name": "MantelCandle_R", "radius": 0.065, "height": 0.34, "translation": [1.02, 1.76, -4.64], "waxMaterial": "BeeswaxCandleSSS", "wickMaterial": "ForgedHearthIron", "flameMaterial": "ChandelierCandleGlow"}),
        ("object_add_gemstone", {"name": "MantelCrystalOrb", "cut": "brilliant", "radius": 0.22, "facets": 16, "restOnY0": True, "translation": [0.0, 1.76, -4.64], "material": "BohemianLeadCrystal"}),
        # V5.1 HERO 2: Flanking Versailles Walnut Grand Library Bookshelves with Leather Tomes & Brass Rolling Ladders!
        ("object_add_bookshelf", {"name": "GrandBookshelf_Left", "width": 2.65, "height": 3.65, "depth": 0.56, "tiers": 5, "translation": [-3.42, 0.0, -5.02], "woodMaterial": "FrenchWalnutCase", "bookMaterial": "MoroccanLeatherTomes", "brassMaterial": "GildedVersaillesBrass"}),
        ("object_add_bookshelf", {"name": "GrandBookshelf_Right", "width": 2.65, "height": 3.65, "depth": 0.56, "tiers": 5, "translation": [3.42, 0.0, -5.02], "woodMaterial": "FrenchWalnutCase", "bookMaterial": "MoroccanLeatherTomes", "brassMaterial": "GildedVersaillesBrass"}),
        # V5.0 HERO 3: Versailles Grand Crystal & Gilt-Brass Chandelier suspended cleanly in frame!
        ("object_add_chandelier", {"name": "VersaillesGrandChandelier", "radius": 1.24, "height": 2.55, "arms": 10, "segments": 24, "translation": [0.0, 2.98, -1.65], "brassMaterial": "GildedVersaillesBrass", "crystalMaterial": "BohemianLeadCrystal", "flameMaterial": "ChandelierCandleGlow"}),
        # Foreground Storytelling: Steinway Concert Grand Piano + Emerald Velvet Lounge Chair + Marble Side Table & Crystal Goblet
        ("object_add_grand_piano", {"name": "BallroomGrandPiano", "length": 2.25, "width": 1.48, "lidAngleDegrees": 36.0, "translation": [-2.25, 0.0, -0.75], "rotationDegrees": [0.0, 38.0, 0.0], "bodyMaterial": "SteinwayEbonyLacquer", "brassMaterial": "GildedVersaillesBrass", "keysMaterial": "CarraraHearthMarble"}),
        ("object_add_midcentury_chair", {"name": "SalonVelvetChair", "translation": [2.25, 0.0, -1.20], "rotationDegrees": [0.0, -142.0, 0.0], "woodMaterial": "FrenchWalnutCase", "upholsteryMaterial": "EmeraldVelvetSalon"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "SideTableTop", "radius": 0.34, "height": 0.04, "segments": 32, "translation": [1.38, 0.66, -1.85], "material": "CarraraHearthMarble"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "SideTableStem", "radius": 0.045, "height": 0.64, "segments": 20, "translation": [1.38, 0.32, -1.85], "material": "GildedVersaillesBrass"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "SideTableBase", "radius": 0.22, "height": 0.04, "segments": 24, "translation": [1.38, 0.02, -1.85], "material": "GildedVersaillesBrass"}),
        ("object_add_wine_glass", {"name": "SalonCrystalGoblet", "height": 0.24, "translation": [1.32, 0.68, -1.82], "material": "BohemianLeadCrystal"}),
        ("object_add_pillar_candle", {"name": "TableCandle", "radius": 0.042, "height": 0.16, "translation": [1.48, 0.68, -1.90], "waxMaterial": "BeeswaxCandleSSS", "wickMaterial": "ForgedHearthIron", "flameMaterial": "ChandelierCandleGlow"}),
        # Royal Versailles Lighting: Rich Warm Candlelit Chandelier + Blazing Hearth Firelight + Subtle Cool Moonlit Balcony Rim!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.02, 0.03, 0.06],
            "exposureStops": -0.08,
            "ambientIntensity": 0.10,
            "hdriRotationDegrees": 45.0,
            "hdriBackgroundBlur": 0.35,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "ChandelierWarmGlow", "kind": "point", "position": [0.0, 3.72, -1.65], "color": [1.0, 0.80, 0.48], "intensity": 48.0, "range": 14.0, "castsShadows": True}),
        ("object_add_light", {"name": "HearthFireLight", "kind": "point", "position": [0.0, 0.62, -4.45], "color": [1.0, 0.45, 0.12], "intensity": 42.0, "range": 10.5, "castsShadows": True}),
        ("object_add_light", {"name": "MoonlitWindowRim", "kind": "area", "position": [-5.2, 3.2, 1.4], "target": [0.8, 1.2, -3.5], "color": [0.32, 0.56, 1.0], "intensity": 13.5, "areaWidth": 2.4, "areaHeight": 3.4, "castsShadows": True}),
        ("object_add_light", {"name": "SalonFillSoftbox", "kind": "area", "position": [4.2, 3.4, 3.6], "target": [-0.4, 1.6, -2.5], "color": [0.95, 0.84, 0.68], "intensity": 4.2, "areaWidth": 2.8, "areaHeight": 2.2, "castsShadows": False}),
        # V5.1 Kodak 2383 Theatrical Color Grading + Subtle 35mm Grain + Silky 28-Tap Panavision Anamorphic Crystal Sparkle!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.14, "anamorphicGlare": 0.48, "chromaticAberration": 0.10, "vignetteIntensity": 0.28}),
        ("object_add_camera", {"name": "BallroomHeroCam", "position": [0.58, 2.02, 5.15], "target": [0.0, 2.30, -3.2], "focalLengthMM": 24.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "BallroomHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 7.6, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("VersaillesCrystalBallroom", calls)


def build_deep_sea_bathysphere():
    macpoly_path = os.path.join(EXAMPLES, "DeepSeaBathysphere.macpoly")
    usdz_path = os.path.join(EXAMPLES, "DeepSeaBathysphere.usdz")
    png_path = os.path.join(EXAMPLES, "DeepSeaBathysphere.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "DeepSeaBathysphere"}),
        # V5.2 Deep-Sea Bathysphere Showcase: Research Submersible + Bioluminescent Coral Reefs + V5.2 Stained-Glass Sunken Sanctuary + Abyssal Turquoise Fog!
        ("material_create", {"name": "AbyssalSeabedSand", "baseColor": [0.05, 0.11, 0.15, 1.0], "metallic": 0.0, "roughness": 0.58, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        ("material_create", {"name": "TrenchBasaltRock", "baseColor": [0.04, 0.08, 0.11, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "marble", "patternScale": 0.35}),
        ("material_create", {"name": "ExpeditionYellowHull", "baseColor": [0.98, 0.62, 0.04, 1.0], "metallic": 0.25, "roughness": 0.20, "clearcoat": 0.90, "clearcoatRoughness": 0.06, "surfacePattern": "brushedMetal", "patternScale": 1.6}),
        ("material_create", {"name": "PressureAcrylicDome", "baseColor": [0.03, 0.14, 0.24, 1.0], "metallic": 0.85, "roughness": 0.035, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "iridescence": 0.78}),
        ("material_create", {"name": "HalogenSearchlight", "baseColor": [1.0, 0.94, 0.78, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [14.0, 11.2, 6.8]}),
        ("material_create", {"name": "StaghornCoralBranch", "baseColor": [0.58, 0.14, 0.14, 1.0], "metallic": 0.0, "roughness": 0.62, "subsurface": 0.65, "subsurfaceColor": [0.95, 0.28, 0.22]}),
        ("material_create", {"name": "BioCyanAnemone", "baseColor": [0.04, 0.72, 0.88, 1.0], "metallic": 0.0, "roughness": 0.24, "emissive": [0.06, 2.2, 3.1]}),
        ("material_create", {"name": "BioMagentaAnemone", "baseColor": [0.82, 0.12, 0.54, 1.0], "metallic": 0.0, "roughness": 0.26, "emissive": [2.4, 0.20, 1.55]}),
        ("material_create", {"name": "SunkenAtlantisStone", "baseColor": [0.16, 0.24, 0.27, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "brick", "patternScale": 0.95}),
        ("material_create", {"name": "SunkenStainedGlass", "baseColor": [0.85, 0.62, 0.88, 1.0], "metallic": 0.08, "roughness": 0.05, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "iridescence": 0.25, "surfacePattern": "stainedGlass", "patternScale": 1.45}),
        ("material_create", {"name": "GoldRelicTrim", "baseColor": [0.94, 0.74, 0.26, 1.0], "metallic": 0.96, "roughness": 0.18}),
        # Abyssal Rippled Seabed & Flanking Volcanic Trench Walls
        ("object_add_primitive", {"kind": "plane", "name": "AbyssalSeabed", "size": 120.0, "translation": [0.0, 0.0, -10.0], "material": "AbyssalSeabedSand"}),
        ("object_add_cliff_island", {"name": "TrenchWall_Left", "radius": 11.0, "height": 7.5, "plateauRadius": 2.4, "seed": 811, "segments": 32, "translation": [-12.5, -0.4, -10.0], "material": "TrenchBasaltRock"}),
        ("object_add_cliff_island", {"name": "TrenchWall_Right", "radius": 12.0, "height": 8.4, "plateauRadius": 2.8, "seed": 919, "segments": 32, "translation": [13.2, -0.4, -12.0], "material": "TrenchBasaltRock"}),
        # V5.2 HERO 1: Expedition Deep-Sea Research Submersible in classic 3/4 profile hovering over the glowing reef!
        ("object_add_submersible", {"name": "AlvinBathysphere", "radius": 1.18, "length": 4.4, "segments": 36, "translation": [-1.55, 1.45, -0.35], "rotationDegrees": [5.0, 58.0, -4.0], "hullMaterial": "ExpeditionYellowHull", "viewportMaterial": "PressureAcrylicDome", "lightMaterial": "HalogenSearchlight"}),
        # V5.2 HERO 2: Glowing Bioluminescent Coral Reef Forest!
        ("object_add_coral_reef", {"name": "CoralReef_FG_Left", "radius": 1.45, "height": 1.60, "seed": 107, "translation": [-3.6, 0.0, 1.4], "coralMaterial": "StaghornCoralBranch", "polypMaterial": "BioCyanAnemone"}),
        ("object_add_coral_reef", {"name": "CoralReef_FG_Right", "radius": 1.50, "height": 1.65, "seed": 229, "translation": [3.2, 0.0, 1.1], "coralMaterial": "StaghornCoralBranch", "polypMaterial": "BioMagentaAnemone"}),
        ("object_add_coral_reef", {"name": "CoralReef_Mid_Center", "radius": 1.75, "height": 1.50, "seed": 353, "translation": [-0.6, 0.0, -3.2], "coralMaterial": "StaghornCoralBranch", "polypMaterial": "BioCyanAnemone"}),
        ("object_add_coral_reef", {"name": "CoralReef_Back_Right", "radius": 1.9, "height": 2.05, "seed": 509, "translation": [5.1, 0.0, -3.5], "coralMaterial": "StaghornCoralBranch", "polypMaterial": "BioMagentaAnemone"}),
        # V5.2 HERO 3: Sunken Atlantean Archway with Crisp Voronoi Cathedral Stained-Glass Rose Window!
        ("object_add_archway", {"name": "SunkenSanctuaryArch", "style": "gothic", "span": 3.4, "height": 4.8, "depth": 0.95, "translation": [2.25, 0.0, -4.4], "rotationDegrees": [0.0, -24.0, 0.0], "material": "SunkenAtlantisStone"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "StainedGlassRoseDisc", "radius": 1.24, "height": 0.14, "segments": 40, "translation": [2.25, 2.75, -4.4], "rotationDegrees": [90.0, -24.0, 0.0], "material": "SunkenStainedGlass"}),
        ("object_add_fluted_column", {"name": "SunkenColumn_L", "radius": 0.28, "height": 3.4, "flutes": 14, "translation": [-4.2, 0.0, -4.6], "rotationDegrees": [8.0, 12.0, -14.0], "material": "SunkenAtlantisStone"}),
        ("object_add_fluted_column", {"name": "FallenColumn_FG", "radius": 0.24, "height": 2.6, "flutes": 14, "translation": [0.3, 0.24, 2.5], "rotationDegrees": [84.0, 32.0, 12.0], "material": "SunkenAtlantisStone"}),
        # Abyssal Pelagic Ocean Lighting: Cool Ocean Surface Caustics + Submersible Spotlight Beam + Bioluminescent Reef Glow!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.004, 0.036, 0.072],
            "exposureStops": -0.05,
            "ambientIntensity": 0.16,
            "hdriRotationDegrees": 115.0,
            "hdriBackgroundBlur": 0.5,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "SurfaceOceanShaft", "kind": "directional", "position": [-7.0, 18.0, 6.0], "target": [0.5, 1.0, -2.5], "color": [0.22, 0.78, 1.0], "intensity": 2.2, "castsShadows": True}),
        ("object_add_light", {"name": "SubmersibleFloodBeam", "kind": "spot", "position": [-0.25, 3.05, 0.45], "target": [2.25, 2.55, -4.4], "color": [1.0, 0.94, 0.80], "intensity": 145.0, "range": 18.0, "innerConeDegrees": 16.0, "outerConeDegrees": 38.0, "castsShadows": True}),
        ("object_add_light", {"name": "SubmersibleHeroFill", "kind": "area", "position": [2.5, 4.2, 5.2], "target": [-1.5, 2.2, -0.35], "color": [0.76, 0.90, 1.0], "intensity": 11.0, "areaWidth": 2.6, "areaHeight": 2.2, "castsShadows": False}),
        ("object_add_light", {"name": "BioCyanGlow", "kind": "point", "position": [-1.8, 1.0, -1.2], "color": [0.08, 0.88, 1.0], "intensity": 12.0, "range": 7.0, "castsShadows": False}),
        ("object_add_light", {"name": "BioMagentaGlow", "kind": "point", "position": [3.0, 1.15, 0.85], "color": [1.0, 0.22, 0.72], "intensity": 10.0, "range": 6.5, "castsShadows": False}),
        # V5.1 Kodak 2383 Cinema Color Grade (rich golden yellow hull + deep abyssal teal water!) + Anamorphic Glare + Turquoise Abyssal Fog!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.10, "anamorphicGlare": 0.50, "chromaticAberration": 0.14, "vignetteIntensity": 0.26}),
        ("configure_atmosphere", {
            "fogDensity": 0.044,
            "fogColor": [0.014, 0.12, 0.20],
            "fogHeightFalloff": 0.05,
            "fogBaseHeight": 2.2,
            "fogStartDistance": 4.2,
            "fogMaxOpacity": 0.85
        }),
        ("object_add_camera", {"name": "BathysphereHeroCam", "position": [0.55, 2.55, 7.95], "target": [0.25, 2.25, -1.8], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "BathysphereHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 7.2, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("DeepSeaBathysphere", calls)


def build_samurai_dojo_armory():
    macpoly_path = os.path.join(EXAMPLES, "SamuraiDojoArmory.macpoly")
    usdz_path = os.path.join(EXAMPLES, "SamuraiDojoArmory.usdz")
    png_path = os.path.join(EXAMPLES, "SamuraiDojoArmory.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "SamuraiDojoArmory"}),
        # V5.3 33rd Flagship Showcase! Hand-Forged Damascus Steel Katana + Antique Library Globe + Imperial Jade Teapot + Beeswax Candles + Kodak 2383!
        ("material_create", {"name": "TamahaganeDamascus", "baseColor": [0.80, 0.84, 0.90, 1.0], "metallic": 0.98, "roughness": 0.11, "clearcoat": 0.35, "clearcoatRoughness": 0.05, "surfacePattern": "damascusSteel", "patternScale": 4.6}),
        ("material_create", {"name": "GiltBronzeTsuba", "baseColor": [0.95, 0.72, 0.26, 1.0], "metallic": 0.96, "roughness": 0.16, "surfacePattern": "hammeredMetal", "patternScale": 4.8}),
        ("material_create", {"name": "UrushiBlackLacquer", "baseColor": [0.018, 0.015, 0.018, 1.0], "metallic": 0.0, "roughness": 0.035, "clearcoat": 1.0, "clearcoatRoughness": 0.012}),
        ("material_create", {"name": "DojoHinokiTimber", "baseColor": [0.16, 0.08, 0.035, 1.0], "metallic": 0.0, "roughness": 0.26, "clearcoat": 0.42, "surfacePattern": "woodGrain", "patternScale": 2.6}),
        ("material_create", {"name": "TatamiWovenFloor", "baseColor": [0.22, 0.18, 0.12, 1.0], "metallic": 0.0, "roughness": 0.82, "surfacePattern": "checker", "patternScale": 1.1}),
        ("material_create", {"name": "ShojiPlasterWall", "baseColor": [0.26, 0.23, 0.19, 1.0], "metallic": 0.0, "roughness": 0.76, "surfacePattern": "marble", "patternScale": 0.65}),
        ("material_create", {"name": "AntiqueParchmentGlobe", "baseColor": [0.44, 0.34, 0.20, 1.0], "metallic": 0.0, "roughness": 0.28, "clearcoat": 0.55, "surfacePattern": "marble", "patternScale": 3.4}),
        ("material_create", {"name": "ImperialJadeVessel", "baseColor": [0.06, 0.38, 0.24, 1.0], "metallic": 0.0, "roughness": 0.07, "clearcoat": 1.0, "subsurface": 0.72, "subsurfaceColor": [0.12, 0.78, 0.44]}),
        ("material_create", {"name": "BeeswaxCandleSSS", "baseColor": [0.94, 0.80, 0.52, 1.0], "metallic": 0.0, "roughness": 0.30, "subsurface": 0.86, "subsurfaceColor": [1.0, 0.58, 0.16]}),
        ("material_create", {"name": "CandleFlameGlow", "baseColor": [1.0, 0.88, 0.54, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [20.0, 12.2, 3.6]}),
        ("material_create", {"name": "DojoLanternIron", "baseColor": [0.06, 0.06, 0.07, 1.0], "metallic": 0.75, "roughness": 0.42}),
        ("material_create", {"name": "CrimsonSilkRunner", "baseColor": [0.24, 0.025, 0.035, 1.0], "metallic": 0.0, "roughness": 0.72, "sheenColor": [0.72, 0.18, 0.14], "sheenRoughness": 0.38, "surfacePattern": "hexMosaic", "patternScale": 4.4}),
        ("material_create", {"name": "ScrollSilkDark", "baseColor": [0.10, 0.09, 0.08, 1.0], "metallic": 0.0, "roughness": 0.68, "surfacePattern": "marble", "patternScale": 1.8}),
        # Dojo Tatami Floor, Low Carved Hinoki Tokonoma Display Altar & Crimson Silk Runner
        ("object_add_primitive", {"kind": "plane", "name": "DojoTatamiFloor", "size": 16.0, "translation": [0.0, 0.0, -1.0], "material": "TatamiWovenFloor"}),
        ("object_add_primitive", {"kind": "cube", "name": "TokonomaAltar", "size": 1.0, "translation": [-0.15, 0.24, -0.55], "scale": [2.65, 0.48, 1.25], "material": "DojoHinokiTimber"}),
        ("object_add_primitive", {"kind": "cube", "name": "CrimsonTableRunner", "size": 1.0, "translation": [-0.15, 0.486, -0.55], "scale": [1.95, 0.012, 0.92], "material": "CrimsonSilkRunner"}),
        # Enclosed Dojo Timber & Shoji Backdrop + Hanging Tokonoma Kakemono Scroll
        ("object_add_primitive", {"kind": "cube", "name": "DojoBackWall", "size": 1.0, "translation": [0.0, 2.2, -2.65], "scale": [10.0, 4.4, 0.20], "material": "ShojiPlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "DojoLeftWall", "size": 1.0, "translation": [-4.2, 2.2, 0.5], "scale": [0.20, 4.4, 8.0], "material": "ShojiPlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "DojoRightWall", "size": 1.0, "translation": [4.2, 2.2, 0.5], "scale": [0.20, 4.4, 8.0], "material": "ShojiPlasterWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "TokonomaScroll", "size": 1.0, "translation": [-0.15, 1.52, -2.53], "scale": [0.92, 1.38, 0.02], "material": "ScrollSilkDark"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "ScrollRollerTop", "radius": 0.025, "height": 1.04, "segments": 16, "translation": [-0.15, 2.21, -2.51], "rotationDegrees": [0.0, 0.0, 90.0], "material": "GiltBronzeTsuba"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "ScrollRollerBot", "radius": 0.028, "height": 1.08, "segments": 16, "translation": [-0.15, 0.83, -2.51], "rotationDegrees": [0.0, 0.0, 90.0], "material": "GiltBronzeTsuba"}),
        ("object_add_primitive", {"kind": "cube", "name": "DojoBeam_Top", "size": 1.0, "translation": [0.0, 2.45, -2.50], "scale": [9.0, 0.16, 0.16], "material": "DojoHinokiTimber"}),
        ("object_add_primitive", {"kind": "cube", "name": "DojoPillar_L", "size": 1.0, "translation": [-1.85, 2.0, -2.48], "scale": [0.18, 4.0, 0.18], "material": "DojoHinokiTimber"}),
        ("object_add_primitive", {"kind": "cube", "name": "DojoPillar_R", "size": 1.0, "translation": [1.85, 2.0, -2.48], "scale": [0.18, 4.0, 0.18], "material": "DojoHinokiTimber"}),
        # V5.3 HERO 1: Master-Forged Damascus Steel Katana resting majestically center-stage on the Tokonoma Altar!
        ("object_add_katana", {"name": "MasamuneDamascusKatana", "bladeLength": 1.05, "standIncluded": True, "translation": [-0.22, 0.492, -0.42], "rotationDegrees": [0.0, -8.0, 0.0], "bladeMaterial": "TamahaganeDamascus", "fittingsMaterial": "GiltBronzeTsuba", "lacquerMaterial": "UrushiBlackLacquer"}),
        # V5.3 HERO 2: Renaissance Brass Armillary & Library Terrestrial Globe fully framed beside the Tokonoma!
        ("object_add_antique_globe", {"name": "NavigatorLibraryGlobe", "radius": 0.34, "height": 1.32, "translation": [1.58, 0.0, -0.78], "rotationDegrees": [0.0, -26.0, 0.0], "woodMaterial": "DojoHinokiTimber", "brassMaterial": "GiltBronzeTsuba", "globeMaterial": "AntiqueParchmentGlobe"}),
        # Companion Scholarly & Ceremonial Props: Imperial Jade Teapot + Twin SSS Beeswax Pillar Candles
        ("object_add_ceramic_teapot", {"name": "DojoJadeTeapot", "bodyRadius": 0.19, "height": 0.28, "segments": 36, "translation": [-1.14, 0.492, -0.32], "rotationDegrees": [0.0, 28.0, 0.0], "bodyMaterial": "ImperialJadeVessel", "lidMaterial": "GiltBronzeTsuba"}),
        ("object_add_pillar_candle", {"name": "AltarCandle_Left", "radius": 0.052, "height": 0.26, "translation": [-1.28, 0.492, -0.82], "waxMaterial": "BeeswaxCandleSSS", "wickMaterial": "DojoLanternIron", "flameMaterial": "CandleFlameGlow"}),
        ("object_add_pillar_candle", {"name": "AltarCandle_Right", "radius": 0.048, "height": 0.21, "translation": [0.88, 0.492, -0.78], "waxMaterial": "BeeswaxCandleSSS", "wickMaterial": "DojoLanternIron", "flameMaterial": "CandleFlameGlow"}),
        ("object_add_pillar_candle", {"name": "FloorCandle_Left", "radius": 0.068, "height": 0.34, "translation": [-1.95, 0.0, -0.55], "waxMaterial": "BeeswaxCandleSSS", "wickMaterial": "DojoLanternIron", "flameMaterial": "CandleFlameGlow"}),
        # Dramatic Chiaroscuro Dojo Lighting: Rich Candlelit Contrast + Cool Moonlit Rim catching the Damascus Steel Folds!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.010, 0.014, 0.020],
            "exposureStops": -0.45,
            "ambientIntensity": 0.08,
            "hdriRotationDegrees": 70.0,
            "hdriBackgroundBlur": 0.4,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "BladeSpecKeySoftbox", "kind": "area", "position": [-0.35, 2.05, 1.65], "target": [-0.15, 0.88, -0.45], "color": [1.0, 0.86, 0.68], "intensity": 6.2, "areaWidth": 1.8, "areaHeight": 0.70, "castsShadows": True}),
        ("object_add_light", {"name": "MoonlitShojiRim", "kind": "area", "position": [3.0, 2.2, 0.8], "target": [-0.1, 0.85, -0.55], "color": [0.34, 0.58, 1.0], "intensity": 4.8, "areaWidth": 1.6, "areaHeight": 2.2, "castsShadows": True}),
        ("object_add_light", {"name": "WarmCandleGlow_L", "kind": "point", "position": [-1.28, 0.88, -0.78], "color": [1.0, 0.60, 0.20], "intensity": 5.5, "range": 4.5, "castsShadows": False}),
        ("object_add_light", {"name": "WarmCandleGlow_R", "kind": "point", "position": [0.88, 0.84, -0.74], "color": [1.0, 0.60, 0.20], "intensity": 5.5, "range": 4.5, "castsShadows": False}),
        # V5.1 Kodak 2383 Theatrical Print Grade + Subtle 35mm Grain + Silky Anamorphic Candle Flares!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.14, "anamorphicGlare": 0.52, "chromaticAberration": 0.10, "vignetteIntensity": 0.30}),
        ("object_add_camera", {"name": "DojoHeroCam", "position": [0.28, 1.32, 2.95], "target": [0.18, 0.86, -0.58], "focalLengthMM": 31.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "DojoHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 2.8, "focusDistance": 2.85, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("SamuraiDojoArmory", calls)


def build_lunar_crater_outpost():
    macpoly_path = os.path.join(EXAMPLES, "LunarCraterOutpost.macpoly")
    usdz_path = os.path.join(EXAMPLES, "LunarCraterOutpost.usdz")
    png_path = os.path.join(EXAMPLES, "LunarCraterOutpost.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "LunarCraterOutpost"}),
        # V5.4 34th Flagship Showcase! Artemis Lunar Rover + Gold-Kapton Satellite with V5.4 `circuitTrace` Solar Wings + Habitat Biodome + Earthrise!
        ("material_create", {"name": "LunarRegolith", "baseColor": [0.22, 0.23, 0.25, 1.0], "metallic": 0.0, "roughness": 0.94, "surfacePattern": "hammeredMetal", "patternScale": 0.42}),
        ("material_create", {"name": "CraterBasalt", "baseColor": [0.16, 0.17, 0.19, 1.0], "metallic": 0.0, "roughness": 0.94, "surfacePattern": "hammeredMetal", "patternScale": 0.24}),
        ("material_create", {"name": "GoldKaptonMLI", "baseColor": [0.98, 0.74, 0.22, 1.0], "metallic": 0.97, "roughness": 0.20, "surfacePattern": "hammeredMetal", "patternScale": 4.2}),
        ("material_create", {"name": "SolarCircuitWings", "baseColor": [0.03, 0.13, 0.36, 1.0], "metallic": 0.65, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "iridescence": 0.32, "surfacePattern": "circuitTrace", "patternScale": 1.55}),
        ("material_create", {"name": "ArtemisWhiteTitanium", "baseColor": [0.78, 0.80, 0.84, 1.0], "metallic": 0.48, "roughness": 0.26, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "LunarMeshWheel", "baseColor": [0.28, 0.30, 0.34, 1.0], "metallic": 0.85, "roughness": 0.38, "surfacePattern": "carbonWeave", "patternScale": 5.0}),
        ("material_create", {"name": "HabitatCrystalDome", "baseColor": [0.58, 0.78, 0.92, 1.0], "metallic": 0.18, "roughness": 0.06, "clearcoat": 1.0, "transmission": 0.72, "ior": 1.48, "surfacePattern": "hexMosaic", "patternScale": 1.35}),
        ("material_create", {"name": "HabitatWarmInterior", "baseColor": [1.0, 0.76, 0.38, 1.0], "metallic": 0.0, "roughness": 0.25, "emissive": [2.2, 1.35, 0.48]}),
        ("material_create", {"name": "RoverFloodLED", "baseColor": [0.88, 0.96, 1.0, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [14.0, 18.0, 24.0]}),
        ("material_create", {"name": "EarthMarbleOrb", "baseColor": [0.06, 0.32, 0.88, 1.0], "metallic": 0.0, "roughness": 0.55, "surfacePattern": "marble", "patternScale": 0.42}),
        # Cratered Lunar Mare Regolith Surface & Rim Mountains
        ("object_add_primitive", {"kind": "plane", "name": "LunarMareFloor", "size": 180.0, "translation": [0.0, 0.0, -25.0], "material": "LunarRegolith"}),
        ("object_add_cliff_island", {"name": "CraterRim_Left", "radius": 18.0, "height": 8.5, "plateauRadius": 3.5, "seed": 211, "segments": 36, "translation": [-19.5, -0.5, -22.0], "material": "CraterBasalt"}),
        ("object_add_cliff_island", {"name": "CraterRim_Right", "radius": 20.0, "height": 9.8, "plateauRadius": 4.2, "seed": 317, "segments": 36, "translation": [21.0, -0.5, -25.0], "material": "CraterBasalt"}),
        ("object_add_cliff_island", {"name": "DistantMarePeak", "radius": 26.0, "height": 11.5, "plateauRadius": 6.0, "seed": 433, "segments": 36, "translation": [2.0, -0.6, -52.0], "material": "CraterBasalt"}),
        # Crescent-Lit Blue Marble Earthrise in the Starry Lunar Sky!
        ("object_add_primitive", {"kind": "sphere", "name": "BlueMarbleEarth", "radius": 4.6, "segments": 44, "rings": 32, "translation": [-10.8, 13.8, -42.0], "material": "EarthMarbleOrb"}),
        # V5.4 HERO 1: Artemis Lunar Exploration Rover parked in crisp foreground raking sunlight!
        ("object_add_lunar_rover", {"name": "ArtemisLunarRover", "length": 3.3, "width": 2.15, "translation": [-1.85, 0.0, 1.2], "rotationDegrees": [0.0, 34.0, 0.0], "chassisMaterial": "ArtemisWhiteTitanium", "wheelMaterial": "LunarMeshWheel", "lightMaterial": "RoverFloodLED"}),
        # V5.4 HERO 2: Gold-Kapton Orbital Relay Satellite with V5.4 `circuitTrace` Solar Wings hovering cleanly inside frame!
        ("object_add_satellite", {"name": "GatewayOrbitalRelay", "wingSpan": 7.6, "bodyLength": 1.80, "translation": [1.85, 3.85, -3.8], "rotationDegrees": [14.0, -24.0, -9.0], "foilMaterial": "GoldKaptonMLI", "solarMaterial": "SolarCircuitWings", "sensorMaterial": "RoverFloodLED"}),
        # Pressurized Hex-Grid Geodesic Lunar Habitat Biodome + Gold Airlock Tunnel
        ("object_add_primitive", {"kind": "cylinder", "name": "HabitatFoundation", "radius": 3.2, "height": 0.36, "segments": 36, "translation": [3.2, 0.18, -5.4], "material": "ArtemisWhiteTitanium"}),
        ("object_add_geodesic_dome", {"name": "LunarBiodome", "radius": 3.05, "subdivisions": 2, "hemisphere": True, "wallThickness": 0.06, "translation": [3.2, 0.36, -5.4], "material": "HabitatCrystalDome"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "HabitatCoreGlow", "radius": 1.15, "height": 1.4, "segments": 24, "translation": [3.2, 1.06, -5.4], "material": "HabitatWarmInterior"}),
        ("object_add_primitive", {"kind": "cube", "name": "HabitatAirlock", "size": 1.0, "translation": [0.45, 0.92, -4.7], "scale": [1.8, 1.15, 1.25], "rotationDegrees": [0.0, -14.0, 0.0], "material": "GoldKaptonMLI"}),
        # Crisp Vacuum-Space Solar Key + Blue Earthshine Rim + Warm Habitat Glow (sunset IBL for pure gold Kapton foil reflections!)
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.002, 0.003, 0.007],
            "exposureStops": -0.20,
            "ambientIntensity": 0.06,
            "hdriRotationDegrees": 140.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "RakingLunarSun", "kind": "directional", "position": [22.0, 10.5, 14.0], "target": [0.0, 1.5, -2.0], "color": [1.0, 0.96, 0.90], "intensity": 3.6, "castsShadows": True}),
        ("object_add_light", {"name": "BlueEarthshineRim", "kind": "directional", "position": [-14.0, 14.0, -28.0], "target": [0.0, 1.5, 0.0], "color": [0.24, 0.56, 1.0], "intensity": 0.85, "castsShadows": False}),
        ("object_add_light", {"name": "HabitatWarmLight", "kind": "point", "position": [3.2, 1.85, -5.4], "color": [1.0, 0.74, 0.36], "intensity": 16.0, "range": 12.0, "castsShadows": True}),
        ("object_add_light", {"name": "RoverHeadlampSpot", "kind": "spot", "position": [-0.85, 0.95, 2.45], "target": [3.5, 0.4, -2.5], "color": [0.85, 0.96, 1.0], "intensity": 48.0, "range": 14.0, "innerConeDegrees": 14.0, "outerConeDegrees": 34.0, "castsShadows": False}),
        # AgX Cinema + Kodak 2383 + Crisp Vacuum Space Anamorphic Glare!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.12, "anamorphicGlare": 0.48, "chromaticAberration": 0.12, "vignetteIntensity": 0.24}),
        ("object_add_camera", {"name": "LunarOutpostHeroCam", "position": [0.85, 2.55, 9.25], "target": [0.55, 2.45, -3.2], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "LunarOutpostHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 11.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("LunarCraterOutpost", calls)


def build_victorian_clocktower_fog():
    macpoly_path = os.path.join(EXAMPLES, "VictorianClocktowerFog.macpoly")
    usdz_path = os.path.join(EXAMPLES, "VictorianClocktowerFog.usdz")
    png_path = os.path.join(EXAMPLES, "VictorianClocktowerFog.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "VictorianClocktowerFog"}),
        # V5.5 35th Flagship Showcase! Big Ben Clock Tower + 1920s Heritage Streetcar + V5.5 `scales` & `herringbone` Shaders + Wet Cobblestone Fog!
        ("material_create", {"name": "WetVictorianCobbles", "baseColor": [0.16, 0.14, 0.12, 1.0], "metallic": 0.04, "roughness": 0.16, "clearcoat": 0.90, "clearcoatRoughness": 0.05, "surfacePattern": "herringbone", "patternScale": 1.85}),
        ("material_create", {"name": "ThamesTwilightWater", "baseColor": [0.015, 0.035, 0.055, 1.0], "metallic": 0.10, "roughness": 0.025, "clearcoat": 1.0, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        ("material_create", {"name": "WestminsterLimestone", "baseColor": [0.46, 0.40, 0.32, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "brick", "patternScale": 0.75}),
        ("material_create", {"name": "ScaledSlateTurret", "baseColor": [0.14, 0.24, 0.28, 1.0], "metallic": 0.18, "roughness": 0.24, "clearcoat": 0.65, "surfacePattern": "scales", "patternScale": 1.35}),
        ("material_create", {"name": "VictorianGiltBronze", "baseColor": [0.22, 0.16, 0.08, 1.0], "metallic": 0.94, "roughness": 0.24, "surfacePattern": "hammeredMetal", "patternScale": 3.5}),
        ("material_create", {"name": "IlluminatedClockDial", "baseColor": [1.0, 0.92, 0.72, 1.0], "metallic": 0.0, "roughness": 0.12, "emissive": [2.2, 1.68, 0.90]}),
        ("material_create", {"name": "TramCrimsonEnamel", "baseColor": [0.58, 0.05, 0.07, 1.0], "metallic": 0.18, "roughness": 0.12, "clearcoat": 1.0, "clearcoatRoughness": 0.025}),
        ("material_create", {"name": "TramPolishedTeak", "baseColor": [0.30, 0.15, 0.06, 1.0], "metallic": 0.0, "roughness": 0.22, "clearcoat": 0.65, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "TramEdisonGlow", "baseColor": [1.0, 0.84, 0.46, 1.0], "metallic": 0.0, "roughness": 0.08, "emissive": [3.4, 2.2, 0.78]}),
        ("material_create", {"name": "GasLampFlameGlow", "baseColor": [1.0, 0.88, 0.56, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [11.5, 7.6, 2.8]}),
        ("material_create", {"name": "GaslampWroughtIron", "baseColor": [0.06, 0.07, 0.08, 1.0], "metallic": 0.82, "roughness": 0.36}),
        ("material_create", {"name": "SteelTramRail", "baseColor": [0.72, 0.75, 0.80, 1.0], "metallic": 0.96, "roughness": 0.14}),
        # Wet Rain-Slicked Victorian Herringbone Cobblestone Embankment + Steel Tram Rails + Thames River!
        ("object_add_primitive", {"kind": "plane", "name": "ThamesRiver", "size": 160.0, "translation": [0.0, -0.35, -20.0], "material": "ThamesTwilightWater"}),
        ("object_add_primitive", {"kind": "cube", "name": "EmbankmentBoulevard", "size": 1.0, "translation": [-1.2, -0.25, -4.0], "scale": [14.0, 0.50, 48.0], "material": "WetVictorianCobbles"}),
        ("object_add_primitive", {"kind": "cube", "name": "EmbankmentParapet", "size": 1.0, "translation": [5.55, 0.45, -4.0], "scale": [0.50, 0.92, 46.0], "material": "WestminsterLimestone"}),
        # Gleaming twin steel tram rails receding along the boulevard!
        ("object_add_primitive", {"kind": "cube", "name": "TramRail_L", "size": 1.0, "translation": [-2.70, 0.015, -4.0], "scale": [0.08, 0.03, 44.0], "material": "SteelTramRail"}),
        ("object_add_primitive", {"kind": "cube", "name": "TramRail_R", "size": 1.0, "translation": [-1.10, 0.015, -4.0], "scale": [0.08, 0.03, 44.0], "material": "SteelTramRail"}),
        # V5.5 HERO 1: Soaring Elizabethan Gothic Grand Clock Tower with Crisp 10:10 Bronze Hands & Glowing Opal Dials!
        ("object_add_clock_tower", {"name": "WestminsterClockTower", "width": 4.4, "height": 20.5, "translation": [2.2, 0.0, -14.5], "rotationDegrees": [0.0, -20.0, 0.0], "stoneMaterial": "WestminsterLimestone", "bronzeMaterial": "VictorianGiltBronze", "dialMaterial": "IlluminatedClockDial"}),
        # Flanking Gothic Parliament Turrets with Ashlar Masonry & V5.5 `scales` Scalloped Slate Roof Spires!
        ("object_add_castle_tower", {"name": "ParliamentTurret_L", "radius": 2.3, "height": 11.8, "hasSpireRoof": True, "segments": 32, "translation": [-7.4, 0.0, -17.5], "stoneMaterial": "WestminsterLimestone", "roofMaterial": "ScaledSlateTurret"}),
        ("object_add_castle_tower", {"name": "ParliamentTurret_R", "radius": 2.1, "height": 10.6, "hasSpireRoof": True, "segments": 32, "translation": [8.6, 0.0, -19.5], "stoneMaterial": "WestminsterLimestone", "roofMaterial": "ScaledSlateTurret"}),
        # V5.5 HERO 2: Crimson & Teak 1920s Heritage Electric Streetcar gliding along the wet tracks!
        ("object_add_streetcar", {"name": "WestminsterTram28", "length": 7.6, "width": 2.25, "height": 3.3, "translation": [-1.90, 0.0, 1.8], "rotationDegrees": [0.0, 0.0, 0.0], "bodyMaterial": "TramCrimsonEnamel", "trimMaterial": "TramPolishedTeak", "glowMaterial": "TramEdisonGlow"}),
        # Victorian Gaslight Lantern Posts lining the foggy boulevard!
        ("object_add_lantern_post", {"name": "GasLamp_FG_R", "height": 3.4, "baseRadius": 0.16, "armReach": 0.42, "translation": [3.8, 0.0, 4.6], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "GaslampWroughtIron", "glassMaterial": "GasLampFlameGlow"}),
        ("object_add_lantern_post", {"name": "GasLamp_Mid_R", "height": 3.4, "baseRadius": 0.16, "armReach": 0.42, "translation": [3.8, 0.0, -3.5], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "GaslampWroughtIron", "glassMaterial": "GasLampFlameGlow"}),
        ("object_add_lantern_post", {"name": "GasLamp_FG_L", "height": 3.4, "baseRadius": 0.16, "armReach": 0.42, "translation": [-5.2, 0.0, -1.2], "ironMaterial": "GaslampWroughtIron", "glassMaterial": "GasLampFlameGlow"}),
        # London Blue-Hour Twilight Sky + Golden Gaslight Pools + Volumetric Thames River Fog!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.05, 0.08, 0.14],
            "exposureStops": -0.20,
            "ambientIntensity": 0.20,
            "hdriRotationDegrees": 215.0,
            "hdriBackgroundBlur": 0.12,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "LondonDuskKey", "kind": "directional", "position": [-18.0, 14.0, -24.0], "target": [0.0, 6.0, -8.0], "color": [0.46, 0.64, 1.0], "intensity": 1.65, "castsShadows": True}),
        ("object_add_light", {"name": "TramHeadlampSpot", "kind": "spot", "position": [-1.90, 1.38, 5.65], "target": [-1.90, 0.0, 13.5], "color": [1.0, 0.86, 0.54], "intensity": 90.0, "range": 16.0, "innerConeDegrees": 14.0, "outerConeDegrees": 36.0, "castsShadows": True}),
        ("object_add_light", {"name": "GasLampGlow_1", "kind": "point", "position": [3.8, 3.15, 4.6], "color": [1.0, 0.72, 0.30], "intensity": 28.0, "range": 12.0, "castsShadows": False}),
        ("object_add_light", {"name": "GasLampGlow_2", "kind": "point", "position": [3.8, 3.15, -3.5], "color": [1.0, 0.72, 0.30], "intensity": 24.0, "range": 12.0, "castsShadows": False}),
        ("object_add_light", {"name": "ClockDialGlow", "kind": "point", "position": [2.2, 13.5, -11.5], "color": [1.0, 0.84, 0.48], "intensity": 55.0, "range": 18.0, "castsShadows": False}),
        # V5.1 Kodak 2383 Cinema Grade + Silky Anamorphic Gaslamp Flares + London Twilight Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.14, "anamorphicGlare": 0.46, "chromaticAberration": 0.12, "vignetteIntensity": 0.28}),
        ("configure_atmosphere", {
            "fogDensity": 0.015,
            "fogColor": [0.16, 0.22, 0.32],
            "fogHeightFalloff": 0.07,
            "fogBaseHeight": 1.5,
            "fogStartDistance": 8.5,
            "fogMaxOpacity": 0.70
        }),
        ("object_add_camera", {"name": "LondonHeroCam", "position": [3.1, 2.55, 13.6], "target": [0.4, 8.6, -13.0], "focalLengthMM": 22.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "LondonHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 12.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("VictorianClocktowerFog", calls)


def build_cosmic_biplane_odyssey():
    macpoly_path = os.path.join(EXAMPLES, "CosmicBiplaneOdyssey.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CosmicBiplaneOdyssey.usdz")
    png_path = os.path.join(EXAMPLES, "CosmicBiplaneOdyssey.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "CosmicBiplaneOdyssey"}),
        # V5.6 36th Flagship Showcase! Aerobatic Crimson Biplane banking over a Starlight Mirror Sea & Art-Nouveau Tiffany Beacon beneath MacPoly's Hubble Cosmic Nebula HDRI Dome!
        ("material_create", {"name": "StarlightMirrorSea", "baseColor": [0.010, 0.015, 0.032, 1.0], "metallic": 0.14, "roughness": 0.018, "clearcoat": 1.0, "clearcoatRoughness": 0.01, "surfacePattern": "waterRipples", "patternScale": 0.48}),
        ("material_create", {"name": "CrimsonEnamelWing", "baseColor": [0.76, 0.05, 0.09, 1.0], "metallic": 0.30, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.02}),
        ("material_create", {"name": "PolishedRadialAlum", "baseColor": [0.88, 0.90, 0.94, 1.0], "metallic": 0.98, "roughness": 0.12, "surfacePattern": "brushedMetal", "patternScale": 3.2}),
        ("material_create", {"name": "NavBeaconAmber", "baseColor": [1.0, 0.88, 0.50, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [22.0, 14.0, 4.5]}),
        ("material_create", {"name": "AntiqueBronzeBase", "baseColor": [0.22, 0.16, 0.10, 1.0], "metallic": 0.92, "roughness": 0.28, "surfacePattern": "hammeredMetal", "patternScale": 3.6}),
        ("material_create", {"name": "TiffanyJewelShade", "baseColor": [0.86, 0.56, 0.88, 1.0], "metallic": 0.06, "roughness": 0.08, "clearcoat": 1.0, "subsurface": 0.36, "subsurfaceColor": [1.0, 0.72, 0.42], "surfacePattern": "stainedGlass", "patternScale": 1.85}),
        ("material_create", {"name": "ObsidianSkyIsland", "baseColor": [0.09, 0.10, 0.14, 1.0], "metallic": 0.08, "roughness": 0.72, "surfacePattern": "marble", "patternScale": 0.42}),
        ("material_create", {"name": "SanctuaryMarble", "baseColor": [0.80, 0.78, 0.84, 1.0], "metallic": 0.0, "roughness": 0.18, "clearcoat": 0.65, "surfacePattern": "marble", "patternScale": 1.4}),
        # Shimmering Starlight Mirror Cloud-Sea reflecting the Hubble Cosmic Nebula!
        ("object_add_primitive", {"kind": "plane", "name": "StarlightSea", "size": 180.0, "translation": [0.0, 0.0, -20.0], "material": "StarlightMirrorSea"}),
        # Astral Basalt Promontory Island on Right holding the Giant Art-Nouveau Tiffany Lantern Beacon!
        ("object_add_cliff_island", {"name": "AstralPromontory", "radius": 8.5, "height": 3.4, "plateauRadius": 3.2, "seed": 709, "segments": 36, "translation": [5.8, -0.2, -7.2], "material": "ObsidianSkyIsland"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "BeaconPlinth", "radius": 1.85, "height": 0.36, "segments": 32, "translation": [5.4, 3.36, -6.8], "material": "SanctuaryMarble"}),
        # V5.6 HERO 2: Monumental Art-Nouveau Tiffany Stained-Glass Lantern Beacon atop the island!
        ("object_add_tiffany_lamp", {"name": "TiffanySkyBeacon", "height": 3.4, "shadeRadius": 1.32, "translation": [5.4, 3.54, -6.8], "bronzeMaterial": "AntiqueBronzeBase", "shadeMaterial": "TiffanyJewelShade", "bulbMaterial": "NavBeaconAmber"}),
        # Distant twin basalt sea stacks framing the horizon beneath the Milky Way Nebula
        ("object_add_cliff_island", {"name": "HorizonSpire_L", "radius": 9.0, "height": 7.5, "plateauRadius": 1.2, "seed": 419, "segments": 32, "translation": [-14.5, -0.4, -26.0], "material": "ObsidianSkyIsland"}),
        ("object_add_cliff_island", {"name": "HorizonSpire_R", "radius": 10.5, "height": 8.2, "plateauRadius": 1.5, "seed": 521, "segments": 32, "translation": [17.5, -0.4, -30.0], "material": "ObsidianSkyIsland"}),
        # V5.6 HERO 1: Crimson & Brushed-Aluminum 1920s Aerobatic Biplane banking majestically through the cosmic dusk!
        ("object_add_biplane", {"name": "CrimsonNebulaBiplane", "wingSpan": 7.6, "length": 6.0, "translation": [-1.85, 3.65, -2.4], "rotationDegrees": [-9.0, 52.0, -18.0], "bodyMaterial": "CrimsonEnamelWing", "metalMaterial": "PolishedRadialAlum", "lightMaterial": "NavBeaconAmber"}),
        # V5.6 Hubble Cosmic Nebula & Milky Way HDRI Sky Dome + Warm Tiffany Beacon Glow + Rim Sunlight!
        ("environment_set", {
            "preset": "cosmicNebula",
            "backgroundColor": [0.004, 0.005, 0.014],
            "exposureStops": -0.38,
            "ambientIntensity": 0.18,
            "hdriRotationDegrees": 110.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "NebulaKeyLight", "kind": "directional", "position": [14.0, 12.0, 12.0], "target": [-1.5, 4.0, -3.0], "color": [1.0, 0.84, 0.72], "intensity": 2.6, "castsShadows": True}),
        ("object_add_light", {"name": "SapphireRimLight", "kind": "directional", "position": [-16.0, 8.0, -18.0], "target": [-1.5, 4.0, -2.5], "color": [0.36, 0.68, 1.0], "intensity": 1.8, "castsShadows": False}),
        ("object_add_light", {"name": "TiffanyBeaconCoreLight", "kind": "point", "position": [5.4, 5.65, -6.8], "color": [1.0, 0.76, 0.34], "intensity": 16.0, "range": 14.0, "castsShadows": True}),
        ("object_add_light", {"name": "TiffanyShadeFill", "kind": "point", "position": [4.0, 6.2, -4.4], "color": [1.0, 0.88, 0.72], "intensity": 11.0, "range": 10.0, "castsShadows": False}),
        # AgX Cinema + Kodak 2383 + Silky Panavision Anamorphic Flares!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.10, "anamorphicGlare": 0.56, "chromaticAberration": 0.14, "vignetteIntensity": 0.22}),
        ("object_add_camera", {"name": "CosmicOdysseyCam", "position": [1.4, 3.2, 8.6], "target": [0.8, 4.4, -4.5], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CosmicOdysseyCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 11.2, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CosmicBiplaneOdyssey", calls)


def build_celestial_harp_observatory():
    macpoly_path = os.path.join(EXAMPLES, "CelestialHarpObservatory.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CelestialHarpObservatory.usdz")
    png_path = os.path.join(EXAMPLES, "CelestialHarpObservatory.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "CelestialHarpObservatory"}),
        # V5.7 37th Flagship Showcase celebrating 150 NATIVE MCP TOOLS! Gilded Concert Grand Harp + Copper Observatory Dome + Tiffany Stained-Glass Lamp + Hubble Cosmic Nebula!
        ("material_create", {"name": "TerraceCarraraMarble", "baseColor": [0.86, 0.84, 0.82, 1.0], "metallic": 0.0, "roughness": 0.10, "clearcoat": 0.90, "clearcoatRoughness": 0.04, "surfacePattern": "marble", "patternScale": 0.85}),
        ("material_create", {"name": "InlaidOakHerringbone", "baseColor": [0.38, 0.22, 0.10, 1.0], "metallic": 0.0, "roughness": 0.18, "clearcoat": 0.85, "clearcoatRoughness": 0.05, "surfacePattern": "herringbone", "patternScale": 2.2}),
        ("material_create", {"name": "GildedHarpGold", "baseColor": [0.98, 0.78, 0.30, 1.0], "metallic": 0.98, "roughness": 0.13, "surfacePattern": "hammeredMetal", "patternScale": 4.5}),
        ("material_create", {"name": "ConcertSpruceWood", "baseColor": [0.58, 0.34, 0.14, 1.0], "metallic": 0.0, "roughness": 0.20, "clearcoat": 0.85, "surfacePattern": "woodGrain", "patternScale": 3.2}),
        ("material_create", {"name": "HarpGoldStrings", "baseColor": [1.0, 0.88, 0.48, 1.0], "metallic": 0.99, "roughness": 0.06}),
        ("material_create", {"name": "ObservatoryLimestone", "baseColor": [0.64, 0.60, 0.54, 1.0], "metallic": 0.0, "roughness": 0.68, "surfacePattern": "brick", "patternScale": 0.85}),
        ("material_create", {"name": "ScaledCopperDome", "baseColor": [0.22, 0.54, 0.46, 1.0], "metallic": 0.72, "roughness": 0.24, "clearcoat": 0.55, "iridescence": 0.25, "surfacePattern": "scales", "patternScale": 1.35}),
        ("material_create", {"name": "BrassTelescopeTube", "baseColor": [0.92, 0.70, 0.24, 1.0], "metallic": 0.97, "roughness": 0.14, "surfacePattern": "brushedMetal", "patternScale": 2.6}),
        ("material_create", {"name": "TiffanyShadeGlass", "baseColor": [0.78, 0.44, 0.82, 1.0], "metallic": 0.04, "roughness": 0.10, "clearcoat": 1.0, "subsurface": 0.24, "subsurfaceColor": [0.95, 0.58, 0.26], "surfacePattern": "stainedGlass", "patternScale": 4.2}),
        ("material_create", {"name": "AntiqueLampBronze", "baseColor": [0.18, 0.12, 0.07, 1.0], "metallic": 0.92, "roughness": 0.28}),
        ("material_create", {"name": "WarmBulbFlame", "baseColor": [1.0, 0.86, 0.50, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [5.5, 3.4, 1.1]}),
        ("material_create", {"name": "StarlightMountainPool", "baseColor": [0.008, 0.012, 0.026, 1.0], "metallic": 0.14, "roughness": 0.018, "clearcoat": 1.0, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        # Stargazing Marble Terrace overlooking Rippled Starlight Mountain Lake!
        ("object_add_primitive", {"kind": "plane", "name": "MountainStarlightLake", "size": 160.0, "translation": [0.0, -0.45, -25.0], "material": "StarlightMountainPool"}),
        ("object_add_primitive", {"kind": "cube", "name": "MarbleTerraceDeck", "size": 1.0, "translation": [0.0, -0.20, 0.5], "scale": [11.5, 0.40, 8.0], "material": "TerraceCarraraMarble"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "HarpOakStagePlinth", "radius": 1.08, "height": 0.12, "segments": 36, "translation": [-0.95, 0.06, 0.35], "material": "InlaidOakHerringbone"}),
        # Classical Fluted Marble Columns framing the Celestial Terrace
        ("object_add_fluted_column", {"name": "TerraceCol_L", "radius": 0.24, "height": 4.4, "flutes": 18, "translation": [-4.4, 0.0, -2.6], "material": "TerraceCarraraMarble"}),
        ("object_add_fluted_column", {"name": "TerraceCol_R", "radius": 0.24, "height": 4.4, "flutes": 18, "translation": [4.4, 0.0, -2.6], "material": "TerraceCarraraMarble"}),
        # V5.7 HERO 1: Gilded Lyon & Healy Concert Grand Harp with 24 gleaming gold strings on oak herringbone plinth!
        ("object_add_concert_harp", {"name": "CelestialConcertHarp", "height": 2.05, "width": 1.08, "translation": [-0.95, 0.12, 0.35], "rotationDegrees": [0.0, 58.0, 0.0], "frameMaterial": "GildedHarpGold", "soundboardMaterial": "ConcertSpruceWood", "stringMaterial": "HarpGoldStrings"}),
        # Companion Art-Nouveau Tiffany Stained-Glass Table Lamp on a Marble Pedestal beside the Harp!
        ("object_add_primitive", {"kind": "cylinder", "name": "LampPedestal", "radius": 0.34, "height": 0.88, "segments": 28, "translation": [-2.55, 0.44, 0.55], "material": "TerraceCarraraMarble"}),
        ("object_add_tiffany_lamp", {"name": "TerraceTiffanyLamp", "height": 0.84, "shadeRadius": 0.34, "translation": [-2.55, 0.88, 0.55], "bronzeMaterial": "AntiqueLampBronze", "shadeMaterial": "TiffanyShadeGlass", "bulbMaterial": "WarmBulbFlame"}),
        # V5.7 HERO 2: Grand Astronomical Observatory Rotunda & Split-Slit Copper Dome with Brass Telescope aimed at the Milky Way!
        ("object_add_observatory_dome", {"name": "CelestialObservatory", "radius": 3.0, "height": 6.0, "translation": [3.0, -0.35, -12.4], "rotationDegrees": [0.0, -52.0, 0.0], "masonryMaterial": "ObservatoryLimestone", "domeMaterial": "ScaledCopperDome", "telescopeMaterial": "BrassTelescopeTube"}),
        # Hubble Cosmic Nebula Sky Dome + Warm Stage Key + Tiffany Lamp Glow + Sapphire Rim!
        ("environment_set", {
            "preset": "cosmicNebula",
            "backgroundColor": [0.003, 0.004, 0.012],
            "exposureStops": -0.78,
            "ambientIntensity": 0.10,
            "hdriRotationDegrees": 105.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "WarmConcertKey", "kind": "area", "position": [-3.4, 3.2, 4.4], "target": [-1.0, 1.0, 0.3], "color": [1.0, 0.82, 0.56], "intensity": 18.0, "areaWidth": 2.0, "areaHeight": 1.8, "castsShadows": True}),
        ("object_add_light", {"name": "ObservatoryStarRim", "kind": "directional", "position": [12.0, 10.0, 8.0], "target": [1.0, 2.5, -6.0], "color": [0.54, 0.74, 1.0], "intensity": 1.9, "castsShadows": True}),
        ("object_add_light", {"name": "TiffanyWarmGlow", "kind": "point", "position": [-2.55, 1.40, 0.55], "color": [1.0, 0.70, 0.28], "intensity": 4.2, "range": 5.5, "castsShadows": False}),
        ("object_add_light", {"name": "ObservatoryWarmUpLight", "kind": "point", "position": [0.8, 2.6, -8.8], "color": [1.0, 0.74, 0.36], "intensity": 34.0, "range": 16.0, "castsShadows": False}),
        # V5.1 Kodak 2383 + AgX Cinema + Silky Panavision Anamorphic Flares!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.12, "anamorphicGlare": 0.50, "chromaticAberration": 0.12, "vignetteIntensity": 0.26}),
        ("object_add_camera", {"name": "CelestialHeroCam", "position": [-0.35, 1.68, 5.45], "target": [0.30, 2.20, -4.5], "focalLengthMM": 22.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CelestialHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.0, "focusDistance": 5.1, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CelestialHarpObservatory", calls)


def build_arctic_airship_galleon():
    macpoly_path = os.path.join(EXAMPLES, "ArcticAirshipGalleon.macpoly")
    usdz_path = os.path.join(EXAMPLES, "ArcticAirshipGalleon.usdz")
    png_path = os.path.join(EXAMPLES, "ArcticAirshipGalleon.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "ArcticAirshipGalleon"}),
        # V5.8 38th Flagship Showcase! 1024x512 Crisp Aurora Borealis + 8-Bit 3D Metal Shaders #16 (goldFiligree) & #17 (crackedIce) + Steampunk Airship & Renaissance Treasure Galleon!
        ("material_create", {"name": "ArcticRippledSea", "baseColor": [0.008, 0.018, 0.032, 1.0], "metallic": 0.14, "roughness": 0.022, "clearcoat": 1.0, "clearcoatRoughness": 0.012, "surfacePattern": "waterRipples", "patternScale": 0.42}),
        ("material_create", {"name": "GlacialCrackedIce", "baseColor": [0.36, 0.78, 0.96, 1.0], "metallic": 0.0, "roughness": 0.12, "clearcoat": 1.0, "clearcoatRoughness": 0.04, "iridescence": 0.22, "subsurface": 0.44, "subsurfaceColor": [0.14, 0.76, 0.98], "surfacePattern": "crackedIce", "patternScale": 0.58}),
        ("material_create", {"name": "CrimsonGoldFiligree", "baseColor": [0.46, 0.04, 0.07, 1.0], "metallic": 0.56, "roughness": 0.22, "clearcoat": 0.90, "clearcoatRoughness": 0.05, "surfacePattern": "goldFiligree", "patternScale": 0.42}),
        ("material_create", {"name": "BurnishedAirshipBrass", "baseColor": [0.95, 0.72, 0.26, 1.0], "metallic": 0.98, "roughness": 0.15, "surfacePattern": "hammeredMetal", "patternScale": 2.4}),
        ("material_create", {"name": "EdisonCabinGlow", "baseColor": [1.0, 0.88, 0.52, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [16.0, 10.5, 3.2]}),
        ("material_create", {"name": "GalleonDarkOak", "baseColor": [0.22, 0.11, 0.05, 1.0], "metallic": 0.0, "roughness": 0.34, "clearcoat": 0.35, "surfacePattern": "woodGrain", "patternScale": 1.3}),
        ("material_create", {"name": "BacklitCanvasSails", "baseColor": [0.94, 0.88, 0.74, 1.0], "metallic": 0.0, "roughness": 0.64, "subsurface": 0.38, "subsurfaceColor": [1.0, 0.80, 0.48]}),
        ("material_create", {"name": "GalleonGiltGold", "baseColor": [1.0, 0.78, 0.28, 1.0], "metallic": 0.98, "roughness": 0.14, "emissive": [0.45, 0.26, 0.05]}),
        # Mirror-Rippled Polar Sea reflecting Aurora Borealis & Golden Airship/Galleon Lanterns!
        ("object_add_primitive", {"kind": "plane", "name": "ArcticFjordSea", "size": 240.0, "translation": [0.0, 0.0, -25.0], "material": "ArcticRippledSea"}),
        # Sculpted Fractured Glacial Icebergs showcasing V5.8 #17 `crackedIce` 3D Voronoi Shader + Cyan SSS!
        ("object_add_cliff_island", {"name": "GlacierBerg_L", "radius": 6.2, "height": 4.8, "plateauRadius": 0.25, "seed": 809, "segments": 32, "translation": [-9.6, -0.35, -8.5], "material": "GlacialCrackedIce"}),
        ("object_add_cliff_island", {"name": "GlacierBerg_R", "radius": 7.2, "height": 5.6, "plateauRadius": 0.28, "seed": 911, "segments": 32, "translation": [11.8, -0.35, -14.2], "material": "GlacialCrackedIce"}),
        ("object_add_cliff_island", {"name": "GlacierFloe_FG", "radius": 3.0, "height": 0.85, "plateauRadius": 1.2, "seed": 317, "segments": 24, "translation": [-5.4, -0.22, 2.4], "material": "GlacialCrackedIce"}),
        # V5.8 HERO 1: Baroque `goldFiligree` Victorian Steampunk Dirigible Airship hovering across the Aurora sky!
        ("object_add_airship", {"name": "RoyalAetherAirship", "length": 10.8, "radius": 2.05, "translation": [-3.8, 6.4, -6.8], "rotationDegrees": [-4.0, 56.0, -4.0], "envelopeMaterial": "CrimsonGoldFiligree", "brassMaterial": "BurnishedAirshipBrass", "glowMaterial": "EdisonCabinGlow"}),
        # V5.8 HERO 2: 3-Masted Renaissance Treasure Galleon sailing through the glacial passage!
        ("object_add_galleon", {"name": "PolarTreasureGalleon", "length": 10.6, "width": 3.1, "height": 8.4, "translation": [2.7, -0.08, -3.4], "rotationDegrees": [0.0, -58.0, 0.0], "hullMaterial": "GalleonDarkOak", "sailMaterial": "BacklitCanvasSails", "goldMaterial": "GalleonGiltGold"}),
        # V5.8 Upgraded 1024x512 Ultra-Crisp Aurora Borealis & Gaussian Pinpoint Starfield Sky Dome!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.004, 0.010, 0.024],
            "exposureStops": -0.25,
            "ambientIntensity": 0.16,
            "hdriRotationDegrees": 155.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        # Crisp Emerald Aurora Rim + Warm Golden Cabin Key + Iceberg Cyan Uplight!
        ("object_add_light", {"name": "AuroraEmeraldKey", "kind": "directional", "position": [-12.0, 14.0, -18.0], "target": [0.5, 4.0, -4.5], "color": [0.22, 0.96, 0.68], "intensity": 2.2, "castsShadows": True}),
        ("object_add_light", {"name": "WarmMoonFrontFill", "kind": "directional", "position": [14.0, 10.0, 16.0], "target": [0.0, 4.5, -5.0], "color": [0.95, 0.86, 0.72], "intensity": 1.65, "castsShadows": True}),
        ("object_add_light", {"name": "AirshipCabinGlowLight", "kind": "point", "position": [-2.6, 5.9, -4.5], "color": [1.0, 0.72, 0.28], "intensity": 38.0, "range": 14.0, "castsShadows": False}),
        ("object_add_light", {"name": "GalleonLanternGlow", "kind": "point", "position": [5.4, 3.2, -1.6], "color": [1.0, 0.74, 0.30], "intensity": 34.0, "range": 12.0, "castsShadows": False}),
        ("object_add_light", {"name": "GlacierSubsurfaceGlow", "kind": "point", "position": [-6.5, 1.5, -4.5], "color": [0.18, 0.76, 1.0], "intensity": 22.0, "range": 14.0, "castsShadows": False}),
        # AgX Cinema + Kodak 2383 + Silky Anamorphic Flares + Crisp Arctic Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.10, "anamorphicGlare": 0.52, "chromaticAberration": 0.12, "vignetteIntensity": 0.24}),
        ("configure_atmosphere", {
            "fogDensity": 0.008,
            "fogColor": [0.06, 0.16, 0.24],
            "fogHeightFalloff": 0.12,
            "fogBaseHeight": 1.2,
            "fogStartDistance": 12.0,
            "fogMaxOpacity": 0.55
        }),
        ("object_add_camera", {"name": "ArcticFleetCam", "position": [-0.6, 3.2, 11.4], "target": [0.1, 4.4, -5.0], "focalLengthMM": 24.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ArcticFleetCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.5, "focusDistance": 15.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("ArcticAirshipGalleon", calls)


def build_notre_dame_pipe_organ():
    macpoly_path = os.path.join(EXAMPLES, "NotreDamePipeOrgan.macpoly")
    usdz_path = os.path.join(EXAMPLES, "NotreDamePipeOrgan.usdz")
    png_path = os.path.join(EXAMPLES, "NotreDamePipeOrgan.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "NotreDamePipeOrgan"}),
        # V5.9 39th Flagship Showcase! Real Hardware Path-Traced Colored Stained-Glass Caustic Sunlight Projection + Grand Cathedral Pipe Organ + Gothic Tracery Rose Window + Cashmere Knit & Cobblestone!
        ("material_create", {"name": "NaveCarraraMarble", "baseColor": [0.84, 0.82, 0.78, 1.0], "metallic": 0.0, "roughness": 0.14, "clearcoat": 0.85, "clearcoatRoughness": 0.05, "surfacePattern": "marble", "patternScale": 0.75}),
        ("material_create", {"name": "ThresholdCobblestone", "baseColor": [0.46, 0.43, 0.39, 1.0], "metallic": 0.02, "roughness": 0.44, "clearcoat": 0.25, "surfacePattern": "cobblestone", "patternScale": 1.35}),
        ("material_create", {"name": "GothicLimestoneAshlar", "baseColor": [0.58, 0.54, 0.48, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "brick", "patternScale": 0.75}),
        ("material_create", {"name": "OrganFiligreeOak", "baseColor": [0.15, 0.06, 0.03, 1.0], "metallic": 0.35, "roughness": 0.30, "clearcoat": 0.65, "surfacePattern": "goldFiligree", "patternScale": 0.45}),
        ("material_create", {"name": "BrushedTinOrganPipes", "baseColor": [0.88, 0.90, 0.94, 1.0], "metallic": 0.98, "roughness": 0.12, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "GildedIvoryKeys", "baseColor": [0.98, 0.80, 0.34, 1.0], "metallic": 0.92, "roughness": 0.16}),
        ("material_create", {"name": "CausticRoseGlass", "baseColor": [0.94, 0.56, 0.96, 1.0], "metallic": 0.0, "roughness": 0.025, "clearcoat": 1.0, "transmission": 0.96, "ior": 1.52, "surfacePattern": "stainedGlass", "patternScale": 1.05}),
        ("material_create", {"name": "SanctuaryCashmereRunner", "baseColor": [0.58, 0.06, 0.10, 1.0], "metallic": 0.0, "roughness": 0.84, "sheenColor": [0.95, 0.55, 0.58], "sheenRoughness": 0.65, "surfacePattern": "knittedFabric", "patternScale": 2.2}),
        ("material_create", {"name": "CathedralBeeswax", "baseColor": [0.96, 0.82, 0.48, 1.0], "metallic": 0.0, "roughness": 0.34, "subsurface": 0.88, "subsurfaceColor": [1.0, 0.48, 0.10]}),
        ("material_create", {"name": "CandleFlameGlow", "baseColor": [1.0, 0.92, 0.62, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [20.0, 12.5, 3.5]}),
        # Polished Carrara Marble Nave Floor + Cobblestone Foreground Threshold + Crimson Cashmere Knitted Sanctuary Carpet!
        ("object_add_primitive", {"kind": "plane", "name": "CathedralMarbleNave", "size": 24.0, "translation": [0.0, 0.0, -2.0], "material": "NaveCarraraMarble"}),
        ("object_add_primitive", {"kind": "cube", "name": "CobbleEntryStrip", "size": 1.0, "translation": [0.0, 0.012, 4.0], "scale": [11.0, 0.025, 2.8], "material": "ThresholdCobblestone"}),
        ("object_add_primitive", {"kind": "cube", "name": "CrimsonKnitRunner", "size": 1.0, "translation": [1.0, 0.018, 0.2], "scale": [1.9, 0.035, 6.8], "material": "SanctuaryCashmereRunner"}),
        # Cathedral Stone Walls framing the sunlit West Clerestory Rose Window aperture on the left (X = -3.8) so ALL sunlight passes through the Rose Window!
        ("object_add_primitive", {"kind": "cube", "name": "ApseBackWall", "size": 1.0, "translation": [0.8, 5.5, -5.8], "scale": [12.5, 11.0, 0.6], "material": "GothicLimestoneAshlar"}),
        ("object_add_primitive", {"kind": "cube", "name": "RightNaveWall", "size": 1.0, "translation": [5.6, 5.5, 0.0], "scale": [0.6, 11.0, 14.0], "material": "GothicLimestoneAshlar"}),
        ("object_add_primitive", {"kind": "cube", "name": "CathedralVaultCeiling", "size": 1.0, "translation": [0.8, 10.6, 0.0], "scale": [12.5, 0.6, 15.0], "material": "GothicLimestoneAshlar"}),
        # Left Clerestory Wall panels framing the circular Rose Window opening cleanly with zero corner leaks!
        ("object_add_primitive", {"kind": "cube", "name": "LeftWallDado", "size": 1.0, "translation": [-3.8, 1.05, 0.0], "scale": [0.55, 2.10, 14.0], "material": "GothicLimestoneAshlar"}),
        ("object_add_primitive", {"kind": "cube", "name": "LeftWallLintel", "size": 1.0, "translation": [-3.8, 8.45, 0.0], "scale": [0.55, 4.7, 14.0], "material": "GothicLimestoneAshlar"}),
        ("object_add_primitive", {"kind": "cube", "name": "LeftWallPierBack", "size": 1.0, "translation": [-3.8, 4.1, -4.15], "scale": [0.55, 5.2, 3.8], "material": "GothicLimestoneAshlar"}),
        ("object_add_primitive", {"kind": "cube", "name": "LeftWallPierFront", "size": 1.0, "translation": [-3.8, 4.1, 3.55], "scale": [0.55, 5.2, 3.8], "material": "GothicLimestoneAshlar"}),
        # V5.9 HERO 1: Monumental Sunlit Gothic Tracery Rose Window mounted in the left clerestory casting REAL V5.9 Colored Stained-Glass Caustics across the marble floor!
        ("object_add_rose_window", {"name": "SunlitRoseWindow", "radius": 2.42, "depth": 0.56, "translation": [-3.76, 1.62, -0.35], "rotationDegrees": [0.0, 90.0, 0.0], "stoneMaterial": "GothicLimestoneAshlar", "goldTrimMaterial": "GildedIvoryKeys", "glassMaterial": "CausticRoseGlass"}),
        # V5.9 HERO 2: Soaring Notre-Dame Grand Cathedral Pipe Organ with 35 gleaming brushed-tin pipes & Baroque `goldFiligree` oak casework!
        ("object_add_pipe_organ", {"name": "NotreDameGrandOrgan", "width": 5.6, "height": 7.2, "depth": 2.1, "translation": [1.0, 0.0, -4.4], "caseMaterial": "OrganFiligreeOak", "pipeMaterial": "BrushedTinOrganPipes", "keysMaterial": "GildedIvoryKeys"}),
        # Classical Fluted Columns & Glowing SSS Beeswax Cathedral Pillar Candles flanking the sanctuary!
        ("object_add_fluted_column", {"name": "SanctuaryCol_L", "radius": 0.30, "height": 9.8, "flutes": 18, "translation": [-2.6, 0.0, -4.5], "material": "GothicLimestoneAshlar"}),
        ("object_add_fluted_column", {"name": "SanctuaryCol_R", "radius": 0.30, "height": 9.8, "flutes": 18, "translation": [4.5, 0.0, -4.5], "material": "GothicLimestoneAshlar"}),
        ("object_add_pillar_candle", {"name": "AltarCandle_L", "radius": 0.14, "height": 0.72, "translation": [-0.95, 0.0, -2.5], "waxMaterial": "CathedralBeeswax", "flameMaterial": "CandleFlameGlow"}),
        ("object_add_pillar_candle", {"name": "AltarCandle_R", "radius": 0.14, "height": 0.72, "translation": [2.95, 0.0, -2.5], "waxMaterial": "CathedralBeeswax", "flameMaterial": "CandleFlameGlow"}),
        # Low Ambient Cathedral Interior + BLAZING Steep Afternoon Sunbeam streaming through the Left Rose Window -> Full Circular Rainbow Stained-Glass Caustic Projection dead-center on Nave Floor!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.02, 0.02, 0.03],
            "exposureStops": -0.30,
            "ambientIntensity": 0.05,
            "hdriRotationDegrees": 180.0,
            "hdriBackgroundBlur": 0.2,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "CathedralRoseSunbeam", "kind": "directional", "position": [-9.6, 10.6, 0.4], "target": [0.4, 0.0, -0.5], "color": [1.0, 0.95, 0.86], "intensity": 16.0, "castsShadows": True}),
        ("object_add_light", {"name": "OrganPipeGalleryFill", "kind": "area", "position": [1.0, 6.2, 2.0], "target": [1.0, 4.4, -4.2], "color": [1.0, 0.86, 0.66], "intensity": 6.5, "areaWidth": 3.2, "areaHeight": 1.6, "castsShadows": False}),
        ("object_add_light", {"name": "CandleWarm_L", "kind": "point", "position": [-0.95, 0.88, -2.5], "color": [1.0, 0.70, 0.28], "intensity": 5.5, "range": 6.0, "castsShadows": False}),
        ("object_add_light", {"name": "CandleWarm_R", "kind": "point", "position": [2.95, 0.88, -2.5], "color": [1.0, 0.70, 0.28], "intensity": 5.5, "range": 6.0, "castsShadows": False}),
        # Kodak 2383 Cinema Grade + AgX + Silky Panavision Anamorphic Glare + Soft Cathedral Incense Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.10, "anamorphicGlare": 0.44, "chromaticAberration": 0.10, "vignetteIntensity": 0.28}),
        ("configure_atmosphere", {
            "fogDensity": 0.010,
            "fogColor": [0.16, 0.12, 0.10],
            "fogHeightFalloff": 0.18,
            "fogBaseHeight": 2.0,
            "fogStartDistance": 5.0,
            "fogMaxOpacity": 0.30
        }),
        ("object_add_camera", {"name": "CathedralHeroCam", "position": [1.75, 2.55, 6.15], "target": [-0.25, 2.55, -3.0], "focalLengthMM": 21.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CathedralHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.5, "focusDistance": 8.4, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("NotreDamePipeOrgan", calls)


def build_alhambra_zellige_courtyard():
    macpoly_path = os.path.join(EXAMPLES, "AlhambraZelligeCourtyard.macpoly")
    usdz_path = os.path.join(EXAMPLES, "AlhambraZelligeCourtyard.usdz")
    png_path = os.path.join(EXAMPLES, "AlhambraZelligeCourtyard.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "AlhambraZelligeCourtyard"}),
        # V6.0 40TH FLAGSHIP SHOWCASE MILESTONE! (160 Native MCP Tools · 20 Built-In 3D Metal Shaders · 8 Film Look LUTs · 6-Point Starburst Diffraction!)
        ("material_create", {"name": "AlhambraZelligeTile", "baseColor": [0.08, 0.48, 0.58, 1.0], "metallic": 0.08, "roughness": 0.10, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "iridescence": 0.24, "surfacePattern": "moroccanZellige", "patternScale": 0.78}),
        ("material_create", {"name": "CourtyardTurquoisePool", "baseColor": [0.02, 0.14, 0.18, 1.0], "metallic": 0.12, "roughness": 0.018, "clearcoat": 1.0, "clearcoatRoughness": 0.01, "surfacePattern": "waterRipples", "patternScale": 0.65}),
        ("material_create", {"name": "AlhambraSandstone", "baseColor": [0.76, 0.60, 0.42, 1.0], "metallic": 0.0, "roughness": 0.62, "surfacePattern": "brick", "patternScale": 0.85}),
        ("material_create", {"name": "PavilionCarraraStone", "baseColor": [0.88, 0.85, 0.80, 1.0], "metallic": 0.0, "roughness": 0.16, "clearcoat": 0.72, "surfacePattern": "marble", "patternScale": 1.1}),
        ("material_create", {"name": "PavilionGildedBronze", "baseColor": [0.92, 0.70, 0.28, 1.0], "metallic": 0.96, "roughness": 0.16, "surfacePattern": "hammeredMetal", "patternScale": 3.2}),
        ("material_create", {"name": "VerdigrisCupolaRoof", "baseColor": [0.16, 0.56, 0.48, 1.0], "metallic": 0.74, "roughness": 0.22, "clearcoat": 0.65, "iridescence": 0.30, "surfacePattern": "scales", "patternScale": 1.5}),
        ("material_create", {"name": "BridgeWarmTeak", "baseColor": [0.36, 0.19, 0.08, 1.0], "metallic": 0.0, "roughness": 0.30, "clearcoat": 0.40, "surfacePattern": "woodGrain", "patternScale": 1.8}),
        ("material_create", {"name": "ImperialVermilionLacquer", "baseColor": [0.68, 0.06, 0.05, 1.0], "metallic": 0.12, "roughness": 0.14, "clearcoat": 1.0, "clearcoatRoughness": 0.025}),
        ("material_create", {"name": "GiboshiPureGold", "baseColor": [1.0, 0.80, 0.28, 1.0], "metallic": 0.99, "roughness": 0.10}),
        ("material_create", {"name": "StarburstLanternCore", "baseColor": [1.0, 0.90, 0.56, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [26.0, 16.0, 4.8]}),
        ("material_create", {"name": "WroughtIronLantern", "baseColor": [0.09, 0.08, 0.07, 1.0], "metallic": 0.88, "roughness": 0.32}),
        ("material_create", {"name": "GardenFoliage", "baseColor": [0.12, 0.34, 0.14, 1.0], "metallic": 0.0, "roughness": 0.58, "subsurface": 0.35, "subsurfaceColor": [0.42, 0.68, 0.18]}),
        # Turquoise Mirror-Rippled Reflecting Courtyard Pool + Raised Moroccan Zellige 8-Point Star Mosaic Courtyard Terraces!
        ("object_add_primitive", {"kind": "plane", "name": "ReflectingPoolWater", "size": 60.0, "translation": [0.0, 0.0, -5.0], "material": "CourtyardTurquoisePool"}),
        ("object_add_primitive", {"kind": "cube", "name": "ZelligeTerrace_FG", "size": 1.0, "translation": [0.0, -0.05, 5.4], "scale": [18.0, 0.32, 4.4], "material": "AlhambraZelligeTile"}),
        ("object_add_primitive", {"kind": "cube", "name": "ZelligeTerrace_L", "size": 1.0, "translation": [-6.6, -0.05, -2.5], "scale": [5.2, 0.32, 16.0], "material": "AlhambraZelligeTile"}),
        ("object_add_primitive", {"kind": "cube", "name": "ZelligeTerrace_R", "size": 1.0, "translation": [6.8, -0.05, -2.5], "scale": [5.4, 0.32, 16.0], "material": "AlhambraZelligeTile"}),
        ("object_add_primitive", {"kind": "cube", "name": "ZelligePavilionIsland", "size": 1.0, "translation": [2.2, -0.04, -3.7], "scale": [6.6, 0.34, 7.8], "material": "AlhambraZelligeTile"}),
        # Warm Alhambra Sandstone Courtyard Garden Wall enclosing the background vista!
        ("object_add_primitive", {"kind": "cube", "name": "CourtyardGardenWall", "size": 1.0, "translation": [0.0, 1.55, -11.6], "scale": [26.0, 3.2, 0.6], "material": "AlhambraSandstone"}),
        # V6.0 HERO 1: Octagonal Belle-Époque / Alhambra Pavilion Gazebo on the Zellige island with blazing suspended starburst lantern!
        ("object_add_gazebo", {"name": "AlhambraRoyalGazebo", "radius": 2.45, "height": 5.0, "translation": [2.2, 0.12, -4.4], "rotationDegrees": [0.0, 12.0, 0.0], "stoneMaterial": "PavilionCarraraStone", "ironMaterial": "PavilionGildedBronze", "roofMaterial": "VerdigrisCupolaRoof"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "GazeboStarburstOrb", "radius": 0.22, "translation": [2.2, 2.52, -4.4], "material": "StarburstLanternCore"}),
        # V6.0 HERO 2: Imperial Moon-Arch Timber Footbridge (Taiko-bashi) gracefully spanning from Left Zellige Terrace onto Pavilion Island!
        ("object_add_pagoda_bridge", {"name": "ImperialMoonBridge", "span": 5.8, "width": 1.85, "archHeight": 1.38, "translation": [-1.95, 0.08, -0.45], "rotationDegrees": [0.0, 18.0, 0.0], "woodMaterial": "BridgeWarmTeak", "lacquerMaterial": "ImperialVermilionLacquer", "goldMaterial": "GiboshiPureGold"}),
        # Alhambra Courtyard Sandstone Colonnade Archways, Glowing Lantern Posts (visible inside frame!) & Blossoming Garden Trees!
        ("object_add_archway", {"name": "AlhambraArch_Back", "width": 4.8, "height": 5.8, "depth": 0.85, "style": "gothic", "translation": [-3.6, 0.12, -9.2], "material": "AlhambraSandstone"}),
        ("object_add_archway", {"name": "AlhambraArch_Right", "width": 4.4, "height": 5.4, "depth": 0.85, "style": "semicircular", "translation": [6.2, 0.12, -8.5], "rotationDegrees": [0.0, -25.0, 0.0], "material": "AlhambraSandstone"}),
        ("object_add_lantern_post", {"name": "CourtyardLantern_L", "height": 2.9, "baseRadius": 0.13, "armReach": 0.34, "translation": [-4.4, 0.11, -3.2], "ironMaterial": "WroughtIronLantern", "glassMaterial": "StarburstLanternCore"}),
        ("object_add_lantern_post", {"name": "CourtyardLantern_R", "height": 2.9, "baseRadius": 0.13, "armReach": 0.34, "translation": [4.6, 0.11, 1.4], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "WroughtIronLantern", "glassMaterial": "StarburstLanternCore"}),
        ("object_add_procedural_tree", {"name": "CourtyardCypress_L", "height": 4.6, "trunkRadius": 0.16, "branchDepth": 2, "seed": 601, "translation": [-6.4, 0.11, -5.4], "barkMaterial": "BridgeWarmTeak", "foliageMaterial": "GardenFoliage"}),
        ("object_add_procedural_tree", {"name": "CourtyardCypress_R", "height": 4.8, "trunkRadius": 0.16, "branchDepth": 2, "seed": 607, "translation": [6.8, 0.11, -2.0], "barkMaterial": "BridgeWarmTeak", "foliageMaterial": "GardenFoliage"}),
        # Warm Andalusian Golden-Hour Sunset Sky + Low Warm Sun + Glowing Pavilion Lanterns + V6.0 `goldenHour` Film LUT & 6-Point Starburst!
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.16, 0.09, 0.06],
            "exposureStops": -0.22,
            "ambientIntensity": 0.22,
            "hdriRotationDegrees": 28.0,
            "hdriBackgroundBlur": 0.05,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AlhambraGoldenSun", "kind": "directional", "position": [-18.0, 9.5, -14.0], "target": [0.5, 1.2, -1.5], "color": [1.0, 0.78, 0.46], "intensity": 3.4, "castsShadows": True}),
        ("object_add_light", {"name": "GazeboLanternPoint", "kind": "point", "position": [2.2, 2.52, -4.4], "color": [1.0, 0.74, 0.32], "intensity": 38.0, "range": 14.0, "castsShadows": True}),
        ("object_add_light", {"name": "LanternPool_L", "kind": "point", "position": [-4.05, 2.65, -3.2], "color": [1.0, 0.72, 0.30], "intensity": 20.0, "range": 10.0, "castsShadows": False}),
        ("object_add_light", {"name": "LanternPool_R", "kind": "point", "position": [4.25, 2.65, 1.4], "color": [1.0, 0.72, 0.30], "intensity": 20.0, "range": 10.0, "castsShadows": False}),
        # V6.0 `goldenHour` Cinema Film Look LUT + AgX + 6-Point Starburst Aperture Diffraction + Panavision Glare!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "goldenHour", "filmGrain": 0.10, "anamorphicGlare": 0.65, "chromaticAberration": 0.12, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.005,
            "fogColor": [0.64, 0.42, 0.28],
            "fogHeightFalloff": 0.12,
            "fogBaseHeight": 1.0,
            "fogStartDistance": 12.0,
            "fogMaxOpacity": 0.32
        }),
        ("object_add_camera", {"name": "AlhambraHeroCam", "position": [0.35, 2.35, 8.2], "target": [0.15, 1.95, -3.6], "focalLengthMM": 23.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "AlhambraHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.5, "focusDistance": 9.8, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("AlhambraZelligeCourtyard", calls)


def build_volcanic_mayan_sanctuary():
    macpoly_path = os.path.join(EXAMPLES, "VolcanicMayanSanctuary.macpoly")
    usdz_path = os.path.join(EXAMPLES, "VolcanicMayanSanctuary.usdz")
    png_path = os.path.join(EXAMPLES, "VolcanicMayanSanctuary.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "VolcanicMayanSanctuary"}),
        # V6.1 41st Flagship Showcase! Self-Illuminated Volcanic Magma Caldera (`obsidianLava` #21) casting REAL ray-traced incandescent firelight up a 7-Tier Chichen Itza Mayan Temple Pyramid (`aztecCarving` #22) beneath the 1024px Cosmic Nebula sky & Moonlight Teal LUT!
        ("material_create", {"name": "VolcanicMagmaFlow", "baseColor": [0.22, 0.20, 0.22, 1.0], "metallic": 0.12, "roughness": 0.68, "surfacePattern": "obsidianLava", "patternScale": 0.34}),
        ("material_create", {"name": "MayanCarvedLimestone", "baseColor": [0.58, 0.52, 0.42, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "aztecCarving", "patternScale": 0.65}),
        ("material_create", {"name": "AztecJadeGoldTrim", "baseColor": [0.74, 0.56, 0.26, 1.0], "metallic": 0.58, "roughness": 0.34, "surfacePattern": "aztecCarving", "patternScale": 0.95}),
        ("material_create", {"name": "SacredAltarFlame", "baseColor": [1.0, 0.88, 0.45, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [28.0, 14.0, 2.8]}),
        ("material_create", {"name": "ObsidianBasaltRock", "baseColor": [0.10, 0.09, 0.11, 1.0], "metallic": 0.12, "roughness": 0.78, "surfacePattern": "hammeredMetal", "patternScale": 0.65}),
        ("material_create", {"name": "CausewayCobbles", "baseColor": [0.32, 0.30, 0.28, 1.0], "metallic": 0.05, "roughness": 0.50, "surfacePattern": "cobblestone", "patternScale": 1.1}),
        ("material_create", {"name": "JungleCanopy", "baseColor": [0.09, 0.28, 0.14, 1.0], "metallic": 0.0, "roughness": 0.62, "subsurface": 0.28, "subsurfaceColor": [0.30, 0.65, 0.22]}),
        ("material_create", {"name": "JungleBark", "baseColor": [0.22, 0.14, 0.08, 1.0], "metallic": 0.0, "roughness": 0.84, "surfacePattern": "woodGrain", "patternScale": 2.0}),
        # Self-Illuminated Volcanic Magma Caldera Floor (zero point lights needed for the glowing fissures — real procedural ray-traced emission!)
        ("object_add_primitive", {"kind": "plane", "name": "VolcanicMagmaCaldera", "size": 160.0, "translation": [0.0, 0.0, -10.0], "material": "VolcanicMagmaFlow"}),
        # Elevated Cobblestone Temple Sanctuary Island & Ceremonial Causeway bridging across the glowing magma fissures!
        ("object_add_primitive", {"kind": "cube", "name": "SanctuaryBasaltPlinth", "size": 1.0, "translation": [0.0, 0.28, -5.5], "scale": [13.2, 0.65, 13.2], "material": "CausewayCobbles"}),
        ("object_add_primitive", {"kind": "cube", "name": "CeremonialCauseway", "size": 1.0, "translation": [0.0, 0.22, 4.8], "scale": [3.2, 0.50, 9.0], "material": "CausewayCobbles"}),
        # V6.1 HERO: Monumental 7-Tier Chichen Itza Mayan Temple Pyramid (`object_add_mayan_pyramid`) with `aztecCarving` relief & blazing sacred summit fire!
        ("object_add_mayan_pyramid", {"name": "ElCastilloSanctuary", "baseWidth": 11.4, "height": 8.0, "tiers": 7, "translation": [0.0, 0.60, -5.5], "rotationDegrees": [0.0, 14.0, 0.0], "stoneMaterial": "MayanCarvedLimestone", "carvingMaterial": "AztecJadeGoldTrim", "fireMaterial": "SacredAltarFlame"}),
        # Flanking Volcanic Obsidian Basalt Crags & Rainforest Silhouette Trees
        ("object_add_cliff_island", {"name": "VolcanicCrag_L", "radius": 8.0, "height": 6.8, "plateauRadius": 0.35, "seed": 401, "segments": 32, "translation": [-13.5, -0.2, -16.5], "material": "ObsidianBasaltRock"}),
        ("object_add_cliff_island", {"name": "VolcanicCrag_R", "radius": 8.5, "height": 7.6, "plateauRadius": 0.30, "seed": 503, "segments": 32, "translation": [14.2, -0.2, -18.0], "material": "ObsidianBasaltRock"}),
        ("object_add_obelisk", {"name": "CausewayMonolith_L", "baseWidth": 0.85, "height": 3.4, "translation": [-2.2, 0.45, 2.2], "stoneMaterial": "MayanCarvedLimestone", "goldMaterial": "AztecJadeGoldTrim"}),
        ("object_add_obelisk", {"name": "CausewayMonolith_R", "baseWidth": 0.85, "height": 3.4, "translation": [2.2, 0.45, 2.2], "stoneMaterial": "MayanCarvedLimestone", "goldMaterial": "AztecJadeGoldTrim"}),
        ("object_add_procedural_tree", {"name": "CalderaTree_L", "height": 4.4, "trunkRadius": 0.16, "branchDepth": 2, "seed": 811, "translation": [-7.4, 0.1, -1.8], "barkMaterial": "JungleBark", "foliageMaterial": "JungleCanopy"}),
        ("object_add_procedural_tree", {"name": "CalderaTree_R", "height": 4.8, "trunkRadius": 0.17, "branchDepth": 2, "seed": 823, "translation": [7.6, 0.1, -1.2], "barkMaterial": "JungleBark", "foliageMaterial": "JungleCanopy"}),
        # 1024px Cosmic Nebula Nocturnal Sky + Silver-Blue Moonlight Rim + Warm Temple Firelight + Volcanic Mist + V6.0 `moonlightTeal` Film LUT!
        ("environment_set", {
            "preset": "cosmicNebula",
            "backgroundColor": [0.004, 0.006, 0.015],
            "exposureStops": -0.45,
            "ambientIntensity": 0.10,
            "hdriRotationDegrees": 95.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "ArcticMoonRim", "kind": "directional", "position": [16.0, 14.0, 10.0], "target": [0.0, 4.0, -5.5], "color": [0.48, 0.78, 1.0], "intensity": 2.2, "castsShadows": True}),
        ("object_add_light", {"name": "SummitAltarFireLight", "kind": "point", "position": [0.0, 7.6, -5.5], "color": [1.0, 0.56, 0.16], "intensity": 65.0, "range": 18.0, "castsShadows": True}),
        ("object_add_light", {"name": "MagmaUpBounce_L", "kind": "point", "position": [-5.2, 1.4, 2.5], "color": [1.0, 0.34, 0.06], "intensity": 38.0, "range": 14.0, "castsShadows": False}),
        ("object_add_light", {"name": "MagmaUpBounce_R", "kind": "point", "position": [5.2, 1.4, 2.5], "color": [1.0, 0.34, 0.06], "intensity": 38.0, "range": 14.0, "castsShadows": False}),
        # V6.0 `moonlightTeal` Film Look LUT + AgX + 6-Point Starburst Diffraction on Summit Braziers + Volcanic Caldera Haze!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "moonlightTeal", "filmGrain": 0.12, "anamorphicGlare": 0.56, "chromaticAberration": 0.12, "vignetteIntensity": 0.26}),
        ("configure_atmosphere", {
            "fogDensity": 0.009,
            "fogColor": [0.22, 0.10, 0.08],
            "fogHeightFalloff": 0.16,
            "fogBaseHeight": 0.8,
            "fogStartDistance": 10.0,
            "fogMaxOpacity": 0.48
        }),
        ("object_add_camera", {"name": "MayanCalderaCam", "position": [-1.2, 3.3, 10.8], "target": [0.0, 3.8, -5.2], "focalLengthMM": 23.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "MayanCalderaCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 4.5, "focusDistance": 15.8, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("VolcanicMayanSanctuary", calls)


def build_gatsby_jazz_lounge():
    macpoly_path = os.path.join(EXAMPLES, "GatsbyJazzLounge.macpoly")
    usdz_path = os.path.join(EXAMPLES, "GatsbyJazzLounge.usdz")
    png_path = os.path.join(EXAMPLES, "GatsbyJazzLounge.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "GatsbyJazzLounge"}),
        # V6.2 42nd Flagship Showcase! Opulent 1920s-1940s Art-Deco Speakeasy Lounge featuring `artDecoChevron` (#24) emerald-and-gold Gatsby sunburst walls, 1946 Wurlitzer Neon Jukebox, 1910s Brass-Horn Gramophone & 1950s Italian Chrome Lever Espresso Machine!
        ("material_create", {"name": "GatsbyEmeraldWalls", "baseColor": [0.03, 0.24, 0.19, 1.0], "metallic": 0.48, "roughness": 0.16, "clearcoat": 0.92, "clearcoatRoughness": 0.04, "surfacePattern": "artDecoChevron", "patternScale": 0.85}),
        ("material_create", {"name": "LoungeOakParquet", "baseColor": [0.34, 0.18, 0.08, 1.0], "metallic": 0.0, "roughness": 0.18, "clearcoat": 0.85, "clearcoatRoughness": 0.05, "surfacePattern": "herringbone", "patternScale": 1.65}),
        ("material_create", {"name": "NeroMarquinaBarTop", "baseColor": [0.06, 0.06, 0.08, 1.0], "metallic": 0.04, "roughness": 0.06, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "surfacePattern": "marble", "patternScale": 1.4}),
        ("material_create", {"name": "SpeakeasyMahogany", "baseColor": [0.28, 0.09, 0.04, 1.0], "metallic": 0.0, "roughness": 0.18, "clearcoat": 0.90, "clearcoatRoughness": 0.04, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "MirrorBarChrome", "baseColor": [0.94, 0.95, 0.98, 1.0], "metallic": 0.99, "roughness": 0.04}),
        ("material_create", {"name": "ArtDecoPolishedBrass", "baseColor": [0.98, 0.78, 0.30, 1.0], "metallic": 0.98, "roughness": 0.11, "surfacePattern": "brushedMetal", "patternScale": 3.2}),
        ("material_create", {"name": "WurlitzerAmberNeon", "baseColor": [1.0, 0.62, 0.24, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [5.8, 2.4, 0.65]}),
        ("material_create", {"name": "ShellacVinylBlack", "baseColor": [0.03, 0.03, 0.04, 1.0], "metallic": 0.05, "roughness": 0.10, "clearcoat": 1.0, "clearcoatRoughness": 0.03}),
        ("material_create", {"name": "BakeliteCrimson", "baseColor": [0.46, 0.05, 0.06, 1.0], "metallic": 0.0, "roughness": 0.16, "clearcoat": 0.90}),
        ("material_create", {"name": "LeadCrystalCoupe", "baseColor": [0.96, 0.98, 1.0, 1.0], "metallic": 0.0, "roughness": 0.02, "transmission": 0.96, "ior": 1.56, "dispersion": 0.30}),
        ("material_create", {"name": "VelvetLoungeCrimson", "baseColor": [0.48, 0.04, 0.08, 1.0], "metallic": 0.0, "roughness": 0.78, "sheenColor": [0.98, 0.56, 0.60], "sheenRoughness": 0.55, "surfacePattern": "knittedFabric", "patternScale": 3.2}),
        # Enclosed Speakeasy Jazz Room (Oak Herringbone Floor, Gatsby Emerald & Gold Sunburst Back/Side Walls, Ceiling)
        ("object_add_primitive", {"kind": "plane", "name": "JazzParquetFloor", "size": 14.0, "translation": [0.0, 0.0, -1.0], "material": "LoungeOakParquet"}),
        ("object_add_primitive", {"kind": "cube", "name": "GatsbyBackWall", "size": 1.0, "translation": [0.0, 2.2, -2.55], "scale": [9.0, 4.5, 0.30], "material": "GatsbyEmeraldWalls"}),
        ("object_add_primitive", {"kind": "cube", "name": "GatsbyLeftWall", "size": 1.0, "translation": [-4.2, 2.2, 0.5], "scale": [0.30, 4.5, 8.0], "material": "GatsbyEmeraldWalls"}),
        ("object_add_primitive", {"kind": "cube", "name": "GatsbyRightWall", "size": 1.0, "translation": [4.2, 2.2, 0.5], "scale": [0.30, 4.5, 8.0], "material": "GatsbyEmeraldWalls"}),
        ("object_add_primitive", {"kind": "cube", "name": "JazzCeiling", "size": 1.0, "translation": [0.0, 4.35, 0.5], "scale": [9.0, 0.30, 8.0], "material": "SpeakeasyMahogany"}),
        # Mahogany & Nero Marquina Marble Speakeasy Credenza / Espresso Bar Counter with Brass Footrail & Trim!
        ("object_add_primitive", {"kind": "cube", "name": "SpeakeasyBarBody", "size": 1.0, "translation": [0.78, 0.45, -1.55], "scale": [2.85, 0.90, 0.88], "material": "SpeakeasyMahogany"}),
        ("object_add_primitive", {"kind": "cube", "name": "SpeakeasyMarbleSlab", "size": 1.0, "translation": [0.78, 0.93, -1.55], "scale": [2.98, 0.06, 0.96], "material": "NeroMarquinaBarTop"}),
        ("object_add_primitive", {"kind": "cube", "name": "BarBrassKickTrim", "size": 1.0, "translation": [0.78, 0.06, -1.09], "scale": [2.88, 0.12, 0.04], "material": "ArtDecoPolishedBrass"}),
        ("object_add_primitive", {"kind": "cube", "name": "BarBrassBandTop", "size": 1.0, "translation": [0.78, 0.86, -1.09], "scale": [2.88, 0.04, 0.04], "material": "ArtDecoPolishedBrass"}),
        # V6.2 HERO 1: 1946 Wurlitzer Cathedral-Arch Neon Jukebox glowing warmly on the left!
        ("object_add_jukebox", {"name": "Wurlitzer1015Jukebox", "height": 1.62, "width": 0.86, "translation": [-1.45, 0.0, -1.52], "rotationDegrees": [0.0, 22.0, 0.0], "woodMaterial": "SpeakeasyMahogany", "chromeMaterial": "MirrorBarChrome", "neonMaterial": "WurlitzerAmberNeon"}),
        # V6.1 HERO 2: 1910s Victor Brass-Horn Phonograph / Gramophone gleaming on left half of the marble credenza!
        ("object_add_gramophone", {"name": "VictorBrassGramophone", "scale": 0.92, "translation": [-0.04, 0.96, -1.52], "rotationDegrees": [0.0, 20.0, 0.0], "woodMaterial": "SpeakeasyMahogany", "brassMaterial": "ArtDecoPolishedBrass", "vinylMaterial": "ShellacVinylBlack"}),
        # V6.2 HERO 3: 1950s Italian Mirror-Chrome Twin Lever Café Espresso Machine on right half of the marble bar!
        ("object_add_espresso_machine", {"name": "FaemaChromeEspresso", "width": 0.72, "height": 0.62, "translation": [1.34, 0.96, -1.52], "rotationDegrees": [0.0, -18.0, 0.0], "chromeMaterial": "MirrorBarChrome", "brassMaterial": "ArtDecoPolishedBrass", "accentMaterial": "BakeliteCrimson"}),
        # Lead-Crystal Cocktail Glasses on Marble Bar + Foreground Crimson Velvet Mid-Century Lounge Chair + Suspended Brass Pendant!
        ("object_add_wine_glass", {"name": "BarGlass_1", "height": 0.24, "bowlRadius": 0.055, "translation": [0.64, 0.96, -1.32], "material": "LeadCrystalCoupe"}),
        ("object_add_wine_glass", {"name": "BarGlass_2", "height": 0.24, "bowlRadius": 0.055, "translation": [0.80, 0.96, -1.40], "material": "LeadCrystalCoupe"}),
        ("object_add_midcentury_chair", {"name": "SpeakeasyLoungeChair", "width": 0.82, "height": 0.84, "depth": 0.80, "translation": [1.82, 0.0, 0.15], "rotationDegrees": [0.0, -138.0, 0.0], "woodMaterial": "SpeakeasyMahogany", "upholsteryMaterial": "VelvetLoungeCrimson"}),
        ("object_add_pendant_lamp", {"name": "JazzBarPendant", "shadeRadius": 0.26, "cordLength": 1.75, "translation": [0.55, 4.20, -1.35], "metalMaterial": "ArtDecoPolishedBrass", "bulbMaterial": "WurlitzerAmberNeon"}),
        # Moody Warm Speakeasy Lighting + Overhead Brass Pendant Softbox + Jukebox Warm Neon Bounce + Kodak 2383 + 6-Point Starburst!
        ("environment_set", {
            "preset": "studio",
            "backgroundColor": [0.02, 0.02, 0.02],
            "exposureStops": -0.25,
            "ambientIntensity": 0.08,
            "hdriVisibleInBackground": False
        }),
        ("object_add_light", {"name": "SpeakeasyWarmKey", "kind": "area", "position": [0.6, 2.55, 1.4], "target": [0.2, 1.0, -1.5], "color": [1.0, 0.86, 0.64], "intensity": 16.0, "areaWidth": 2.4, "areaHeight": 1.4, "castsShadows": True}),
        ("object_add_light", {"name": "JukeboxNeonBounce", "kind": "point", "position": [-1.25, 1.05, -0.95], "color": [1.0, 0.62, 0.24], "intensity": 12.0, "range": 6.5, "castsShadows": False}),
        ("object_add_light", {"name": "PendantBarGlow", "kind": "point", "position": [0.55, 2.15, -1.35], "color": [1.0, 0.80, 0.44], "intensity": 10.0, "range": 5.5, "castsShadows": True}),
        ("object_add_light", {"name": "CoolCyanRim", "kind": "area", "position": [-3.0, 2.2, 1.2], "target": [0.4, 1.0, -1.4], "color": [0.46, 0.78, 1.0], "intensity": 5.5, "areaWidth": 1.4, "areaHeight": 1.4, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.12, "anamorphicGlare": 0.56, "chromaticAberration": 0.12, "vignetteIntensity": 0.28}),
        ("object_add_camera", {"name": "GatsbyHeroCam", "position": [-0.22, 1.50, 2.95], "target": [0.22, 1.08, -1.50], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "GatsbyHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 3.5, "focusDistance": 4.4, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("GatsbyJazzLounge", calls)


def build_neo_tokyo_cyber_alley():
    macpoly_path = os.path.join(EXAMPLES, "NeoTokyoCyberAlley.macpoly")
    usdz_path = os.path.join(EXAMPLES, "NeoTokyoCyberAlley.usdz")
    png_path = os.path.join(EXAMPLES, "NeoTokyoCyberAlley.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "NeoTokyoCyberAlley"}),
        # V6.3 43rd Flagship Showcase (25 Built-In 3D Metal Shaders · 168 Native MCP Tools!) Rain-Slicked Blade-Runner / Neo-Tokyo Cyber Alley featuring Self-Illuminated `bioluminescentCircuit` (#23) Neon Towers, `holographicPrism` (#25) Hover-Bike & Street Ramen Kiosk!
        ("material_create", {"name": "WetNeonAlleyStreet", "baseColor": [0.025, 0.030, 0.042, 1.0], "metallic": 0.16, "roughness": 0.045, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "surfacePattern": "cobblestone", "patternScale": 0.85}),
        ("material_create", {"name": "CyberNeonMatrixTower", "baseColor": [0.08, 0.10, 0.16, 1.0], "metallic": 0.68, "roughness": 0.20, "clearcoat": 0.85, "surfacePattern": "bioluminescentCircuit", "patternScale": 0.55}),
        ("material_create", {"name": "HoloPrismBikeShell", "baseColor": [0.82, 0.12, 0.36, 1.0], "metallic": 0.94, "roughness": 0.08, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "iridescence": 0.85, "iridescenceThicknessNM": 540.0, "surfacePattern": "holographicPrism", "patternScale": 1.65}),
        ("material_create", {"name": "CarbonTitaniumFrame", "baseColor": [0.09, 0.10, 0.12, 1.0], "metallic": 0.86, "roughness": 0.24, "surfacePattern": "carbonWeave", "patternScale": 3.5}),
        ("material_create", {"name": "ElectricCyanPlasma", "baseColor": [0.12, 0.92, 1.0, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [0.45, 5.4, 7.2]}),
        ("material_create", {"name": "HotMagentaNeonSign", "baseColor": [1.0, 0.14, 0.56, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [4.6, 0.32, 2.4]}),
        ("material_create", {"name": "TowerCyanBeacon", "baseColor": [0.08, 0.62, 0.88, 1.0], "metallic": 0.15, "roughness": 0.10, "emissive": [0.18, 2.2, 3.4]}),
        ("material_create", {"name": "TowerAmberWindow", "baseColor": [0.95, 0.54, 0.14, 1.0], "metallic": 0.15, "roughness": 0.10, "emissive": [3.0, 1.35, 0.22]}),
        ("material_create", {"name": "DarkKioskSteel", "baseColor": [0.10, 0.11, 0.14, 1.0], "metallic": 0.72, "roughness": 0.36, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "BrushedAlleyChrome", "baseColor": [0.84, 0.88, 0.92, 1.0], "metallic": 0.98, "roughness": 0.14}),
        ("material_create", {"name": "CrimsonCyberTorii", "baseColor": [0.56, 0.04, 0.08, 1.0], "metallic": 0.18, "roughness": 0.20, "clearcoat": 0.85}),
        # Rain-Slicked Mirror Cobblestone Cyberpunk Street!
        ("object_add_primitive", {"kind": "plane", "name": "RainSlickedStreet", "size": 120.0, "translation": [0.0, 0.0, -15.0], "material": "WetNeonAlleyStreet"}),
        # Towering Self-Illuminated `bioluminescentCircuit` (#23) Megastructures framing the Neo-Tokyo Alleyway (real ray-traced cyan/magenta/amber holographic light!)
        ("object_add_art_deco_skyscraper", {"name": "CyberTower_L", "width": 5.2, "height": 19.0, "tiers": 4, "translation": [-6.4, 0.0, -10.5], "facadeMaterial": "CyberNeonMatrixTower", "windowMaterial": "TowerCyanBeacon", "crownMaterial": "HotMagentaNeonSign"}),
        ("object_add_art_deco_skyscraper", {"name": "CyberTower_R", "width": 5.2, "height": 20.5, "tiers": 4, "translation": [6.4, 0.0, -12.0], "facadeMaterial": "CyberNeonMatrixTower", "windowMaterial": "HotMagentaNeonSign", "crownMaterial": "TowerCyanBeacon"}),
        ("object_add_art_deco_skyscraper", {"name": "CyberTower_FarR", "width": 4.8, "height": 16.5, "tiers": 3, "translation": [9.6, 0.0, -4.8], "facadeMaterial": "CyberNeonMatrixTower", "windowMaterial": "TowerAmberWindow", "crownMaterial": "HotMagentaNeonSign"}),
        ("object_add_art_deco_skyscraper", {"name": "CyberTower_Back", "width": 6.4, "height": 24.0, "tiers": 5, "translation": [-0.3, 0.0, -21.0], "facadeMaterial": "CyberNeonMatrixTower", "windowMaterial": "TowerAmberWindow", "crownMaterial": "ElectricCyanPlasma"}),
        # Cyber Torii Gate spanning the mid-ground rain-slicked alley for unmistakable Neo-Tokyo silhouette!
        ("object_add_torii_gate", {"name": "NeoTokyoCyberTorii", "width": 6.2, "height": 4.8, "translation": [-0.2, 0.0, -7.2], "woodMaterial": "CrimsonCyberTorii", "capMaterial": "CarbonTitaniumFrame"}),
        # V6.3 HERO 1: Hovering `holographicPrism` (#25) Anti-Gravity Cyberpunk Hover-Bike in foreground left!
        ("object_add_hover_bike", {"name": "KanedaHoloHoverBike", "length": 2.95, "width": 0.94, "translation": [-1.22, 0.30, 1.05], "rotationDegrees": [0.0, 38.0, -4.0], "bodyMaterial": "HoloPrismBikeShell", "frameMaterial": "CarbonTitaniumFrame", "glowMaterial": "ElectricCyanPlasma"}),
        # V6.3 HERO 2: Glowing Neo-Tokyo Street Ramen & Neon Kiosk Stall on the right sidewalk!
        ("object_add_cyber_kiosk", {"name": "NeoTokyoRamenKiosk", "width": 3.8, "height": 3.2, "depth": 2.0, "translation": [2.70, 0.0, -2.35], "rotationDegrees": [0.0, -30.0, 0.0], "structureMaterial": "DarkKioskSteel", "metalMaterial": "BrushedAlleyChrome", "neonMaterial": "HotMagentaNeonSign"}),
        # Companion Left & Right Alley Neon Circuit Facade Walls (enclosing the rain-slicked canyon!)
        ("object_add_primitive", {"kind": "cube", "name": "LeftCyberWall", "size": 1.0, "translation": [-4.4, 3.4, -1.6], "scale": [0.6, 6.8, 7.5], "material": "CyberNeonMatrixTower"}),
        ("object_add_primitive", {"kind": "cube", "name": "RightCyberWall", "size": 1.0, "translation": [5.8, 3.4, -0.4], "scale": [0.6, 6.8, 6.0], "material": "CyberNeonMatrixTower"}),
        # Midnight Cyber-Noir Atmosphere + Cyan/Magenta/Amber Practical Neon Pools + 1024px Cosmic Nebula Night Sky!
        ("environment_set", {
            "preset": "cosmicNebula",
            "backgroundColor": [0.002, 0.004, 0.012],
            "exposureStops": -0.55,
            "ambientIntensity": 0.05,
            "hdriRotationDegrees": 140.0,
            "hdriBackgroundBlur": 0.05,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "BikeRepulsorGlow", "kind": "point", "position": [-1.22, 0.22, 1.05], "color": [0.14, 0.92, 1.0], "intensity": 14.0, "range": 6.5, "castsShadows": False}),
        ("object_add_light", {"name": "KioskMagentaGlow", "kind": "point", "position": [1.85, 2.35, -1.35], "color": [1.0, 0.18, 0.62], "intensity": 28.0, "range": 12.0, "castsShadows": True}),
        ("object_add_light", {"name": "AlleyCyanKey", "kind": "area", "position": [-3.4, 4.0, 2.8], "target": [0.1, 0.9, -1.2], "color": [0.24, 0.88, 1.0], "intensity": 18.0, "areaWidth": 2.4, "areaHeight": 2.0, "castsShadows": True}),
        ("object_add_light", {"name": "WarmRamenCounterGlow", "kind": "point", "position": [2.25, 1.55, -1.60], "color": [1.0, 0.66, 0.22], "intensity": 24.0, "range": 8.0, "castsShadows": False}),
        ("object_add_light", {"name": "ToriiAmberAccent", "kind": "point", "position": [-0.2, 2.8, -6.5], "color": [1.0, 0.52, 0.16], "intensity": 26.0, "range": 12.0, "castsShadows": False}),
        # V5.1 `cyberNoir` Film Look LUT + AgX + 6-Point Starburst Optical Diffraction + Panavision Anamorphic Streaks + Rain Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "cyberNoir", "filmGrain": 0.14, "anamorphicGlare": 0.46, "chromaticAberration": 0.15, "vignetteIntensity": 0.30}),
        ("configure_atmosphere", {
            "fogDensity": 0.014,
            "fogColor": [0.05, 0.08, 0.16],
            "fogHeightFalloff": 0.10,
            "fogBaseHeight": 1.6,
            "fogStartDistance": 7.5,
            "fogMaxOpacity": 0.60
        }),
        ("object_add_camera", {"name": "CyberAlleyHeroCam", "position": [-0.30, 1.44, 5.45], "target": [0.22, 1.58, -3.5], "focalLengthMM": 23.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CyberAlleyHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 4.8, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("NeoTokyoCyberAlley", calls)


def build_red_planet_colony_outpost():
    macpoly_path = os.path.join(EXAMPLES, "RedPlanetColonyOutpost.macpoly")
    usdz_path = os.path.join(EXAMPLES, "RedPlanetColonyOutpost.usdz")
    png_path = os.path.join(EXAMPLES, "RedPlanetColonyOutpost.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "RedPlanetColonyOutpost"}),
        # V6.4 44th Flagship Showcase (172 Native MCP Tools · 10 Procedural HDRI Sky Domes · 27 Built-In 3D Metal Shaders!)
        # Martian Crater Basin beneath MacPoly's 1024x512 `marsDustSky` butterscotch-ochre sky & pale sapphire solar Mie halo!
        ("material_create", {"name": "MartianCrackedFloor", "baseColor": [0.56, 0.20, 0.09, 1.0], "metallic": 0.0, "roughness": 0.88, "surfacePattern": "crackedEarth", "patternScale": 0.36}),
        ("material_create", {"name": "MartianMesaRock", "baseColor": [0.46, 0.16, 0.08, 1.0], "metallic": 0.0, "roughness": 0.90, "surfacePattern": "crackedEarth", "patternScale": 0.42}),
        ("material_create", {"name": "MarsDustSand", "baseColor": [0.68, 0.28, 0.13, 1.0], "metallic": 0.0, "roughness": 0.92, "surfacePattern": "crackedEarth", "patternScale": 0.50}),
        ("material_create", {"name": "HabCeramicWhite", "baseColor": [0.90, 0.87, 0.82, 1.0], "metallic": 0.06, "roughness": 0.30, "clearcoat": 0.35, "surfacePattern": "brushedMetal", "patternScale": 1.8}),
        ("material_create", {"name": "TitaniumRibFrame", "baseColor": [0.30, 0.32, 0.36, 1.0], "metallic": 0.90, "roughness": 0.26, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "HabWarmInteriorGlow", "baseColor": [1.0, 0.78, 0.42, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [4.4, 2.3, 0.75]}),
        ("material_create", {"name": "MechOchreArmor", "baseColor": [0.76, 0.30, 0.09, 1.0], "metallic": 0.52, "roughness": 0.28, "clearcoat": 0.35, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "MechGunmetalJoints", "baseColor": [0.14, 0.16, 0.19, 1.0], "metallic": 0.92, "roughness": 0.28, "surfacePattern": "carbonWeave", "patternScale": 3.0}),
        ("material_create", {"name": "MechCyanOptic", "baseColor": [0.18, 0.92, 1.0, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [0.65, 4.8, 6.8]}),
        ("material_create", {"name": "SolarGoldCircuit", "baseColor": [0.06, 0.16, 0.32, 1.0], "metallic": 0.78, "roughness": 0.16, "clearcoat": 0.90, "surfacePattern": "circuitTrace", "patternScale": 1.6}),
        ("material_create", {"name": "GoldKaptonFoil", "baseColor": [0.96, 0.72, 0.20, 1.0], "metallic": 0.96, "roughness": 0.20, "surfacePattern": "hammeredMetal", "patternScale": 3.2}),
        # Cracked-Earth Martian Crater Basin Floor + Surrounding Red Canyon Mesas!
        ("object_add_primitive", {"kind": "plane", "name": "MartianBasinFloor", "size": 140.0, "translation": [0.0, 0.0, -18.0], "material": "MartianCrackedFloor"}),
        ("object_add_terrain", {"name": "OlympusRimMesas_L", "style": "canyonMesa", "width": 38.0, "depth": 22.0, "maxHeight": 10.0, "resolution": 56, "seed": 641, "translation": [-19.0, -0.3, -24.0], "valleyMaterial": "MarsDustSand", "rockMaterial": "MartianMesaRock", "snowMaterial": "MarsDustSand"}),
        ("object_add_terrain", {"name": "OlympusRimMesas_R", "style": "canyonMesa", "width": 40.0, "depth": 24.0, "maxHeight": 11.0, "resolution": 56, "seed": 649, "translation": [21.0, -0.3, -28.0], "valleyMaterial": "MarsDustSand", "rockMaterial": "MartianMesaRock", "snowMaterial": "MarsDustSand"}),
        # V6.4 HERO 1: Pressurized Martian Colony Geodesic Habitat Base glowing warmly against the dusty sky!
        ("object_add_mars_habitat", {"name": "AresPrimeHabitat", "radius": 3.2, "height": 3.6, "translation": [-3.0, 0.0, -4.6], "rotationDegrees": [0.0, 22.0, 0.0], "hullMaterial": "HabCeramicWhite", "frameMaterial": "TitaniumRibFrame", "glassMaterial": "HabWarmInteriorGlow"}),
        # Companion Secondary Habitat Dome in mid-background for authentic multi-module colony scale!
        ("object_add_mars_habitat", {"name": "AresBioModule", "radius": 2.3, "height": 2.6, "translation": [-9.2, 0.0, -10.5], "rotationDegrees": [0.0, 48.0, 0.0], "hullMaterial": "HabCeramicWhite", "frameMaterial": "TitaniumRibFrame", "glassMaterial": "HabWarmInteriorGlow"}),
        # V6.4 HERO 2: Heavy Industrial NASA-Orange & Gunmetal Exo-Mech Walker in heroic 3/4 stride on foreground right!
        ("object_add_mech_walker", {"name": "ValkyrieExoMech", "height": 3.8, "width": 2.35, "translation": [3.25, 0.0, -1.25], "rotationDegrees": [0.0, -44.0, 0.0], "armorMaterial": "MechOchreArmor", "frameMaterial": "MechGunmetalJoints", "visorMaterial": "MechCyanOptic"}),
        # Deployed Exploration Rover parked clearly in front of the colony + High-Altitude Orbital Relay Satellite in upper sky!
        ("object_add_lunar_rover", {"name": "PerseveranceScout", "length": 1.85, "width": 1.18, "translation": [0.25, 0.0, 2.05], "rotationDegrees": [0.0, 34.0, 0.0], "chassisMaterial": "GoldKaptonFoil", "wheelMaterial": "MechGunmetalJoints", "accentMaterial": "MechCyanOptic"}),
        ("object_add_satellite", {"name": "MarsRelayOrbiter", "bodyRadius": 0.48, "panelSpan": 4.2, "translation": [-0.4, 7.6, -18.5], "rotationDegrees": [16.0, -24.0, -20.0], "foilMaterial": "GoldKaptonFoil", "panelMaterial": "SolarGoldCircuit", "dishMaterial": "HabCeramicWhite"}),
        # V6.4 1024x512 Martian Dust Sky Dome + Low Grazing Solar Key + Warm Habitat Spill + Cool Martian Zenith Fill!
        ("environment_set", {
            "preset": "marsDustSky",
            "backgroundColor": [0.42, 0.16, 0.07],
            "exposureStops": -0.48,
            "ambientIntensity": 0.30,
            "hdriRotationDegrees": 14.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "MartianLowSun", "kind": "directional", "position": [18.0, 6.4, -14.0], "target": [0.0, 1.5, -2.0], "color": [1.0, 0.76, 0.52], "intensity": 6.2, "castsShadows": True}),
        ("object_add_light", {"name": "HabWarmAirlockSpill", "kind": "point", "position": [-1.4, 1.45, -1.0], "color": [1.0, 0.70, 0.32], "intensity": 14.0, "range": 9.0, "castsShadows": False}),
        ("object_add_light", {"name": "MartianFrontRim", "kind": "area", "position": [-6.5, 4.8, 7.5], "target": [1.5, 1.8, -1.5], "color": [0.76, 0.84, 1.0], "intensity": 16.0, "areaWidth": 4.0, "areaHeight": 3.0, "castsShadows": False}),
        # Kodak 2383 + AgX + Subtle Martian Dust Haze + 6-Point Starburst + Panavision Anamorphic Glare!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.12, "anamorphicGlare": 0.38, "chromaticAberration": 0.10, "vignetteIntensity": 0.26}),
        ("configure_atmosphere", {
            "fogDensity": 0.011,
            "fogColor": [0.58, 0.24, 0.11],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.4,
            "fogStartDistance": 9.5,
            "fogMaxOpacity": 0.54
        }),
        ("object_add_camera", {"name": "MarsColonyHeroCam", "position": [0.35, 2.05, 7.85], "target": [-0.10, 1.75, -3.5], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "MarsColonyHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 8.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("RedPlanetColonyOutpost", calls)


def build_emerald_forest_viking_fjord():
    macpoly_path = os.path.join(EXAMPLES, "EmeraldForestVikingFjord.macpoly")
    usdz_path = os.path.join(EXAMPLES, "EmeraldForestVikingFjord.usdz")
    png_path = os.path.join(EXAMPLES, "EmeraldForestVikingFjord.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "EmeraldForestVikingFjord"}),
        # V6.5 45th Flagship Showcase (30 Built-In 3D Metal Shaders · 176 Native MCP Tools · 10 Procedural HDRI Sky Domes!)
        # Sunlit Studio-Ghibli / Norse Fjord beneath MacPoly's 1024x512 `emeraldForest` dappled canopy HDRI!
        ("material_create", {"name": "EmeraldFjordWater", "baseColor": [0.02, 0.14, 0.16, 1.0], "metallic": 0.12, "roughness": 0.035, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        ("material_create", {"name": "MossyFjordStone", "baseColor": [0.28, 0.36, 0.24, 1.0], "metallic": 0.0, "roughness": 0.86, "sheenColor": [0.36, 0.72, 0.18], "sheenRoughness": 0.70, "surfacePattern": "emeraldMoss", "patternScale": 0.45}),
        ("material_create", {"name": "NorseTarredOak", "baseColor": [0.22, 0.12, 0.06, 1.0], "metallic": 0.0, "roughness": 0.46, "clearcoat": 0.30, "surfacePattern": "woodGrain", "patternScale": 1.8}),
        ("material_create", {"name": "CelticGildedBronze", "baseColor": [0.84, 0.58, 0.20, 1.0], "metallic": 0.88, "roughness": 0.20, "clearcoat": 0.60, "surfacePattern": "celticKnot", "patternScale": 2.4}),
        ("material_create", {"name": "VikingCrimsonSail", "baseColor": [0.76, 0.10, 0.08, 1.0], "metallic": 0.0, "roughness": 0.76, "subsurface": 0.42, "subsurfaceColor": [0.98, 0.32, 0.18], "sheenColor": [0.95, 0.52, 0.44], "sheenRoughness": 0.65, "surfacePattern": "knittedFabric", "patternScale": 2.6}),
        ("material_create", {"name": "StaveShingleRoof", "baseColor": [0.12, 0.16, 0.14, 1.0], "metallic": 0.12, "roughness": 0.50, "surfacePattern": "scales", "patternScale": 1.45}),
        ("material_create", {"name": "HearthFireGlow", "baseColor": [1.0, 0.68, 0.22, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [5.5, 2.5, 0.45]}),
        ("material_create", {"name": "WovenCargoRattan", "baseColor": [0.68, 0.48, 0.24, 1.0], "metallic": 0.0, "roughness": 0.58, "surfacePattern": "wovenRattan", "patternScale": 2.4}),
        ("material_create", {"name": "NacreRunestonePearl", "baseColor": [0.92, 0.90, 0.96, 1.0], "metallic": 0.18, "roughness": 0.08, "clearcoat": 1.0, "iridescence": 0.92, "iridescenceThicknessNM": 490.0, "surfacePattern": "motherOfPearl", "patternScale": 1.6}),
        ("material_create", {"name": "PineBark", "baseColor": [0.22, 0.13, 0.07, 1.0], "metallic": 0.0, "roughness": 0.84, "surfacePattern": "woodGrain", "patternScale": 2.2}),
        ("material_create", {"name": "EmeraldPineNeedles", "baseColor": [0.06, 0.26, 0.09, 1.0], "metallic": 0.0, "roughness": 0.72, "subsurface": 0.28, "subsurfaceColor": [0.24, 0.68, 0.16]}),
        # Mirror-Rippled Emerald Fjord Cove!
        ("object_add_primitive", {"kind": "plane", "name": "EmeraldFjordCove", "size": 150.0, "translation": [0.0, 0.0, -20.0], "material": "EmeraldFjordWater"}),
        # Mossy Headland Shoreline & Distant Forested Fjord Crags (`emeraldMoss` #28!)
        ("object_add_primitive", {"kind": "cylinder", "name": "HeadlandRockyPeninsula", "radius": 10.5, "height": 0.44, "segments": 32, "translation": [-5.2, 0.22, -10.5], "material": "MossyFjordStone"}),
        ("object_add_terrain", {"name": "FjordMossCliffs_L", "style": "alpinePeaks", "width": 32.0, "depth": 22.0, "maxHeight": 12.0, "resolution": 52, "seed": 651, "translation": [-20.0, -0.4, -26.0], "valleyMaterial": "MossyFjordStone", "rockMaterial": "MossyFjordStone", "snowMaterial": "MossyFjordStone"}),
        ("object_add_terrain", {"name": "FjordMossCliffs_R", "style": "alpinePeaks", "width": 34.0, "depth": 24.0, "maxHeight": 13.5, "resolution": 52, "seed": 659, "translation": [18.5, -0.4, -28.0], "valleyMaterial": "MossyFjordStone", "rockMaterial": "MossyFjordStone", "snowMaterial": "MossyFjordStone"}),
        # V6.5 HERO 1: Dragon-Prow Viking Longship (Drakkar) gliding through the sunlit fjord cove!
        ("object_add_viking_longship", {"name": "DrakkarDragonShip", "length": 8.0, "beam": 1.92, "translation": [2.25, 0.0, -1.2], "rotationDegrees": [0.0, -54.0, 0.0], "timberMaterial": "NorseTarredOak", "bronzeMaterial": "CelticGildedBronze", "sailMaterial": "VikingCrimsonSail"}),
        # V6.5 HERO 2: Multi-Tier Norse Stave-Church Viking Great Mead Hall atop the mossy headland!
        ("object_add_nordic_hall", {"name": "ValhallaStaveHall", "width": 6.4, "depth": 9.4, "height": 7.6, "translation": [-4.8, 0.43, -10.4], "rotationDegrees": [0.0, 26.0, 0.0], "woodMaterial": "NorseTarredOak", "roofMaterial": "StaveShingleRoof", "windowMaterial": "HearthFireGlow"}),
        # Timber Dock Pier extending from the mossy headland toward the longship + Woven Rattan (#27) supply baskets + Mother-of-Pearl (#30) Runestone Shrine Orb!
        ("object_add_harbor_pier", {"name": "FjordTimberDock", "length": 4.8, "width": 1.65, "translation": [-1.8, -0.35, -4.4], "rotationDegrees": [0.0, 32.0, 0.0], "woodMaterial": "NorseTarredOak", "metalMaterial": "CelticGildedBronze", "lanternMaterial": "HearthFireGlow"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RattanProvisionBasket_1", "radius": 0.34, "height": 0.56, "segments": 16, "translation": [-2.35, 0.72, -4.15], "material": "WovenCargoRattan"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RattanProvisionBasket_2", "radius": 0.28, "height": 0.44, "segments": 16, "translation": [-1.75, 0.66, -4.55], "material": "WovenCargoRattan"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "MotherOfPearlRunestone", "radius": 0.54, "translation": [-4.2, 1.15, -4.2], "material": "NacreRunestonePearl"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "RunestoneCelticPlinth", "radius": 0.68, "height": 0.52, "segments": 12, "translation": [-4.2, 0.62, -4.2], "material": "CelticGildedBronze"}),
        # Forested Headland Pines framing the Stave Hall
        ("object_add_procedural_tree", {"name": "FjordPine_1", "height": 6.4, "trunkRadius": 0.22, "branchDepth": 2, "seed": 652, "translation": [-10.4, 0.40, -8.5], "barkMaterial": "PineBark", "foliageMaterial": "EmeraldPineNeedles"}),
        ("object_add_procedural_tree", {"name": "FjordPine_2", "height": 5.6, "trunkRadius": 0.19, "branchDepth": 2, "seed": 657, "translation": [-0.8, 0.40, -13.5], "barkMaterial": "PineBark", "foliageMaterial": "EmeraldPineNeedles"}),
        ("object_add_procedural_tree", {"name": "FjordPine_3", "height": 6.8, "trunkRadius": 0.24, "branchDepth": 2, "seed": 661, "translation": [-9.2, 0.40, -14.8], "barkMaterial": "PineBark", "foliageMaterial": "EmeraldPineNeedles"}),
        # V6.4/V6.5 1024x512 Sunlit Emerald Canopy HDRI Dome + Golden Sunbeam Key + Warm Mead Hall Hearth Bounce!
        ("environment_set", {
            "preset": "emeraldForest",
            "backgroundColor": [0.16, 0.34, 0.42],
            "exposureStops": -0.32,
            "ambientIntensity": 0.36,
            "hdriRotationDegrees": 24.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "FjordGoldenSunbeam", "kind": "directional", "position": [16.0, 11.5, -9.0], "target": [0.0, 2.0, -4.0], "color": [1.0, 0.88, 0.64], "intensity": 6.2, "castsShadows": True}),
        ("object_add_light", {"name": "MeadHallHearthSpill", "kind": "point", "position": [-3.0, 2.0, -5.8], "color": [1.0, 0.68, 0.24], "intensity": 28.0, "range": 14.0, "castsShadows": False}),
        ("object_add_light", {"name": "FjordFrontSkyFill", "kind": "area", "position": [6.5, 6.2, 10.5], "target": [-0.5, 2.0, -4.0], "color": [0.74, 0.90, 0.96], "intensity": 16.0, "areaWidth": 5.0, "areaHeight": 3.5, "castsShadows": False}),
        # V6.0 `fujiVelvia` Lush Emerald Film Grade + AgX + Golden Forest Mist + 6-Point Starburst!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "fujiVelvia", "filmGrain": 0.10, "anamorphicGlare": 0.36, "chromaticAberration": 0.08, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.009,
            "fogColor": [0.34, 0.46, 0.44],
            "fogHeightFalloff": 0.09,
            "fogBaseHeight": 2.2,
            "fogStartDistance": 12.0,
            "fogMaxOpacity": 0.48
        }),
        ("object_add_camera", {"name": "VikingFjordHeroCam", "position": [2.2, 2.85, 9.6], "target": [-0.8, 2.65, -4.8], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "VikingFjordHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 10.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("EmeraldForestVikingFjord", calls)


def build_kintsugi_celestial_sanctuary():
    macpoly_path = os.path.join(EXAMPLES, "KintsugiCelestialSanctuary.macpoly")
    usdz_path = os.path.join(EXAMPLES, "KintsugiCelestialSanctuary.usdz")
    png_path = os.path.join(EXAMPLES, "KintsugiCelestialSanctuary.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "KintsugiCelestialSanctuary"}),
        # V6.6 46th Flagship Showcase (180 NATIVE MCP TOOLS MILESTONE · 32 Built-In 3D Metal Shaders!)
        # Nocturnal Belle-Époque Starlight Courtyard featuring Japanese `porcelainKintsugi` (#31) cobalt-and-24k-gold floor,
        # Self-Illuminated `bioluminescentRunes` (#32) monoliths, Monumental Celestial Brass Astrolabe & Parisian Grand Carousel!
        ("material_create", {"name": "KintsugiCobaltFloor", "baseColor": [0.05, 0.11, 0.24, 1.0], "metallic": 0.22, "roughness": 0.08, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "surfacePattern": "porcelainKintsugi", "patternScale": 0.48}),
        ("material_create", {"name": "KintsugiIvoryPlinth", "baseColor": [0.88, 0.86, 0.82, 1.0], "metallic": 0.14, "roughness": 0.12, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "surfacePattern": "porcelainKintsugi", "patternScale": 1.35}),
        ("material_create", {"name": "ArcaneRuneMonolith", "baseColor": [0.10, 0.12, 0.18, 1.0], "metallic": 0.28, "roughness": 0.56, "surfacePattern": "bioluminescentRunes", "patternScale": 0.85}),
        ("material_create", {"name": "MirrorCelestialBrass", "baseColor": [0.98, 0.78, 0.28, 1.0], "metallic": 0.99, "roughness": 0.09, "surfacePattern": "brushedMetal", "patternScale": 2.6}),
        ("material_create", {"name": "SolarCoreGoldGlow", "baseColor": [1.0, 0.84, 0.36, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [6.8, 4.2, 1.2]}),
        ("material_create", {"name": "CarouselCrimsonVelvet", "baseColor": [0.62, 0.05, 0.10, 1.0], "metallic": 0.08, "roughness": 0.34, "clearcoat": 0.65, "surfacePattern": "goldFiligree", "patternScale": 1.35}),
        ("material_create", {"name": "CarouselEdisonBulbs", "baseColor": [1.0, 0.84, 0.44, 1.0], "metallic": 0.0, "roughness": 0.05, "emissive": [5.5, 3.3, 0.95]}),
        ("material_create", {"name": "NightSandstoneArch", "baseColor": [0.24, 0.22, 0.28, 1.0], "metallic": 0.04, "roughness": 0.62, "surfacePattern": "brick", "patternScale": 1.2}),
        # Mirror-Polished Cobalt & 24k Gold Japanese Kintsugi Courtyard Floor!
        ("object_add_primitive", {"kind": "plane", "name": "KintsugiSanctuaryFloor", "size": 120.0, "translation": [0.0, 0.0, -14.0], "material": "KintsugiCobaltFloor"}),
        # V6.6 HERO 1: Monumental Brass Celestial Astrolabe & Planetary Orrery in foreground left!
        ("object_add_celestial_astrolabe", {"name": "GrandCelestialAstrolabe", "radius": 1.32, "height": 3.35, "translation": [-1.85, 0.0, 0.65], "rotationDegrees": [0.0, 22.0, 0.0], "pedestalMaterial": "KintsugiIvoryPlinth", "brassMaterial": "MirrorCelestialBrass", "coreMaterial": "SolarCoreGoldGlow"}),
        # V6.6 HERO 2: Ornate Parisian Belle-Époque Grand Carousel glowing with 24 carnival Edison bulbs in mid-right!
        ("object_add_victorian_carousel", {"name": "BelleEpoqueCarousel", "radius": 3.15, "height": 4.95, "translation": [2.85, 0.0, -4.4], "rotationDegrees": [0.0, -18.0, 0.0], "canopyMaterial": "CarouselCrimsonVelvet", "goldMaterial": "MirrorCelestialBrass", "glowMaterial": "CarouselEdisonBulbs"}),
        # Flanking Self-Illuminated `bioluminescentRunes` (#32) Arcane Monoliths casting real ray-traced sapphire & gold light!
        ("object_add_primitive", {"kind": "cube", "name": "ArcaneRunePillar_L", "size": 1.0, "translation": [-5.2, 2.4, -3.6], "scale": [1.1, 4.8, 1.1], "rotationDegrees": [0.0, 18.0, 0.0], "material": "ArcaneRuneMonolith"}),
        ("object_add_primitive", {"kind": "cube", "name": "ArcaneRunePillar_BackL", "size": 1.0, "translation": [-4.4, 2.8, -9.8], "scale": [1.2, 5.6, 1.2], "rotationDegrees": [0.0, 12.0, 0.0], "material": "ArcaneRuneMonolith"}),
        ("object_add_primitive", {"kind": "cube", "name": "ArcaneRunePillar_R", "size": 1.0, "translation": [7.2, 2.5, -5.2], "scale": [1.1, 5.0, 1.1], "rotationDegrees": [0.0, -20.0, 0.0], "material": "ArcaneRuneMonolith"}),
        # Classical Starlight Archway framing the back horizon beneath the Cosmic Nebula!
        ("object_add_archway", {"name": "StarlightSanctuaryArch", "style": "gothic", "width": 5.6, "height": 6.4, "depth": 0.9, "translation": [-1.2, 0.0, -10.8], "material": "NightSandstoneArch"}),
        # 1024x512 Hubble Cosmic Nebula Night Sky + Warm Carousel Carnival Spill + Solar Core Glow + Moonlight Teal/Kodak Grade!
        ("environment_set", {
            "preset": "cosmicNebula",
            "backgroundColor": [0.004, 0.006, 0.016],
            "exposureStops": -0.32,
            "ambientIntensity": 0.14,
            "hdriRotationDegrees": 115.0,
            "hdriBackgroundBlur": 0.02,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AstrolabeSolarBounce", "kind": "point", "position": [-1.85, 2.35, 0.65], "color": [1.0, 0.80, 0.36], "intensity": 18.0, "range": 9.5, "castsShadows": True}),
        ("object_add_light", {"name": "CarouselCarnivalWarmth", "kind": "point", "position": [2.85, 2.85, -3.2], "color": [1.0, 0.76, 0.34], "intensity": 34.0, "range": 14.0, "castsShadows": True}),
        ("object_add_light", {"name": "SanctuaryCoolRim", "kind": "area", "position": [-4.5, 5.2, 5.0], "target": [0.5, 1.8, -2.5], "color": [0.48, 0.76, 1.0], "intensity": 16.0, "areaWidth": 3.5, "areaHeight": 2.5, "castsShadows": False}),
        # Kodak 2383 + AgX + 6-Point Starburst Optical Diffraction + Panavision Anamorphic Glare + Starlight Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.12, "anamorphicGlare": 0.52, "chromaticAberration": 0.12, "vignetteIntensity": 0.26}),
        ("configure_atmosphere", {
            "fogDensity": 0.011,
            "fogColor": [0.05, 0.08, 0.16],
            "fogHeightFalloff": 0.09,
            "fogBaseHeight": 2.0,
            "fogStartDistance": 9.5,
            "fogMaxOpacity": 0.52
        }),
        ("object_add_camera", {"name": "KintsugiHeroCam", "position": [-0.35, 2.10, 6.85], "target": [0.35, 2.15, -3.2], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "KintsugiHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 7.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("KintsugiCelestialSanctuary", calls)


def build_santorini_sunset_villa():
    macpoly_path = os.path.join(EXAMPLES, "SantoriniSunsetVilla.macpoly")
    usdz_path = os.path.join(EXAMPLES, "SantoriniSunsetVilla.usdz")
    png_path = os.path.join(EXAMPLES, "SantoriniSunsetVilla.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "SantoriniSunsetVilla"}),
        # V6.7 47th Flagship Showcase (184 Native MCP Tools · 34 Built-In 3D Metal Shaders!)
        # Sun-Drenched Aegean Cliffside Santorini Villa with Cycladic Whitewash, Terracotta Barrel-Tile Roof (#33),
        # Cobalt Aegean Dome, Royal Gilded Baroque State Carriage & Shimmering Golden-Hour Mediterranean Sea!
        ("material_create", {"name": "AegeanSunsetSea", "baseColor": [0.02, 0.14, 0.34, 1.0], "metallic": 0.14, "roughness": 0.04, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "surfacePattern": "waterRipples", "patternScale": 0.42}),
        ("material_create", {"name": "SantoriniCobbleTerrace", "baseColor": [0.76, 0.70, 0.62, 1.0], "metallic": 0.0, "roughness": 0.48, "surfacePattern": "cobblestone", "patternScale": 0.92}),
        ("material_create", {"name": "CycladicWhiteStucco", "baseColor": [0.96, 0.94, 0.90, 1.0], "metallic": 0.0, "roughness": 0.78}),
        ("material_create", {"name": "AegeanCobaltDome", "baseColor": [0.04, 0.22, 0.72, 1.0], "metallic": 0.06, "roughness": 0.20, "clearcoat": 0.85}),
        ("material_create", {"name": "TuscanTerracottaTiles", "baseColor": [0.76, 0.28, 0.13, 1.0], "metallic": 0.0, "roughness": 0.66, "surfacePattern": "terracottaRoofTile", "patternScale": 1.45}),
        ("material_create", {"name": "VillaWarmWindowGlow", "baseColor": [1.0, 0.72, 0.28, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [3.8, 1.85, 0.42]}),
        ("material_create", {"name": "RoyalCrimsonCoach", "baseColor": [0.54, 0.04, 0.08, 1.0], "metallic": 0.10, "roughness": 0.16, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "surfacePattern": "goldFiligree", "patternScale": 1.65}),
        ("material_create", {"name": "Versailles24kGold", "baseColor": [0.98, 0.78, 0.26, 1.0], "metallic": 0.99, "roughness": 0.10, "surfacePattern": "brushedMetal", "patternScale": 2.8}),
        ("material_create", {"name": "OliveTrunk", "baseColor": [0.28, 0.20, 0.12, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "woodGrain", "patternScale": 2.2}),
        ("material_create", {"name": "MediterraneanCypress", "baseColor": [0.12, 0.28, 0.12, 1.0], "metallic": 0.0, "roughness": 0.72, "subsurface": 0.22, "subsurfaceColor": [0.36, 0.64, 0.20]}),
        # Shimmering Rippled Aegean Sea + Elevated Coastal Cobblestone Promenade Terrace + Low Parapet Wall!
        ("object_add_primitive", {"kind": "plane", "name": "AegeanSeaPlane", "size": 160.0, "translation": [0.0, -0.45, -25.0], "material": "AegeanSunsetSea"}),
        ("object_add_primitive", {"kind": "cube", "name": "CliffsideTerraceDeck", "size": 1.0, "translation": [0.0, -0.22, 0.5], "scale": [20.0, 0.44, 15.0], "material": "SantoriniCobbleTerrace"}),
        # Whitewashed coastal parapet wall overlooking the sea on the right edge
        ("object_add_primitive", {"kind": "cube", "name": "CoastalParapetWall", "size": 1.0, "translation": [6.8, 0.44, -6.6], "scale": [6.6, 0.88, 0.42], "material": "CycladicWhiteStucco"}),
        # V6.7 HERO 1: Sun-Drenched Santorini Whitewashed Domed Villa with Cobalt Dome!
        ("object_add_mediterranean_villa", {"name": "SantoriniCobaltVilla", "width": 8.6, "depth": 6.2, "height": 6.9, "translation": [-2.6, 0.0, -3.4], "rotationDegrees": [0.0, 18.0, 0.0], "stuccoMaterial": "CycladicWhiteStucco", "domeRoofMaterial": "AegeanCobaltDome", "windowMaterial": "VillaWarmWindowGlow"}),
        # Companion Terracotta Barrel-Tile (#33) Guest Pavilion Wing on left-midground showcasing curved clay roof tiles!
        ("object_add_mediterranean_villa", {"name": "AmalfiTerracottaPavilion", "width": 6.4, "depth": 5.0, "height": 5.2, "translation": [5.4, 0.0, -7.8], "rotationDegrees": [0.0, -28.0, 0.0], "stuccoMaterial": "CycladicWhiteStucco", "domeRoofMaterial": "TuscanTerracottaTiles", "windowMaterial": "VillaWarmWindowGlow"}),
        # V6.7 HERO 2: Ornate Gilded Baroque Royal State Carriage parked heroically on the sunlit cobblestone terrace!
        ("object_add_baroque_carriage", {"name": "RoyalBaroqueCoach", "length": 4.5, "height": 2.7, "translation": [2.85, 0.0, 1.85], "rotationDegrees": [0.0, -52.0, 0.0], "cabinMaterial": "RoyalCrimsonCoach", "goldMaterial": "Versailles24kGold", "lanternMaterial": "VillaWarmWindowGlow"}),
        # Terracotta Planter Urns & Sunlit Olive/Cypress Trees framing the Aegean terrace!
        ("object_add_planter", {"name": "TerracottaUrn_L", "height": 0.95, "radius": 0.44, "translation": [-4.8, 0.0, 1.4], "potMaterial": "TuscanTerracottaTiles"}),
        ("object_add_planter", {"name": "TerracottaUrn_R", "height": 0.95, "radius": 0.44, "translation": [5.6, 0.0, -2.6], "potMaterial": "TuscanTerracottaTiles"}),
        ("object_add_procedural_tree", {"name": "AegeanOliveTree_L", "height": 4.6, "trunkRadius": 0.17, "branchDepth": 2, "seed": 671, "translation": [-7.4, 0.0, -1.8], "barkMaterial": "OliveTrunk", "foliageMaterial": "MediterraneanCypress"}),
        ("object_add_procedural_tree", {"name": "AegeanOliveTree_R", "height": 4.2, "trunkRadius": 0.15, "branchDepth": 2, "seed": 677, "translation": [7.8, 0.0, -4.4], "barkMaterial": "OliveTrunk", "foliageMaterial": "MediterraneanCypress"}),
        # 1-Click V6.7 `scene_apply_studio_look` ("mediterraneanSunset") + Low Golden Aegean Sun Key + Warm Villa/Coach Bounce!
        ("scene_apply_studio_look", {"look": "mediterraneanSunset"}),
        ("object_add_light", {"name": "AegeanGoldenSun", "kind": "directional", "position": [18.0, 7.5, -14.0], "target": [0.0, 2.0, -1.0], "color": [1.0, 0.78, 0.48], "intensity": 6.4, "castsShadows": True}),
        ("object_add_light", {"name": "CoachLanternWarmth", "kind": "point", "position": [2.4, 1.9, 2.4], "color": [1.0, 0.76, 0.34], "intensity": 12.0, "range": 7.5, "castsShadows": False}),
        ("object_add_light", {"name": "AegeanSkyFill", "kind": "area", "position": [-7.0, 5.5, 8.5], "target": [0.5, 2.0, -1.0], "color": [0.58, 0.78, 1.0], "intensity": 16.0, "areaWidth": 4.5, "areaHeight": 3.0, "castsShadows": False}),
        ("object_add_camera", {"name": "SantoriniHeroCam", "position": [0.85, 2.70, 9.5], "target": [0.15, 2.25, -2.5], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "SantoriniHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 9.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("SantoriniSunsetVilla", calls)


def build_atlantis_bioluminescent_temple():
    macpoly_path = os.path.join(EXAMPLES, "AtlantisBioluminescentTemple.macpoly")
    usdz_path = os.path.join(EXAMPLES, "AtlantisBioluminescentTemple.usdz")
    png_path = os.path.join(EXAMPLES, "AtlantisBioluminescentTemple.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "AtlantisBioluminescentTemple"}),
        # V6.8 48th Flagship Showcase (188 Native MCP Tools · 36 Built-In 3D Metal Shaders · 3x Faster Voronoi Micro-Bump!)
        # Sunken Abyssal Sanctuary of Atlantis featuring Self-Illuminated `bioluminescentCoral` (#34) Reefs,
        # Burnished `venetianPlaster` (#35) Atlantean Trident Temple & Black Fire-Opal (`starryOpal` #36) Winged Guardian Dragon!
        ("material_create", {"name": "AbyssalReefFloor", "baseColor": [0.06, 0.14, 0.22, 1.0], "metallic": 0.08, "roughness": 0.28, "clearcoat": 0.60, "surfacePattern": "cobblestone", "patternScale": 0.52}),
        ("material_create", {"name": "BioluminescentBrainCoral", "baseColor": [0.14, 0.24, 0.34, 1.0], "metallic": 0.06, "roughness": 0.56, "surfacePattern": "bioluminescentCoral", "patternScale": 0.95}),
        ("material_create", {"name": "AtlantisVenetianMarble", "baseColor": [0.76, 0.84, 0.86, 1.0], "metallic": 0.04, "roughness": 0.24, "clearcoat": 0.55, "surfacePattern": "venetianPlaster", "patternScale": 0.85}),
        ("material_create", {"name": "AtlanteanOrichalcumGold", "baseColor": [0.98, 0.78, 0.28, 1.0], "metallic": 0.99, "roughness": 0.11, "surfacePattern": "hammeredMetal", "patternScale": 2.4}),
        ("material_create", {"name": "TridentAquaCrystal", "baseColor": [0.22, 0.96, 1.0, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [1.4, 7.2, 8.8]}),
        ("material_create", {"name": "BlackFireOpalDragon", "baseColor": [0.10, 0.14, 0.28, 1.0], "metallic": 0.34, "roughness": 0.06, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "iridescence": 0.92, "iridescenceThicknessNM": 520.0, "surfacePattern": "starryOpal", "patternScale": 1.65}),
        ("material_create", {"name": "DragonAmberFireEyes", "baseColor": [1.0, 0.72, 0.18, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [7.5, 3.8, 0.65]}),
        # Sunken Paved Sanctuary Seabed
        ("object_add_primitive", {"kind": "plane", "name": "AtlantisSeabed", "size": 140.0, "translation": [0.0, 0.0, -18.0], "material": "AbyssalReefFloor"}),
        # V6.8 HERO 1: Monumental Sunken Greco-Atlantean Circular Tholos Temple & Blazing Crystal Trident Altar!
        ("object_add_atlantis_temple", {"name": "PoseidonTridentTemple", "radius": 4.2, "height": 7.4, "translation": [-1.4, 0.0, -5.8], "rotationDegrees": [0.0, 16.0, 0.0], "marbleMaterial": "AtlantisVenetianMarble", "goldMaterial": "AtlanteanOrichalcumGold", "crystalMaterial": "TridentAquaCrystal"}),
        # V6.8 HERO 2: Winged Black Fire-Opal (`starryOpal` #36) Guardian Dragon Monument perched heroically on foreground right!
        ("object_add_guardian_dragon", {"name": "OpalGuardianDragon", "height": 3.55, "wingspan": 4.05, "translation": [2.75, 0.0, -1.2], "rotationDegrees": [0.0, -34.0, 0.0], "bodyMaterial": "BlackFireOpalDragon", "accentMaterial": "AtlanteanOrichalcumGold", "eyeMaterial": "DragonAmberFireEyes"}),
        # Self-Illuminated `bioluminescentCoral` (#34) Glowing Brain-Coral Reef Mounds casting real ray-traced cyan/magenta light!
        ("object_add_primitive", {"kind": "uvSphere", "name": "BioCoralMound_L1", "radius": 1.45, "translation": [-4.8, 0.55, 0.2], "scale": [1.3, 0.72, 1.1], "material": "BioluminescentBrainCoral"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "BioCoralMound_L2", "radius": 1.15, "translation": [-6.2, 0.40, -3.4], "scale": [1.2, 0.85, 1.2], "material": "BioluminescentBrainCoral"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "BioCoralMound_R1", "radius": 1.35, "translation": [6.0, 0.45, -3.2], "scale": [1.3, 0.78, 1.1], "material": "BioluminescentBrainCoral"}),
        ("object_add_coral_reef", {"name": "StaghornCoral_L", "height": 2.4, "spread": 2.0, "seed": 681, "translation": [-3.6, 0.0, 1.6], "coralMaterial": "BioluminescentBrainCoral", "tipMaterial": "TridentAquaCrystal"}),
        ("object_add_coral_reef", {"name": "StaghornCoral_R", "height": 2.2, "spread": 1.8, "seed": 689, "translation": [5.1, 0.0, 1.0], "coralMaterial": "BioluminescentBrainCoral", "tipMaterial": "DragonAmberFireEyes"}),
        # Deep Abyssal Ocean Lighting + Overhead Turquoise Sunbeam Caustic Key + Trident Crystal Core Light + Moonlight Teal LUT!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.008, 0.036, 0.068],
            "exposureStops": -0.25,
            "ambientIntensity": 0.16,
            "hdriRotationDegrees": 180.0,
            "hdriBackgroundBlur": 0.18,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AbyssalSunbeamShaft", "kind": "directional", "position": [10.0, 18.0, 4.0], "target": [0.0, 2.0, -4.0], "color": [0.36, 0.86, 1.0], "intensity": 4.4, "castsShadows": True}),
        ("object_add_light", {"name": "TridentAltarRadiance", "kind": "point", "position": [-1.4, 4.2, -5.8], "color": [0.22, 0.94, 1.0], "intensity": 42.0, "range": 16.0, "castsShadows": True}),
        ("object_add_light", {"name": "DragonWarmGoldKey", "kind": "area", "position": [5.2, 4.0, 4.2], "target": [2.2, 1.8, -0.8], "color": [1.0, 0.82, 0.56], "intensity": 18.0, "areaWidth": 2.6, "areaHeight": 2.2, "castsShadows": False}),
        # V6.0 `moonlightTeal` LUT + AgX + Abyssal Underwater Fog + 6-Point Starburst + Panavision Anamorphic Glare!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "moonlightTeal", "filmGrain": 0.11, "anamorphicGlare": 0.52, "chromaticAberration": 0.14, "vignetteIntensity": 0.28}),
        ("configure_atmosphere", {
            "fogDensity": 0.022,
            "fogColor": [0.02, 0.14, 0.24],
            "fogHeightFalloff": 0.04,
            "fogBaseHeight": 6.0,
            "fogStartDistance": 6.0,
            "fogMaxOpacity": 0.72
        }),
        ("object_add_camera", {"name": "AtlantisHeroCam", "position": [0.25, 2.45, 7.2], "target": [0.20, 2.55, -4.2], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "AtlantisHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 8.2, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("AtlantisBioluminescentTemple", calls)


def build_swiss_alpine_chalet_motorcycle():
    macpoly_path = os.path.join(EXAMPLES, "SwissAlpineChaletMotorcycle.macpoly")
    usdz_path = os.path.join(EXAMPLES, "SwissAlpineChaletMotorcycle.usdz")
    png_path = os.path.join(EXAMPLES, "SwissAlpineChaletMotorcycle.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "SwissAlpineChaletMotorcycle"}),
        # V6.9 49th Flagship Showcase (192 Native MCP Tools · 38 Built-In 3D Metal Shaders!)
        # Cozy Blue-Hour Swiss Alps Chalet featuring `stainedOakPlanks` (#38) carved alpine timber, snow-mantled eaves,
        # blazing hearth windows & a gleaming 1950s Café Racer Chrome Motorcycle with `quiltedLeather` (#37) saddle!
        ("material_create", {"name": "SnowyAlpineCobbles", "baseColor": [0.76, 0.82, 0.90, 1.0], "metallic": 0.0, "roughness": 0.42, "clearcoat": 0.45, "surfacePattern": "cobblestone", "patternScale": 0.72}),
        ("material_create", {"name": "SwissOakChaletTimber", "baseColor": [0.46, 0.24, 0.10, 1.0], "metallic": 0.0, "roughness": 0.44, "clearcoat": 0.22, "surfacePattern": "stainedOakPlanks", "patternScale": 0.72}),
        ("material_create", {"name": "AlpineSnowRoofMantle", "baseColor": [0.64, 0.68, 0.76, 1.0], "metallic": 0.0, "roughness": 0.64, "surfacePattern": "brick", "patternScale": 1.15}),
        ("material_create", {"name": "ChaletHearthGoldGlow", "baseColor": [1.0, 0.68, 0.22, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [4.4, 2.0, 0.42]}),
        ("material_create", {"name": "MotoQuiltedCognac", "baseColor": [0.44, 0.14, 0.05, 1.0], "metallic": 0.12, "roughness": 0.24, "clearcoat": 0.80, "clearcoatRoughness": 0.05, "surfacePattern": "quiltedLeather", "patternScale": 2.6}),
        ("material_create", {"name": "MirrorMotoChrome", "baseColor": [0.94, 0.96, 0.99, 1.0], "metallic": 0.99, "roughness": 0.06}),
        ("material_create", {"name": "VintageHeadlampTungsten", "baseColor": [1.0, 0.90, 0.62, 1.0], "metallic": 0.0, "roughness": 0.04, "emissive": [8.5, 6.2, 2.4]}),
        ("material_create", {"name": "GraniteAlpineCliff", "baseColor": [0.28, 0.30, 0.36, 1.0], "metallic": 0.04, "roughness": 0.82}),
        ("material_create", {"name": "AlpineSnowPeak", "baseColor": [0.92, 0.95, 1.0, 1.0], "metallic": 0.0, "roughness": 0.70}),
        ("material_create", {"name": "PineTrunkBark", "baseColor": [0.24, 0.14, 0.07, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "woodGrain", "patternScale": 2.2}),
        ("material_create", {"name": "EvergreenSpruce", "baseColor": [0.06, 0.20, 0.10, 1.0], "metallic": 0.0, "roughness": 0.74}),
        # Snow-Dusted Cobblestone Chalet Forecourt & Towering Distant Swiss Alps!
        ("object_add_primitive", {"kind": "plane", "name": "ChaletSnowForecourt", "size": 150.0, "translation": [0.0, 0.0, -22.0], "material": "SnowyAlpineCobbles"}),
        ("object_add_terrain", {"name": "MatterhornBackdrop_L", "style": "alpinePeaks", "width": 44.0, "depth": 28.0, "maxHeight": 16.0, "resolution": 56, "seed": 691, "translation": [-18.0, -0.4, -34.0], "valleyMaterial": "AlpineSnowPeak", "rockMaterial": "GraniteAlpineCliff", "snowMaterial": "AlpineSnowPeak"}),
        ("object_add_terrain", {"name": "MatterhornBackdrop_R", "style": "alpinePeaks", "width": 46.0, "depth": 28.0, "maxHeight": 17.5, "resolution": 56, "seed": 697, "translation": [19.0, -0.4, -36.0], "valleyMaterial": "AlpineSnowPeak", "rockMaterial": "GraniteAlpineCliff", "snowMaterial": "AlpineSnowPeak"}),
        # V6.9 HERO 1: Cozy Carved-Timber Swiss Mountain Chalet glowing warmly in the alpine twilight!
        ("object_add_swiss_chalet", {"name": "ZermattTimberChalet", "width": 8.4, "depth": 7.2, "height": 6.6, "translation": [-2.6, 0.0, -6.2], "rotationDegrees": [0.0, 20.0, 0.0], "timberMaterial": "SwissOakChaletTimber", "roofStoneMaterial": "AlpineSnowRoofMantle", "windowMaterial": "ChaletHearthGoldGlow"}),
        # V6.9 HERO 2: Gleaming 1950s Café Racer Chrome Motorcycle parked heroically on the snowy forecourt!
        ("object_add_vintage_motorcycle", {"name": "AlpineCafeRacer", "length": 2.85, "height": 1.48, "translation": [2.45, 0.0, 4.35], "rotationDegrees": [0.0, -56.0, 0.0], "bodyMaterial": "MotoQuiltedCognac", "chromeMaterial": "MirrorMotoChrome", "lampMaterial": "VintageHeadlampTungsten"}),
        # Flanking Alpine Spruces & Glowing Wrought-Iron Street Lantern Post!
        ("object_add_lantern_post", {"name": "ChaletDriveLantern", "height": 3.6, "translation": [4.45, 0.0, -1.2], "metalMaterial": "MirrorMotoChrome", "glassMaterial": "ChaletHearthGoldGlow"}),
        ("object_add_procedural_tree", {"name": "AlpineSpruce_L", "height": 6.8, "trunkRadius": 0.22, "branchDepth": 2, "seed": 692, "translation": [-8.4, 0.0, -5.8], "barkMaterial": "PineTrunkBark", "foliageMaterial": "EvergreenSpruce"}),
        ("object_add_procedural_tree", {"name": "AlpineSpruce_R", "height": 6.4, "trunkRadius": 0.20, "branchDepth": 2, "seed": 695, "translation": [7.2, 0.0, -7.8], "barkMaterial": "PineTrunkBark", "foliageMaterial": "EvergreenSpruce"}),
        # Arctic Aurora Borealis Twilight Sky + Warm Chalet Hearth Spill + Motorcycle Headlamp + Cool Alpine Moonlight!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.008, 0.016, 0.036],
            "exposureStops": -0.45,
            "ambientIntensity": 0.18,
            "hdriRotationDegrees": 210.0,
            "hdriBackgroundBlur": 0.01,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AlpineMoonKey", "kind": "directional", "position": [-14.0, 14.0, 10.0], "target": [0.0, 2.0, -4.0], "color": [0.64, 0.80, 1.0], "intensity": 3.0, "castsShadows": True}),
        ("object_add_light", {"name": "ChaletHearthSpill", "kind": "point", "position": [-1.2, 2.6, -1.8], "color": [1.0, 0.68, 0.26], "intensity": 26.0, "range": 15.0, "castsShadows": True}),
        ("object_add_light", {"name": "MotoChromeRim", "kind": "area", "position": [5.2, 3.0, 7.6], "target": [2.2, 0.9, 4.2], "color": [1.0, 0.86, 0.68], "intensity": 18.0, "areaWidth": 2.4, "areaHeight": 1.8, "castsShadows": False}),
        # Kodak 2383 + AgX + 6-Point Starburst Headlamp Flare + Crisp Alpine Evening Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.12, "anamorphicGlare": 0.46, "chromaticAberration": 0.10, "vignetteIntensity": 0.26}),
        ("configure_atmosphere", {
            "fogDensity": 0.009,
            "fogColor": [0.06, 0.12, 0.22],
            "fogHeightFalloff": 0.07,
            "fogBaseHeight": 3.0,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.52
        }),
        ("object_add_camera", {"name": "ChaletMotoHeroCam", "position": [1.25, 2.30, 11.4], "target": [-0.35, 2.55, -5.0], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ChaletMotoHeroCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 7.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("SwissAlpineChaletMotorcycle", calls)


def build_taj_mahal_alpenglow_palace():
    macpoly_path = os.path.join(EXAMPLES, "TajMahalAlpenglowPalace.macpoly")
    usdz_path = os.path.join(EXAMPLES, "TajMahalAlpenglowPalace.usdz")
    png_path = os.path.join(EXAMPLES, "TajMahalAlpenglowPalace.png")
    calls = [
        ("scene_new", {"template": "empty", "name": "TajMahalAlpenglowPalace"}),
        # V7.0 50TH FLAGSHIP SHOWCASE GRAND MILESTONE!! (200 Native MCP Tools · 40 Built-In 3D Metal Shaders · 12 Procedural HDRI Sky Domes!)
        # Rose-Gold Alpenglow Dawn (`alpineDawn` #11) illuminating a monumental Carrara Marble & `cloisonneEnamel` (#39)
        # Taj Mahal Pavilion reflected symmetrically across a rippled turquoise Charbagh Reflecting Pool,
        # with foreground `celestialStarfield` (#40) Lapis Vault Plinth bearing the Imperial Coronation Crown!
        ("material_create", {"name": "PalaceRedSandstoneCourtyard", "baseColor": [0.58, 0.26, 0.18, 1.0], "metallic": 0.0, "roughness": 0.56, "surfacePattern": "moroccanZellige", "patternScale": 0.55}),
        ("material_create", {"name": "MakranaWhiteMarble", "baseColor": [0.96, 0.94, 0.91, 1.0], "metallic": 0.02, "roughness": 0.18, "clearcoat": 0.72, "clearcoatRoughness": 0.06, "surfacePattern": "marble", "patternScale": 0.55}),
        ("material_create", {"name": "Mughal24kGoldFinial", "baseColor": [0.99, 0.80, 0.28, 1.0], "metallic": 0.99, "roughness": 0.09, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "SanctuaryDawnIwanGlow", "baseColor": [1.0, 0.74, 0.30, 1.0], "metallic": 0.0, "roughness": 0.06, "emissive": [4.2, 2.0, 0.55]}),
        ("material_create", {"name": "MingCloisonnePlinth", "baseColor": [0.05, 0.46, 0.56, 1.0], "metallic": 0.34, "roughness": 0.10, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "surfacePattern": "cloisonneEnamel", "patternScale": 1.45}),
        ("material_create", {"name": "CelestialLapisCushion", "baseColor": [0.04, 0.09, 0.30, 1.0], "metallic": 0.24, "roughness": 0.08, "clearcoat": 1.0, "surfacePattern": "celestialStarfield", "patternScale": 1.8}),
        ("material_create", {"name": "CrownRubyDiamondFire", "baseColor": [0.96, 0.12, 0.22, 1.0], "metallic": 0.0, "roughness": 0.02, "transmission": 0.94, "ior": 2.25, "dispersion": 0.45, "emissive": [1.6, 0.24, 0.36]}),
        ("material_create", {"name": "CharbaghPoolWater", "baseColor": [0.02, 0.18, 0.28, 1.0], "metallic": 0.16, "roughness": 0.025, "clearcoat": 1.0, "clearcoatRoughness": 0.012, "surfacePattern": "waterRipples", "patternScale": 0.48}),
        ("material_create", {"name": "CypressBark", "baseColor": [0.24, 0.14, 0.08, 1.0], "metallic": 0.0, "roughness": 0.84}),
        ("material_create", {"name": "GardenCypressFoliage", "baseColor": [0.06, 0.24, 0.10, 1.0], "metallic": 0.0, "roughness": 0.72}),
        # Grand Charbagh Palace Courtyard Floor!
        ("object_add_primitive", {"kind": "plane", "name": "CharbaghCourtyardFloor", "size": 160.0, "translation": [0.0, 0.0, -20.0], "material": "PalaceRedSandstoneCourtyard"}),
        # V7.0 HERO 1: Monumental White-Marble Taj Mahal Onion-Dome Mausoleum Pavilion & 4 Minarets!
        ("object_add_taj_mahal", {"name": "GrandTajMahal", "width": 14.5, "height": 11.8, "translation": [0.0, 0.0, -14.5], "marbleMaterial": "MakranaWhiteMarble", "goldMaterial": "Mughal24kGoldFinial", "windowMaterial": "SanctuaryDawnIwanGlow"}),
        # V7.0 TOOL #199: Marble-Rimmed Rippled Charbagh Reflecting Pool mirroring the Taj Mahal domes!
        ("scene_create_reflection_pool", {"targetObject": "GrandTajMahal", "width": 5.2, "length": 11.5, "waterMaterial": "CharbaghPoolWater", "rimMaterial": "MakranaWhiteMarble"}),
        # Foreground Left Ming Cloisonné (#39) Exhibition Pedestal crowned with the 24k Gold Imperial Coronation Crown (`object_add_royal_crown`) on a self-illuminated `celestialStarfield` (#40) Lapis Cushion!
        ("object_add_primitive", {"kind": "cylinder", "name": "CloisonneCrownPedestal", "radius": 0.76, "height": 0.78, "segments": 16, "translation": [-2.75, 0.39, 2.75], "material": "MingCloisonnePlinth"}),
        ("object_add_royal_crown", {"name": "SovereignCoronationCrown", "radius": 0.50, "height": 0.72, "translation": [-2.75, 0.78, 2.75], "rotationDegrees": [0.0, 26.0, 0.0], "velvetMaterial": "CelestialLapisCushion", "goldMaterial": "Mughal24kGoldFinial", "jewelMaterial": "CrownRubyDiamondFire"}),
        # Flanking Symmetrical Charbagh Garden Cypresses & Glowing Bronze Garden Lanterns!
        ("object_add_lantern_post", {"name": "PoolLantern_L", "height": 3.2, "translation": [-3.8, 0.0, -1.8], "metalMaterial": "Mughal24kGoldFinial", "glassMaterial": "SanctuaryDawnIwanGlow"}),
        ("object_add_lantern_post", {"name": "PoolLantern_R", "height": 3.2, "translation": [3.8, 0.0, -1.8], "metalMaterial": "Mughal24kGoldFinial", "glassMaterial": "SanctuaryDawnIwanGlow"}),
        ("object_add_procedural_tree", {"name": "CharbaghCypress_L1", "height": 4.8, "trunkRadius": 0.14, "branchDepth": 2, "seed": 701, "translation": [-5.8, 0.0, -4.5], "barkMaterial": "CypressBark", "foliageMaterial": "GardenCypressFoliage"}),
        ("object_add_procedural_tree", {"name": "CharbaghCypress_R1", "height": 4.8, "trunkRadius": 0.14, "branchDepth": 2, "seed": 703, "translation": [5.8, 0.0, -4.5], "barkMaterial": "CypressBark", "foliageMaterial": "GardenCypressFoliage"}),
        ("object_add_procedural_tree", {"name": "CharbaghCypress_L2", "height": 5.2, "trunkRadius": 0.15, "branchDepth": 2, "seed": 707, "translation": [-6.4, 0.0, -10.0], "barkMaterial": "CypressBark", "foliageMaterial": "GardenCypressFoliage"}),
        ("object_add_procedural_tree", {"name": "CharbaghCypress_R2", "height": 5.2, "trunkRadius": 0.15, "branchDepth": 2, "seed": 709, "translation": [6.4, 0.0, -10.0], "barkMaterial": "CypressBark", "foliageMaterial": "GardenCypressFoliage"}),
        # V7.0 1024x512 Rose-Gold Himalayan Alpenglow Dawn HDRI Sky Dome (`alpineDawn`) + Warm Dawn Sun Key + Crown Spotlight!
        ("environment_set", {
            "preset": "alpineDawn",
            "backgroundColor": [0.54, 0.30, 0.36],
            "exposureStops": -0.42,
            "ambientIntensity": 0.36,
            "hdriRotationDegrees": 12.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AlpenglowDawnSun", "kind": "directional", "position": [22.0, 10.5, -14.0], "target": [0.0, 4.0, -14.0], "color": [1.0, 0.78, 0.56], "intensity": 5.8, "castsShadows": True}),
        ("object_add_light", {"name": "CrownKeySoftbox", "kind": "area", "position": [-0.6, 3.2, 6.2], "target": [-2.65, 1.3, 3.85], "color": [1.0, 0.90, 0.74], "intensity": 14.0, "areaWidth": 2.0, "areaHeight": 1.6, "castsShadows": False}),
        ("object_add_light", {"name": "DawnRoseSkyFill", "kind": "area", "position": [-12.0, 8.0, 8.0], "target": [0.0, 4.0, -12.0], "color": [0.92, 0.68, 0.84], "intensity": 18.0, "areaWidth": 6.0, "areaHeight": 4.0, "castsShadows": False}),
        # V6.0 `goldenHour` LUT + AgX + 6-Point Starburst Optical Diffraction + Soft Alpenglow Morning Mist!
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "goldenHour", "filmGrain": 0.10, "anamorphicGlare": 0.44, "chromaticAberration": 0.08, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.008,
            "fogColor": [0.82, 0.54, 0.48],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.4,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.48
        }),
        ("object_add_camera", {"name": "TajAlpenglowCam", "position": [-0.65, 2.35, 8.4], "target": [-0.25, 3.35, -13.5], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "TajAlpenglowCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 12.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("TajMahalAlpenglowPalace", calls)


def build_golden_gate_twilight_bay():
    """Example 51 (V7.1): Golden Gate Twilight Bay — 204 Native MCP Tools · 42 Built-In 3D Shaders · Universal 3x Voronoi Bump Speedup!
    Showcases V7.0 `imperialTwilight` (#12) 1024px indigo-copper twilight sky, vermilion Art-Deco Twin-Tower Suspension Bridge,
    V7.1 Shader #41 `patinaCopper` (verdigris oxidized bronze), V7.1 Shader #42 `japaneseSeigaiha` (Edo gold-indigo silk wave),
    V7.1 `object_add_crystal_fountain`, V7.1 `scene_duplicate_along_line` harbor lanterns, Luxury Sailing Yacht & Coastal Lighthouse!"""
    macpoly_path = os.path.join(EXAMPLES, "GoldenGateTwilightBay.macpoly")
    usdz_path = os.path.join(EXAMPLES, "GoldenGateTwilightBay.usdz")
    png_path = os.path.join(EXAMPLES, "GoldenGateTwilightBay.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "GoldenGateTwilightBay"}),
        # V7.1 Shader #41: Verdigris Patinated Copper & Oxidized Bronze!
        ("material_create", {"name": "VerdigrisBronze", "baseColor": [0.74, 0.42, 0.22, 1.0], "metallic": 0.72, "roughness": 0.36, "clearcoat": 0.15, "surfacePattern": "patinaCopper", "patternScale": 1.4}),
        # V7.1 Shader #42: Edo Seigaiha Gold-and-Indigo Wave Silk Brocade!
        ("material_create", {"name": "EdoSeigaihaGold", "baseColor": [0.06, 0.14, 0.36, 1.0], "metallic": 0.42, "roughness": 0.24, "clearcoat": 0.40, "surfacePattern": "japaneseSeigaiha", "patternScale": 1.6}),
        # International Orange Art-Deco Bridge Steel & Brushed Suspension Cables
        ("material_create", {"name": "GoldenGateVermilion", "baseColor": [0.76, 0.16, 0.08, 1.0], "metallic": 0.58, "roughness": 0.30, "clearcoat": 0.45, "surfacePattern": "brushedMetal", "patternScale": 1.2}),
        ("material_create", {"name": "SteelSuspensionCable", "baseColor": [0.80, 0.82, 0.86, 1.0], "metallic": 0.94, "roughness": 0.20, "surfacePattern": "brushedMetal", "patternScale": 2.4}),
        ("material_create", {"name": "BridgeDeckAsphalt", "baseColor": [0.10, 0.11, 0.13, 1.0], "metallic": 0.05, "roughness": 0.62}),
        # Shimmering Rippled Twilight Bay Ocean
        ("material_create", {"name": "TwilightBayWater", "baseColor": [0.03, 0.08, 0.16, 1.0], "metallic": 0.16, "roughness": 0.04, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "surfacePattern": "waterRipples", "patternScale": 0.45}),
        # Granite Harbor Promenade & Cobblestone Quay
        ("material_create", {"name": "HarborCobblestone", "baseColor": [0.34, 0.33, 0.32, 1.0], "metallic": 0.04, "roughness": 0.44, "clearcoat": 0.32, "clearcoatRoughness": 0.14, "surfacePattern": "cobblestone", "patternScale": 0.85}),
        ("material_create", {"name": "CarvedGranite", "baseColor": [0.72, 0.70, 0.66, 1.0], "metallic": 0.02, "roughness": 0.42, "surfacePattern": "marble", "patternScale": 0.8}),
        ("material_create", {"name": "PolishedBrass", "baseColor": [0.96, 0.76, 0.28, 1.0], "metallic": 0.98, "roughness": 0.14}),
        # Illuminated Crystal Fountain Water & Warm Harbor Lantern Glow
        ("material_create", {"name": "AquaticCrystalGlow", "baseColor": [0.16, 0.82, 0.96, 1.0], "metallic": 0.0, "roughness": 0.05, "transmission": 0.78, "ior": 1.38, "emissive": [0.18, 0.88, 1.0], "emissiveStrength": 1.65}),
        ("material_create", {"name": "WarmHarborLantern", "baseColor": [1.0, 0.84, 0.48, 1.0], "metallic": 0.0, "roughness": 0.18, "emissive": [1.0, 0.68, 0.24], "emissiveStrength": 8.5}),
        ("material_create", {"name": "YachtHullWhite", "baseColor": [0.95, 0.95, 0.94, 1.0], "metallic": 0.08, "roughness": 0.14, "clearcoat": 0.9}),
        ("material_create", {"name": "YachtSailCream", "baseColor": [0.98, 0.94, 0.84, 1.0], "metallic": 0.0, "roughness": 0.55, "subsurface": 0.45, "subsurfaceColor": [1.0, 0.82, 0.54]}),
        ("material_create", {"name": "DarkSlateHill", "baseColor": [0.10, 0.12, 0.15, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "crackedEarth", "patternScale": 0.28}),

        # Wide Rippled Twilight Bay Ocean + Foreground Granite Harbor Quay
        ("object_add_primitive", {"kind": "plane", "name": "TwilightBayOcean", "size": 160.0, "translation": [0.0, 0.0, -32.0], "material": "TwilightBayWater"}),
        ("object_add_primitive", {"kind": "cube", "name": "HarborPromenadeDeck", "size": 1.0, "translation": [0.0, -0.35, 6.2], "scale": [26.0, 0.85, 8.2], "material": "HarborCobblestone"}),
        ("object_add_primitive", {"kind": "cube", "name": "PromenadeSeawallCap", "size": 1.0, "translation": [0.0, 0.11, 2.25], "scale": [26.0, 0.16, 0.55], "material": "CarvedGranite"}),

        # Distant Marin Headlands Silhouettes flanking the Bridge Towers
        ("object_add_primitive", {"kind": "uvSphere", "name": "HeadlandLeft", "radius": 1.0, "translation": [-26.0, -2.5, -36.0], "scale": [18.0, 7.2, 11.0], "material": "DarkSlateHill"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "HeadlandRight", "radius": 1.0, "translation": [27.0, -2.8, -38.0], "scale": [19.0, 6.5, 11.0], "material": "DarkSlateHill"}),

        # Iconic Midground Centerpiece: Art-Deco Twin-Tower Suspension Bridge across the Twilight Bay!
        ("object_add_suspension_bridge", {
            "name": "GoldenGateBridge",
            "span": 34.0,
            "towerHeight": 9.6,
            "steelMaterial": "GoldenGateVermilion",
            "deckMaterial": "BridgeDeckAsphalt",
            "lampMaterial": "WarmHarborLantern",
            "translation": [0.0, 0.0, -23.5],
            "rotationDegrees": [0.0, -4.0, 0.0]
        }),

        # Left Foreground Hero: Imperial Harbor Pavilion Gate in Verdigris Patina Copper (#41) + Edo Seigaiha Gold-Indigo Wave (#42)!
        ("object_add_imperial_gate", {
            "name": "VerdigrisHarborGate",
            "width": 4.2,
            "height": 4.0,
            "pillarMaterial": "VerdigrisBronze",
            "roofMaterial": "EdoSeigaihaGold",
            "lanternMaterial": "WarmHarborLantern",
            "translation": [-4.4, 0.08, 4.3],
            "rotationDegrees": [0.0, 26.0, 0.0]
        }),

        # Right Foreground Hero: V7.1 Illuminated Tiered Crystal Fountain!
        ("object_add_crystal_fountain", {
            "name": "HarborCrystalFountain",
            "radius": 1.85,
            "height": 2.85,
            "stoneMaterial": "VerdigrisBronze",
            "brassMaterial": "PolishedBrass",
            "waterMaterial": "AquaticCrystalGlow",
            "translation": [3.5, 0.08, 4.5]
        }),

        # Mid-Bay Luxury Sailing Yacht gliding past the shimmering bridge reflection
        ("object_add_sailing_yacht", {
            "name": "TwilightBayYacht",
            "length": 5.2,
            "hullMaterial": "YachtHullWhite",
            "mastMaterial": "SteelSuspensionCable",
            "sailMaterial": "YachtSailCream",
            "translation": [-0.8, 0.02, -11.5],
            "rotationDegrees": [0.0, 56.0, 0.0]
        }),

        # Distant Point Bonita Lighthouse on the right headland
        ("object_add_lighthouse", {
            "name": "BayBeaconLighthouse",
            "height": 6.4,
            "whiteMaterial": "CarvedGranite",
            "redMaterial": "GoldenGateVermilion",
            "beaconMaterial": "WarmHarborLantern",
            "translation": [14.5, 0.1, -29.0]
        }),

        # Linear Colonnade of Warm Promenade Bollard Lanterns via V7.1 `scene_duplicate_along_line`!
        ("object_add_primitive", {"kind": "cylinder", "name": "QuayBollardBase", "radius": 0.13, "height": 0.92, "translation": [-8.0, 0.56, 2.35], "material": "VerdigrisBronze"}),
        ("scene_duplicate_along_line", {"object": "QuayBollardBase", "count": 5, "start": [-5.2, 0.56, 2.35], "end": [6.8, 0.56, 2.35], "namePrefix": "HarborPost"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "QuayLanternOrb", "radius": 0.15, "translation": [-8.0, 1.08, 2.35], "material": "WarmHarborLantern"}),
        ("scene_duplicate_along_line", {"object": "QuayLanternOrb", "count": 5, "start": [-5.2, 1.08, 2.35], "end": [6.8, 1.08, 2.35], "namePrefix": "HarborGlow"}),

        # V7.0 `imperialTwilight` (#12) 1024x512 Indigo & Copper Dusk Sky with Crescent Moon + Pinpoint Stars!
        ("environment_set", {
            "preset": "imperialTwilight",
            "backgroundColor": [0.06, 0.08, 0.18],
            "exposureStops": -0.35,
            "ambientIntensity": 0.28,
            "hdriRotationDegrees": 18.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        # Warm Sunset Rim + Bridge Tower Accent Uplights + Fountain Soft Key
        ("object_add_light", {"name": "TwilightCopperHorizon", "kind": "directional", "position": [-26.0, 7.5, -22.0], "target": [0.0, 3.0, -10.0], "color": [1.0, 0.58, 0.30], "intensity": 4.2, "castsShadows": True}),
        ("object_add_light", {"name": "BridgeTowerGlowLeft", "kind": "point", "position": [-8.5, 5.5, -21.0], "color": [1.0, 0.66, 0.30], "intensity": 120.0, "castsShadows": False}),
        ("object_add_light", {"name": "BridgeTowerGlowRight", "kind": "point", "position": [8.5, 5.5, -21.0], "color": [1.0, 0.66, 0.30], "intensity": 120.0, "castsShadows": False}),
        ("object_add_light", {"name": "FountainAquaFill", "kind": "point", "position": [3.5, 2.6, 4.3], "color": [0.24, 0.88, 1.0], "intensity": 16.0, "castsShadows": False}),
        ("object_add_light", {"name": "GateWarmKey", "kind": "area", "position": [-1.2, 3.6, 8.5], "target": [-4.0, 2.0, 4.0], "color": [1.0, 0.82, 0.56], "intensity": 16.0, "areaWidth": 2.4, "areaHeight": 1.8, "castsShadows": False}),
        # AgX + Kodak 2383 Cinema Print + Anamorphic Glare + Soft Bay Dusk Haze
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.10, "anamorphicGlare": 0.46, "chromaticAberration": 0.08, "vignetteIntensity": 0.24}),
        ("configure_atmosphere", {
            "fogDensity": 0.0085,
            "fogColor": [0.18, 0.16, 0.28],
            "fogHeightFalloff": 0.09,
            "fogBaseHeight": 2.2,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.48
        }),
        ("object_add_camera", {"name": "TwilightBayCam", "position": [-0.30, 2.55, 13.0], "target": [-0.15, 2.35, -14.0], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "TwilightBayCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 14.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("GoldenGateTwilightBay", calls)


def build_dutch_windmill_tulip_canals():
    """Example 52 (V7.2): Dutch Windmill & Tulip Canals — 208 Native MCP Tools · 44 Built-In 3D Shaders · 14 Procedural HDRI Domes!
    Showcases V7.2 `tropicalLagoon` (#13) 1024px azure cumulus sky, V7.1 `object_add_dutch_windmill`,
    V7.2 Shader #44 `crystalWaterCaustics` (6th self-illuminated shader!) shimmering turquoise canal water,
    V7.2 `object_add_roman_aqueduct` in V7.2 Shader #43 `sandstoneCarving`, and vibrant crimson/gold/violet
    V7.2 `object_add_tulip_bed` fields arrayed symmetrically via V7.2 `scene_create_boulevard`!"""
    macpoly_path = os.path.join(EXAMPLES, "DutchWindmillTulipCanals.macpoly")
    usdz_path = os.path.join(EXAMPLES, "DutchWindmillTulipCanals.usdz")
    png_path = os.path.join(EXAMPLES, "DutchWindmillTulipCanals.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "DutchWindmillTulipCanals"}),
        # V7.2 Shader #44 (6th Self-Illuminated Shader!): Lagoon Caustic Canal Water!
        ("material_create", {"name": "CausticCanalWater", "baseColor": [0.03, 0.36, 0.48, 1.0], "metallic": 0.14, "roughness": 0.04, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "surfacePattern": "crystalWaterCaustics", "patternScale": 0.95}),
        # V7.2 Shader #43: Petra Rose-Gold Carved Sandstone for the Roman Aqueduct!
        ("material_create", {"name": "AqueductSandstone", "baseColor": [0.84, 0.56, 0.38, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "sandstoneCarving", "patternScale": 0.75}),
        ("material_create", {"name": "AqueductKeystone", "baseColor": [0.90, 0.80, 0.64, 1.0], "metallic": 0.02, "roughness": 0.54, "surfacePattern": "brick", "patternScale": 1.1}),
        # Dutch Windmill Materials: Thatched/Brick Smock Tower, Dark Timber Gallery, Crisp Linen Sails
        ("material_create", {"name": "WindmillThatchBody", "baseColor": [0.56, 0.36, 0.22, 1.0], "metallic": 0.0, "roughness": 0.82, "surfacePattern": "wovenRattan", "patternScale": 1.8}),
        ("material_create", {"name": "WindmillOakTimber", "baseColor": [0.22, 0.13, 0.07, 1.0], "metallic": 0.0, "roughness": 0.60, "surfacePattern": "stainedOakPlanks", "patternScale": 1.4}),
        ("material_create", {"name": "WindmillLinenSail", "baseColor": [0.95, 0.92, 0.85, 1.0], "metallic": 0.0, "roughness": 0.52, "surfacePattern": "venetianPlaster", "patternScale": 1.2}),
        # Pastoral Canal Banks, Rich Soil, Emerald Stems & Vibrant Crimson / Gold / Violet Tulips!
        ("material_create", {"name": "DutchMeadowGrass", "baseColor": [0.18, 0.48, 0.14, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "emeraldMoss", "patternScale": 0.55}),
        ("material_create", {"name": "CanalStoneWall", "baseColor": [0.44, 0.42, 0.38, 1.0], "metallic": 0.0, "roughness": 0.70, "surfacePattern": "cobblestone", "patternScale": 1.2}),
        ("material_create", {"name": "GardenSoil", "baseColor": [0.18, 0.12, 0.08, 1.0], "metallic": 0.0, "roughness": 0.90}),
        ("material_create", {"name": "TulipFoliage", "baseColor": [0.12, 0.48, 0.14, 1.0], "metallic": 0.0, "roughness": 0.52, "subsurface": 0.28, "subsurfaceColor": [0.35, 0.80, 0.20]}),
        ("material_create", {"name": "TulipCrimson", "baseColor": [0.90, 0.08, 0.16, 1.0], "metallic": 0.0, "roughness": 0.30, "clearcoat": 0.22}),
        ("material_create", {"name": "TulipSunGold", "baseColor": [1.00, 0.80, 0.06, 1.0], "metallic": 0.0, "roughness": 0.28, "clearcoat": 0.22}),
        ("material_create", {"name": "TulipRoyalViolet", "baseColor": [0.62, 0.16, 0.88, 1.0], "metallic": 0.0, "roughness": 0.30, "clearcoat": 0.22}),

        # Central Shimmering Caustic Canal + Flanking Emerald Meadow Banks
        ("object_add_primitive", {"kind": "plane", "name": "TulipCanalWater", "size": 140.0, "translation": [0.0, 0.0, -18.0], "material": "CausticCanalWater"}),
        ("object_add_primitive", {"kind": "cube", "name": "LeftCanalMeadow", "size": 1.0, "translation": [-14.0, -0.05, -8.0], "scale": [21.5, 0.65, 56.0], "material": "DutchMeadowGrass"}),
        ("object_add_primitive", {"kind": "cube", "name": "RightCanalMeadow", "size": 1.0, "translation": [14.0, -0.05, -8.0], "scale": [21.5, 0.65, 56.0], "material": "DutchMeadowGrass"}),
        ("object_add_primitive", {"kind": "cube", "name": "LeftCanalQuay", "size": 1.0, "translation": [-3.18, 0.02, -8.0], "scale": [0.32, 0.62, 56.0], "material": "CanalStoneWall"}),
        ("object_add_primitive", {"kind": "cube", "name": "RightCanalQuay", "size": 1.0, "translation": [3.18, 0.02, -8.0], "scale": [0.32, 0.62, 56.0], "material": "CanalStoneWall"}),

        # Rolling Emerald Countryside Hills framing the Valley Horizon behind the Roman Aqueduct
        ("object_add_primitive", {"kind": "uvSphere", "name": "PastoralHillLeft", "radius": 1.0, "translation": [-26.0, -3.5, -40.0], "scale": [26.0, 9.5, 14.0], "material": "DutchMeadowGrass"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "PastoralHillCenter", "radius": 1.0, "translation": [2.0, -4.5, -45.0], "scale": [32.0, 8.8, 14.0], "material": "DutchMeadowGrass"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "PastoralHillRight", "radius": 1.0, "translation": [30.0, -3.2, -39.0], "scale": [25.0, 9.8, 14.0], "material": "DutchMeadowGrass"}),

        # Hero Center-Left Landmark: V7.1 Dutch Smock Windmill overlooking the Canal!
        ("object_add_dutch_windmill", {
            "name": "KinderdijkWindmill",
            "height": 7.2,
            "sailSpan": 5.8,
            "towerMaterial": "WindmillThatchBody",
            "timberMaterial": "WindmillOakTimber",
            "canvasMaterial": "WindmillLinenSail",
            "translation": [-6.0, 0.25, -4.4],
            "rotationDegrees": [0.0, 26.0, 0.0]
        }),
        # Companion Distant Windmill on the right horizon
        ("object_add_dutch_windmill", {
            "name": "DistantMeadowWindmill",
            "height": 6.0,
            "sailSpan": 4.8,
            "towerMaterial": "WindmillThatchBody",
            "timberMaterial": "WindmillOakTimber",
            "canvasMaterial": "WindmillLinenSail",
            "translation": [9.4, 0.25, -14.5],
            "rotationDegrees": [0.0, -32.0, 0.0]
        }),

        # Monumental Mid-Background: V7.2 Two-Tier Roman Pont-du-Gard Aqueduct in Petra Carved Sandstone (#43)!
        ("object_add_roman_aqueduct", {
            "name": "ValleyRomanAqueduct",
            "length": 28.0,
            "height": 7.4,
            "arches": 5,
            "stoneMaterial": "AqueductSandstone",
            "trimMaterial": "AqueductKeystone",
            "waterMaterial": "CausticCanalWater",
            "translation": [1.5, 0.0, -21.0],
            "rotationDegrees": [0.0, -6.0, 0.0]
        }),

        # Charming Foreground Arched Canal Footbridge connecting the Tulip Banks
        ("object_add_arched_bridge", {
            "name": "CanalStoneBridge",
            "span": 6.8,
            "width": 1.85,
            "archRise": 1.35,
            "material": "AqueductKeystone",
            "translation": [0.0, 0.16, -7.2],
            "rotationDegrees": [0.0, 0.0, 0.0]
        }),

        # Vibrant Foreground & Midground Dutch Tulip Boulevards (Crimson, Sun-Gold & Royal-Violet Stripes) via V7.2 `scene_create_boulevard`!
        ("object_add_tulip_bed", {
            "name": "CrimsonTulipSource",
            "width": 2.4,
            "depth": 1.45,
            "rows": 3,
            "soilMaterial": "GardenSoil",
            "stemMaterial": "TulipFoliage",
            "petalMaterial": "TulipCrimson",
            "translation": [-4.65, 0.26, 6.2]
        }),
        ("scene_create_boulevard", {"object": "CrimsonTulipSource", "pairs": 4, "halfWidth": 4.65, "startZ": 5.8, "stepZ": -2.4, "y": 0.26, "namePrefix": "CrimsonTulips"}),
        ("object_add_tulip_bed", {
            "name": "GoldTulipSource",
            "width": 2.4,
            "depth": 1.45,
            "rows": 3,
            "soilMaterial": "GardenSoil",
            "stemMaterial": "TulipFoliage",
            "petalMaterial": "TulipSunGold",
            "translation": [7.35, 0.26, 6.2]
        }),
        ("scene_create_boulevard", {"object": "GoldTulipSource", "pairs": 4, "halfWidth": 7.35, "startZ": 5.8, "stepZ": -2.4, "y": 0.26, "namePrefix": "GoldTulips"}),
        ("object_add_tulip_bed", {
            "name": "VioletTulipSource",
            "width": 2.4,
            "depth": 1.45,
            "rows": 3,
            "soilMaterial": "GardenSoil",
            "stemMaterial": "TulipFoliage",
            "petalMaterial": "TulipRoyalViolet",
            "translation": [10.05, 0.26, 6.2]
        }),
        ("scene_create_boulevard", {"object": "VioletTulipSource", "pairs": 3, "halfWidth": 10.05, "startZ": 5.8, "stepZ": -2.4, "y": 0.26, "namePrefix": "VioletTulips"}),

        # V7.2 `tropicalLagoon` (#13) 1024x512 Sunlit Azure Cumulus Sky Dome!
        ("environment_set", {
            "preset": "tropicalLagoon",
            "backgroundColor": [0.28, 0.66, 0.98],
            "exposureStops": -0.45,
            "ambientIntensity": 0.34,
            "hdriRotationDegrees": -18.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "DutchMorningSun", "kind": "directional", "position": [18.0, 15.0, 10.0], "target": [-2.0, 2.5, -6.0], "color": [1.0, 0.93, 0.78], "intensity": 5.4, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "fujiVelvia", "filmGrain": 0.08, "anamorphicGlare": 0.26, "chromaticAberration": 0.05, "vignetteIntensity": 0.16}),
        ("configure_atmosphere", {
            "fogDensity": 0.005,
            "fogColor": [0.68, 0.84, 0.96],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.8,
            "fogStartDistance": 18.0,
            "fogMaxOpacity": 0.36
        }),
        ("object_add_camera", {"name": "DutchCanalCam", "position": [0.45, 2.95, 13.6], "target": [-0.55, 2.85, -9.5], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "DutchCanalCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 14.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("DutchWindmillTulipCanals", calls)


def build_cyber_rain_storm_skyline():
    """Example 53 (V7.3): Cyber Rainstorm Skyline — 212 Native MCP Tools · 46 Built-In 3D Shaders · 14 Procedural HDRI Domes!
    Showcases V7.2 `cyberRainStorm` (#14) 1024px Blade-Runner neon lightning sky dome, V7.3 `object_add_cyber_monorail`
    armored in V7.3 Shader #46 `brushedTitaniumHex` gliding over a rain-slicked expressway, V7.3 `object_add_holo_billboard_tower`,
    V7.3 `scene_create_neon_skyline` wrapped in V7.3 Shader #45 self-illuminated `neonRainStreaks` glass curtain facades,
    and a foreground `holographicPrism` Hover-Bike reflecting across mirror-wet asphalt!"""
    macpoly_path = os.path.join(EXAMPLES, "CyberRainStormSkyline.macpoly")
    usdz_path = os.path.join(EXAMPLES, "CyberRainStormSkyline.usdz")
    png_path = os.path.join(EXAMPLES, "CyberRainStormSkyline.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "CyberRainStormSkyline"}),
        # V7.3 Shader #45 (7th Self-Illuminated Shader!): Neon Rain-Streaked Cyber Skyscraper Curtain Glass!
        ("material_create", {"name": "CyberSkylineRainGlass", "baseColor": [0.03, 0.06, 0.14, 1.0], "metallic": 0.34, "roughness": 0.07, "clearcoat": 1.0, "clearcoatRoughness": 0.02, "surfacePattern": "neonRainStreaks", "patternScale": 0.42}),
        # V7.3 Shader #46: Aerospace Machined Titanium Hexagonal Honeycomb Armor!
        ("material_create", {"name": "TitaniumHexArmor", "baseColor": [0.58, 0.64, 0.72, 1.0], "metallic": 0.94, "roughness": 0.22, "clearcoat": 0.28, "surfacePattern": "brushedTitaniumHex", "patternScale": 1.6}),
        # Wet Mirror Cyberpunk Street & Neon Materials
        ("material_create", {"name": "WetMirrorAsphalt", "baseColor": [0.05, 0.06, 0.09, 1.0], "metallic": 0.12, "roughness": 0.08, "clearcoat": 1.0, "clearcoatRoughness": 0.03, "surfacePattern": "cobblestone", "patternScale": 0.75}),
        ("material_create", {"name": "DarkTrussSteel", "baseColor": [0.10, 0.12, 0.16, 1.0], "metallic": 0.88, "roughness": 0.34, "surfacePattern": "brushedMetal", "patternScale": 1.8}),
        ("material_create", {"name": "TintedCockpitGlass", "baseColor": [0.04, 0.14, 0.24, 1.0], "metallic": 0.20, "roughness": 0.04, "clearcoat": 1.0, "iridescence": 0.65}),
        ("material_create", {"name": "NeonCyanMaglev", "baseColor": [0.12, 0.92, 1.0, 1.0], "metallic": 0.0, "roughness": 0.12, "emissive": [0.08, 0.88, 1.0], "emissiveStrength": 6.5}),
        ("material_create", {"name": "NeonMagentaBeacon", "baseColor": [1.0, 0.16, 0.68, 1.0], "metallic": 0.0, "roughness": 0.14, "emissive": [1.0, 0.14, 0.64], "emissiveStrength": 6.2}),
        ("material_create", {"name": "NeonAmberSign", "baseColor": [1.0, 0.64, 0.14, 1.0], "metallic": 0.0, "roughness": 0.16, "emissive": [1.0, 0.56, 0.10], "emissiveStrength": 5.5}),
        ("material_create", {"name": "HoloBillboardMatrix", "baseColor": [0.06, 0.12, 0.24, 1.0], "metallic": 0.20, "roughness": 0.10, "surfacePattern": "bioluminescentCircuit", "patternScale": 1.3}),
        ("material_create", {"name": "PrismBikeShell", "baseColor": [0.76, 0.52, 0.98, 1.0], "metallic": 0.88, "roughness": 0.12, "clearcoat": 1.0, "surfacePattern": "holographicPrism", "patternScale": 2.4}),

        # Wide Rain-Slicked Obsidian Boulevard & Glowing Roadway Divider Strips
        ("object_add_primitive", {"kind": "plane", "name": "WetCyberPlaza", "size": 160.0, "translation": [0.0, 0.0, -24.0], "material": "WetMirrorAsphalt"}),
        ("object_add_primitive", {"kind": "cube", "name": "RoadNeonDividerL", "size": 1.0, "translation": [-4.2, 0.02, -4.0], "scale": [0.10, 0.04, 34.0], "material": "NeonCyanMaglev"}),
        ("object_add_primitive", {"kind": "cube", "name": "RoadNeonDividerR", "size": 1.0, "translation": [4.2, 0.02, -4.0], "scale": [0.10, 0.04, 34.0], "material": "NeonMagentaBeacon"}),

        # Centerpiece Elevated V7.3 Cyber Maglev Monorail Train in Titanium Hex Armor (#46)!
        ("object_add_cyber_monorail", {
            "name": "NeoExpressMonorail",
            "length": 16.5,
            "hullMaterial": "TitaniumHexArmor",
            "glassMaterial": "TintedCockpitGlass",
            "neonMaterial": "NeonCyanMaglev",
            "translation": [0.0, 0.0, -8.5],
            "rotationDegrees": [0.0, -8.0, 0.0]
        }),

        # Towering Left & Right V7.3 Holographic Billboard & Communications Megatowers!
        ("object_add_holo_billboard_tower", {
            "name": "HoloTowerLeft",
            "height": 12.6,
            "steelMaterial": "DarkTrussSteel",
            "screenMaterial": "HoloBillboardMatrix",
            "neonMaterial": "NeonMagentaBeacon",
            "translation": [-8.2, 0.0, -14.2],
            "rotationDegrees": [0.0, 24.0, 0.0]
        }),
        ("object_add_holo_billboard_tower", {
            "name": "HoloTowerRight",
            "height": 11.8,
            "steelMaterial": "DarkTrussSteel",
            "screenMaterial": "HoloBillboardMatrix",
            "neonMaterial": "NeonAmberSign",
            "translation": [8.4, 0.0, -13.6],
            "rotationDegrees": [0.0, -26.0, 0.0]
        }),

        # One-Click Procedural Cyber Megacity Skyline via V7.3 `scene_create_neon_skyline` (Shader #45 `neonRainStreaks`!)
        ("scene_create_neon_skyline", {
            "count": 10,
            "spanWidth": 46.0,
            "zPosition": -29.0,
            "minHeight": 13.0,
            "maxHeight": 25.0,
            "seed": 73,
            "facadeMaterial": "CyberSkylineRainGlass",
            "beaconMaterial": "NeonMagentaBeacon",
            "namePrefix": "NeoSkyline"
        }),

        # Foreground Hero: Hovering Holographic Prism Anti-Gravity Speeder Bike + Street Kiosk
        ("object_add_hover_bike", {
            "name": "RainRunnerBike",
            "bodyMaterial": "PrismBikeShell",
            "frameMaterial": "TitaniumHexArmor",
            "glowMaterial": "NeonCyanMaglev",
            "translation": [-2.1, 0.42, 3.2],
            "rotationDegrees": [0.0, 42.0, 0.0]
        }),
        ("object_add_cyber_kiosk", {
            "name": "StormRamenStall",
            "structureMaterial": "DarkTrussSteel",
            "metalMaterial": "TitaniumHexArmor",
            "neonMaterial": "NeonAmberSign",
            "translation": [5.4, 0.0, 2.4],
            "rotationDegrees": [0.0, -38.0, 0.0]
        }),

        # V7.2 `cyberRainStorm` (#14) 1024x512 Blade-Runner Violet Storm & Neon Lightning HDRI Dome!
        ("environment_set", {
            "preset": "cyberRainStorm",
            "backgroundColor": [0.04, 0.04, 0.14],
            "exposureStops": -0.52,
            "ambientIntensity": 0.16,
            "hdriRotationDegrees": 14.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        # Atmospheric Cyan/Magenta Neon City Rim Lights + Warm Kiosk Accent
        ("object_add_light", {"name": "StormCyanRim", "kind": "directional", "position": [-20.0, 14.0, -16.0], "target": [0.0, 4.0, -8.0], "color": [0.22, 0.80, 1.0], "intensity": 2.4, "castsShadows": True}),
        ("object_add_light", {"name": "BikeCyanKey", "kind": "area", "position": [-4.5, 3.0, 6.2], "target": [-2.1, 0.8, 3.2], "color": [0.30, 0.90, 1.0], "intensity": 16.0, "areaWidth": 2.4, "areaHeight": 1.6, "castsShadows": False}),
        ("object_add_light", {"name": "KioskAmberFill", "kind": "point", "position": [3.6, 2.4, 3.2], "color": [1.0, 0.64, 0.22], "intensity": 24.0, "castsShadows": False}),
        ("object_add_light", {"name": "MonorailMagentaGlow", "kind": "point", "position": [-2.0, 6.2, -6.5], "color": [1.0, 0.20, 0.72], "intensity": 55.0, "castsShadows": False}),
        # AgX + Cyber Noir LUT + Panavision Anamorphic Glare + Electric Storm Fog
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "cyberNoir", "filmGrain": 0.14, "anamorphicGlare": 0.54, "chromaticAberration": 0.12, "vignetteIntensity": 0.28}),
        ("configure_atmosphere", {
            "fogDensity": 0.011,
            "fogColor": [0.08, 0.10, 0.22],
            "fogHeightFalloff": 0.09,
            "fogBaseHeight": 2.2,
            "fogStartDistance": 10.0,
            "fogMaxOpacity": 0.52
        }),
        ("object_add_camera", {"name": "CyberStormCam", "position": [0.15, 2.35, 11.6], "target": [0.25, 3.85, -14.0], "focalLengthMM": 24.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "CyberStormCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 12.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("CyberRainStormSkyline", calls)


def build_venetian_carnival_gondola_piazza():
    """Example 54 (V7.4): Venetian Grand Canal Palazzo & San Marco Campanile — 216 Native MCP Tools · 48 Built-In 3D Shaders · 4K UHD Snap UI!
    Showcases V7.4 `scene_create_canal_corridor`, flanking V7.4 `object_add_venetian_palazzo` Gothic facades in V7.4 Shader #48
    `renaissanceFresco` ochre & terracotta Venetian stucco, soaring V7.4 `object_add_bell_campanile` (San Marco Bell Tower)
    with `patinaCopper` spire, arched stone canal bridge, warm glowing Venetian canal lanterns, and a sculpted foreground
    V7.4 Shader #47 `muranoSwirlGlass` hand-blown Venetian Murano glass amphora masterpiece!"""
    macpoly_path = os.path.join(EXAMPLES, "VenetianCarnivalGondolaPiazza.macpoly")
    usdz_path = os.path.join(EXAMPLES, "VenetianCarnivalGondolaPiazza.usdz")
    png_path = os.path.join(EXAMPLES, "VenetianCarnivalGondolaPiazza.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "VenetianCarnivalGondolaPiazza"}),
        # V7.4 Shader #47: Hand-Blown Venetian Murano Swirl Glass & 24k Gold Aventurine!
        ("material_create", {"name": "VenetianMuranoGlass", "baseColor": [0.10, 0.42, 0.84, 1.0], "metallic": 0.24, "roughness": 0.04, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "iridescence": 0.42, "surfacePattern": "muranoSwirlGlass", "patternScale": 1.35}),
        # V7.4 Shader #48: Italian Renaissance Venetian Fresco Plaster (Warm Ochre & Sienna Palazzi)!
        ("material_create", {"name": "PalazzoOchreFresco", "baseColor": [0.88, 0.58, 0.34, 1.0], "metallic": 0.0, "roughness": 0.74, "surfacePattern": "renaissanceFresco", "patternScale": 0.8}),
        ("material_create", {"name": "PalazzoCrimsonFresco", "baseColor": [0.76, 0.30, 0.24, 1.0], "metallic": 0.0, "roughness": 0.74, "surfacePattern": "renaissanceFresco", "patternScale": 0.85}),
        # Istrian White Marble, Venetian Terracotta Brick, Patinated Copper Spire & Shimmering Grand Canal Water
        ("material_create", {"name": "IstrianWhiteMarble", "baseColor": [0.92, 0.89, 0.83, 1.0], "metallic": 0.02, "roughness": 0.28, "clearcoat": 0.25, "surfacePattern": "marble", "patternScale": 0.9}),
        ("material_create", {"name": "CampanileTerracottaBrick", "baseColor": [0.68, 0.28, 0.18, 1.0], "metallic": 0.0, "roughness": 0.76, "surfacePattern": "brick", "patternScale": 1.5}),
        ("material_create", {"name": "SpirePatinaCopper", "baseColor": [0.74, 0.44, 0.24, 1.0], "metallic": 0.72, "roughness": 0.36, "surfacePattern": "patinaCopper", "patternScale": 1.3}),
        ("material_create", {"name": "GrandCanalRipples", "baseColor": [0.03, 0.14, 0.22, 1.0], "metallic": 0.16, "roughness": 0.04, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        ("material_create", {"name": "VenetianQuayStone", "baseColor": [0.66, 0.62, 0.56, 1.0], "metallic": 0.02, "roughness": 0.46, "clearcoat": 0.20, "surfacePattern": "cobblestone", "patternScale": 0.9}),
        ("material_create", {"name": "WarmPalazzoGlow", "baseColor": [1.0, 0.82, 0.46, 1.0], "metallic": 0.0, "roughness": 0.16, "emissive": [1.0, 0.68, 0.24], "emissiveStrength": 5.8}),
        ("material_create", {"name": "WroughtIronLantern", "baseColor": [0.08, 0.09, 0.10, 1.0], "metallic": 0.90, "roughness": 0.38}),
        ("material_create", {"name": "PalinaWoodRed", "baseColor": [0.58, 0.12, 0.14, 1.0], "metallic": 0.0, "roughness": 0.48, "surfacePattern": "woodGrain", "patternScale": 2.2}),
        ("material_create", {"name": "GoldFiligreeTrim", "baseColor": [0.96, 0.76, 0.26, 1.0], "metallic": 0.96, "roughness": 0.16, "surfacePattern": "goldFiligree", "patternScale": 2.0}),

        # One-Click Venetian Waterfront Corridor via V7.4 `scene_create_canal_corridor`!
        ("scene_create_canal_corridor", {
            "canalWidth": 8.6,
            "length": 50.0,
            "quayWidth": 12.0,
            "waterMaterial": "GrandCanalRipples",
            "quayMaterial": "VenetianQuayStone",
            "postMaterial": "PalinaWoodRed"
        }),

        # Flanking V7.4 Venetian Gothic Palazzi in Ochre & Crimson `renaissanceFresco` (#48!)
        ("object_add_venetian_palazzo", {
            "name": "PalazzoOchreL1",
            "width": 8.4,
            "height": 7.6,
            "wallMaterial": "PalazzoOchreFresco",
            "marbleMaterial": "IstrianWhiteMarble",
            "windowMaterial": "WarmPalazzoGlow",
            "translation": [-8.4, 0.45, -2.5],
            "rotationDegrees": [0.0, 90.0, 0.0]
        }),
        ("object_add_venetian_palazzo", {
            "name": "PalazzoCrimsonL2",
            "width": 8.6,
            "height": 8.2,
            "wallMaterial": "PalazzoCrimsonFresco",
            "marbleMaterial": "IstrianWhiteMarble",
            "windowMaterial": "WarmPalazzoGlow",
            "translation": [-8.4, 0.45, -12.0],
            "rotationDegrees": [0.0, 90.0, 0.0]
        }),
        ("object_add_venetian_palazzo", {
            "name": "PalazzoCrimsonR1",
            "width": 8.4,
            "height": 7.8,
            "wallMaterial": "PalazzoCrimsonFresco",
            "marbleMaterial": "IstrianWhiteMarble",
            "windowMaterial": "WarmPalazzoGlow",
            "translation": [8.4, 0.45, -2.5],
            "rotationDegrees": [0.0, -90.0, 0.0]
        }),
        ("object_add_venetian_palazzo", {
            "name": "PalazzoOchreR2",
            "width": 8.6,
            "height": 7.4,
            "wallMaterial": "PalazzoOchreFresco",
            "marbleMaterial": "IstrianWhiteMarble",
            "windowMaterial": "WarmPalazzoGlow",
            "translation": [8.4, 0.45, -12.0],
            "rotationDegrees": [0.0, -90.0, 0.0]
        }),

        # Classic Venetian Arched Marble Canal Bridge spanning the Grand Canal!
        ("object_add_arched_bridge", {
            "name": "RialtoCanalBridge",
            "span": 9.2,
            "width": 2.4,
            "archRise": 2.1,
            "material": "IstrianWhiteMarble",
            "translation": [0.0, 0.35, -12.2]
        }),

        # Soaring Centerpiece Horizon Monument: V7.4 Piazza San Marco Bell Campanile!
        ("object_add_bell_campanile", {
            "name": "SanMarcoBellCampanile",
            "height": 16.5,
            "brickMaterial": "CampanileTerracottaBrick",
            "marbleMaterial": "IstrianWhiteMarble",
            "spireMaterial": "SpirePatinaCopper",
            "translation": [0.4, 0.35, -23.0],
            "rotationDegrees": [0.0, 12.0, 0.0]
        }),

        # Foreground Hero Showcase Pedestals on Left & Right Quays displaying Hand-Blown V7.4 `muranoSwirlGlass` (#47!) Venetian Masterpieces!
        ("object_add_primitive", {"kind": "cylinder", "name": "MuranoQuayPlinth", "radius": 0.62, "height": 1.0, "segments": 16, "translation": [-4.55, 0.96, 3.2], "material": "IstrianWhiteMarble"}),
        ("object_add_planter", {
            "name": "MuranoSwirlAmphora",
            "radius": 0.58,
            "height": 1.22,
            "potMaterial": "VenetianMuranoGlass",
            "soilMaterial": "GoldFiligreeTrim",
            "translation": [-4.55, 1.44, 3.2]
        }),
        ("object_add_primitive", {"kind": "uvSphere", "name": "MuranoArtOrb", "radius": 0.48, "translation": [4.55, 1.56, 3.2], "material": "VenetianMuranoGlass"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "MuranoOrbPlinth", "radius": 0.56, "height": 0.94, "segments": 16, "translation": [4.55, 0.92, 3.2], "material": "IstrianWhiteMarble"}),

        # Flanking Warm Venetian Wrought-Iron Canal Lanterns along both Quays
        ("object_add_lantern_post", {"name": "VeniceLanternL1", "height": 3.4, "baseRadius": 0.16, "armReach": 0.45, "translation": [-4.6, 0.46, 1.2], "ironMaterial": "WroughtIronLantern", "glassMaterial": "WarmPalazzoGlow"}),
        ("object_add_lantern_post", {"name": "VeniceLanternR1", "height": 3.4, "baseRadius": 0.16, "armReach": 0.45, "translation": [4.6, 0.46, 1.2], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "WroughtIronLantern", "glassMaterial": "WarmPalazzoGlow"}),
        ("object_add_lantern_post", {"name": "VeniceLanternL2", "height": 3.4, "baseRadius": 0.16, "armReach": 0.45, "translation": [-4.6, 0.46, -7.8], "ironMaterial": "WroughtIronLantern", "glassMaterial": "WarmPalazzoGlow"}),
        ("object_add_lantern_post", {"name": "VeniceLanternR2", "height": 3.4, "baseRadius": 0.16, "armReach": 0.45, "translation": [4.6, 0.46, -7.8], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "WroughtIronLantern", "glassMaterial": "WarmPalazzoGlow"}),

        # Romantic Golden-Hour Sunset Sky + Warm Venetian Sunlight + AgX Golden Hour LUT + 6-Point Starburst
        ("environment_set", {
            "preset": "sunset",
            "backgroundColor": [0.74, 0.42, 0.24],
            "exposureStops": -0.32,
            "ambientIntensity": 0.34,
            "hdriRotationDegrees": -24.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "VeniceGoldenSun", "kind": "directional", "position": [22.0, 11.0, 12.0], "target": [-2.0, 4.0, -10.0], "color": [1.0, 0.74, 0.44], "intensity": 5.2, "castsShadows": True}),
        ("object_add_light", {"name": "MuranoKeyLight", "kind": "area", "position": [-2.0, 3.6, 8.2], "target": [-4.9, 1.9, 4.6], "color": [1.0, 0.92, 0.80], "intensity": 18.0, "areaWidth": 2.2, "areaHeight": 1.6, "castsShadows": False}),
        ("object_add_light", {"name": "OrbKeyLight", "kind": "area", "position": [2.2, 3.4, 8.0], "target": [4.95, 1.5, 4.5], "color": [1.0, 0.92, 0.80], "intensity": 16.0, "areaWidth": 2.0, "areaHeight": 1.6, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "goldenHour", "filmGrain": 0.10, "anamorphicGlare": 0.44, "chromaticAberration": 0.08, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.0085,
            "fogColor": [0.86, 0.56, 0.36],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.2,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.46
        }),
        ("object_add_camera", {"name": "VeniceGrandCanalCam", "position": [0.0, 2.55, 12.4], "target": [0.0, 3.65, -14.0], "focalLengthMM": 26.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "VeniceGrandCanalCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 14.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("VenetianCarnivalGondolaPiazza", calls)


def build_parisian_astral_portal_eiffel():
    """Example 55 (V7.5 GRAND MILESTONE!): Parisian Astral Portal & Eiffel Tower — 220 Native MCP Tools · 50 BUILT-IN 3D METAL SHADERS · 14 Procedural HDRI Domes!
    Showcases the soaring Parisian V7.5 `object_add_eiffel_tower` with golden champagne deck lights & summit beacon rising behind
    a Champ de Mars reflecting pool under MacPoly's 1024px `imperialTwilight` starry dusk sky, framed in the foreground by a
    monumental V7.5 `object_add_astral_portal` clad in V7.5 Shader #49 `gildedArtNouveau` gold vine filigree and housing
    MacPoly's 50TH BUILT-IN 3D METAL SHADER (#50 `auroraPlasmaCore`, 8th self-illuminated shader!) quantum aurora energy vortex!"""
    macpoly_path = os.path.join(EXAMPLES, "ParisianAstralPortalEiffel.macpoly")
    usdz_path = os.path.join(EXAMPLES, "ParisianAstralPortalEiffel.usdz")
    png_path = os.path.join(EXAMPLES, "ParisianAstralPortalEiffel.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "ParisianAstralPortalEiffel"}),
        # V7.5 Shader #49: Alphonse Mucha Gilded Art-Nouveau Botanical Gold Filigree Mosaic!
        ("material_create", {"name": "MuchaArtNouveauPortal", "baseColor": [0.06, 0.28, 0.34, 1.0], "metallic": 0.72, "roughness": 0.20, "clearcoat": 0.85, "surfacePattern": "gildedArtNouveau", "patternScale": 1.35}),
        # V7.5 50TH BUILT-IN 3D METAL SHADER MILESTONE (8th Self-Illuminated Shader!): Quantum Aurora Plasma Vortex Core!
        ("material_create", {"name": "QuantumAuroraVortex", "baseColor": [0.06, 0.72, 0.64, 1.0], "metallic": 0.0, "roughness": 0.04, "clearcoat": 1.0, "iridescence": 0.55, "doubleSided": True, "surfacePattern": "auroraPlasmaCore", "patternScale": 1.15}),
        # Parisian Eiffel Tower Bronze-Brown Wrought Iron, Gilded Trim & Champagne Lights
        ("material_create", {"name": "EiffelBronzeIron", "baseColor": [0.34, 0.26, 0.20, 1.0], "metallic": 0.86, "roughness": 0.32, "surfacePattern": "brushedMetal", "patternScale": 1.4}),
        ("material_create", {"name": "Parisian24kGold", "baseColor": [0.98, 0.78, 0.28, 1.0], "metallic": 0.98, "roughness": 0.14, "surfacePattern": "goldFiligree", "patternScale": 1.8}),
        ("material_create", {"name": "EiffelChampagneBeacon", "baseColor": [1.0, 0.88, 0.52, 1.0], "metallic": 0.0, "roughness": 0.14, "emissive": [1.0, 0.74, 0.26], "emissiveStrength": 9.5}),
        # Champ de Mars Wet Mirror Esplanade & Reflecting Pool
        ("material_create", {"name": "ParisianWetCobbles", "baseColor": [0.22, 0.22, 0.24, 1.0], "metallic": 0.08, "roughness": 0.20, "clearcoat": 0.85, "clearcoatRoughness": 0.06, "surfacePattern": "cobblestone", "patternScale": 0.78}),
        ("material_create", {"name": "EsplanadeMirrorPool", "baseColor": [0.02, 0.06, 0.14, 1.0], "metallic": 0.18, "roughness": 0.03, "clearcoat": 1.0, "clearcoatRoughness": 0.01, "surfacePattern": "waterRipples", "patternScale": 0.45}),
        ("material_create", {"name": "HaussmannLimestone", "baseColor": [0.84, 0.80, 0.72, 1.0], "metallic": 0.02, "roughness": 0.36, "surfacePattern": "marble", "patternScale": 0.9}),
        ("material_create", {"name": "ParisIronLamp", "baseColor": [0.08, 0.11, 0.10, 1.0], "metallic": 0.88, "roughness": 0.34}),

        # Rain-Kissed Parisian Champ de Mars Esplanade
        ("object_add_primitive", {"kind": "plane", "name": "ChampDeMarsPlaza", "size": 160.0, "translation": [0.0, 0.0, -24.0], "material": "ParisianWetCobbles"}),

        # Soaring Centerpiece Landmark: V7.5 Parisian Eiffel Tower glowing in Champagne Gold!
        ("object_add_eiffel_tower", {
            "name": "ParisEiffelTower",
            "height": 18.5,
            "ironMaterial": "EiffelBronzeIron",
            "trimMaterial": "Parisian24kGold",
            "beaconMaterial": "EiffelChampagneBeacon",
            "translation": [0.0, 0.0, -24.5],
            "rotationDegrees": [0.0, 16.0, 0.0]
        }),

        # Symmetrical Reflecting Pool mirroring BOTH the Eiffel Tower & the Quantum Aurora Portal!
        ("scene_create_reflection_pool", {
            "targetObject": "ParisEiffelTower",
            "width": 5.8,
            "length": 14.5,
            "waterMaterial": "EsplanadeMirrorPool",
            "rimMaterial": "HaussmannLimestone"
        }),

        # Foreground Left-Center Hero: V7.5 Monumental Astral Portal Ring Gate in `gildedArtNouveau` (#49) + 50TH SHADER `auroraPlasmaCore` (#50)!
        ("object_add_astral_portal", {
            "name": "GrandAstralPortal",
            "radius": 2.45,
            "ringMaterial": "MuchaArtNouveauPortal",
            "chevronMaterial": "Parisian24kGold",
            "vortexMaterial": "QuantumAuroraVortex",
            "translation": [-3.45, 0.0, 0.6],
            "rotationDegrees": [0.0, 28.0, 0.0]
        }),

        # Foreground Right Balance: Classic Parisian Haussmann Lamp Boulevard + Ornate Art-Nouveau Gazebo Pavilion!
        ("object_add_gazebo", {
            "name": "ChampDeMarsPavilion",
            "radius": 2.2,
            "height": 4.4,
            "stoneMaterial": "HaussmannLimestone",
            "ironMaterial": "MuchaArtNouveauPortal",
            "roofMaterial": "Parisian24kGold",
            "translation": [5.1, 0.0, -2.0]
        }),

        # Symmetric Boulevard of Classic Parisian Street Lanterns via V7.2 `scene_create_boulevard`!
        ("object_add_lantern_post", {"name": "ParisLampSource", "height": 3.4, "baseRadius": 0.16, "armReach": 0.42, "translation": [-8.2, 0.0, -3.0], "ironMaterial": "ParisIronLamp", "glassMaterial": "EiffelChampagneBeacon"}),
        ("scene_create_boulevard", {"object": "ParisLampSource", "pairs": 3, "halfWidth": 8.4, "startZ": -3.0, "stepZ": -7.2, "y": 0.0, "faceInward": True, "namePrefix": "ParisStreetLamp"}),

        # Starry Royal Indigo & Copper `imperialTwilight` (#12) 1024px Dusk Sky Dome!
        ("environment_set", {
            "preset": "imperialTwilight",
            "backgroundColor": [0.04, 0.06, 0.16],
            "exposureStops": -0.40,
            "ambientIntensity": 0.24,
            "hdriRotationDegrees": 14.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        # Eiffel Champagne Uplights + Real Emerald-Cyan Portal Spill Light + Soft Golden Rim!
        ("object_add_light", {"name": "ParisDuskRim", "kind": "directional", "position": [22.0, 10.0, -16.0], "target": [0.0, 5.0, -18.0], "color": [1.0, 0.66, 0.36], "intensity": 3.2, "castsShadows": True}),
        ("object_add_light", {"name": "EiffelTowerUplight", "kind": "point", "position": [0.0, 5.5, -21.0], "color": [1.0, 0.72, 0.32], "intensity": 180.0, "castsShadows": False}),
        ("object_add_light", {"name": "PortalAuroraSpill", "kind": "point", "position": [-2.6, 3.2, 3.0], "color": [0.16, 0.94, 0.80], "intensity": 42.0, "castsShadows": False}),
        ("object_add_light", {"name": "PortalRingKey", "kind": "area", "position": [-0.5, 4.2, 8.2], "target": [-3.6, 2.8, 1.6], "color": [1.0, 0.88, 0.68], "intensity": 16.0, "areaWidth": 2.6, "areaHeight": 2.0, "castsShadows": False}),
        # AgX + Kodak 2383 + Panavision Anamorphic Glare + 6-Point Starburst + Parisian Blue-Hour Mist
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.11, "anamorphicGlare": 0.48, "chromaticAberration": 0.09, "vignetteIntensity": 0.24}),
        ("configure_atmosphere", {
            "fogDensity": 0.008,
            "fogColor": [0.14, 0.14, 0.28],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.4,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.48
        }),
        ("object_add_camera", {"name": "ParisMilestoneCam", "position": [0.35, 2.55, 12.2], "target": [-0.25, 4.45, -14.0], "focalLengthMM": 24.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "ParisMilestoneCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 12.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("ParisianAstralPortalEiffel", calls)


def build_machu_picchu_andean_condor_temple():
    """Example 56 (V7.6): Machu Picchu Andean Sun Temple & Suspension Rope Bridge — 224 Native MCP Tools · 52 Built-In 3D Shaders · 16 Procedural HDRI Domes!
    Showcases V7.6 `andeanCloudSea` (#15) 1024px high-altitude mountain cloud-sea sunrise, V7.6 `object_add_inca_sun_temple`
    carved in V7.6 Shader #51 `incaPolygonalStone` mortarless granite masonry with blazing 24k Inti sun disc atop emerald terraces
    built via V7.6 `scene_create_terrace_steps`, dramatic V7.6 `object_add_rope_bridge` spanning the chasm, and a vibrant foreground
    V7.6 Shader #52 `wovenAndeanTextile` Peruvian alpaca tapestry ceremonial altar!"""
    macpoly_path = os.path.join(EXAMPLES, "MachuPicchuAndeanCondorTemple.macpoly")
    usdz_path = os.path.join(EXAMPLES, "MachuPicchuAndeanCondorTemple.usdz")
    png_path = os.path.join(EXAMPLES, "MachuPicchuAndeanCondorTemple.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "MachuPicchuAndeanCondorTemple"}),
        # V7.6 Shader #51: Sacsayhuaman / Machu Picchu Interlocking Polygonal Inca Granite Ashlar!
        ("material_create", {"name": "MachuPicchuGranite", "baseColor": [0.62, 0.59, 0.53, 1.0], "metallic": 0.0, "roughness": 0.76, "surfacePattern": "incaPolygonalStone", "patternScale": 0.90}),
        ("material_create", {"name": "TerraceAshlarStone", "baseColor": [0.54, 0.52, 0.46, 1.0], "metallic": 0.0, "roughness": 0.80, "surfacePattern": "incaPolygonalStone", "patternScale": 0.65}),
        # V7.6 Shader #52: Vibrant Peruvian Woven Andean Alpaca Geometric Diamond Tapestry!
        ("material_create", {"name": "CuscoAlpacaTapestry", "baseColor": [0.84, 0.14, 0.20, 1.0], "metallic": 0.0, "roughness": 0.80, "surfacePattern": "wovenAndeanTextile", "patternScale": 1.65}),
        # Beaten 24k Inca Sun Gold, Emerald Mountain Moss, Weathered Bridge Timber & Ichu Fiber Ropes
        ("material_create", {"name": "IncaIntiSunGold", "baseColor": [1.0, 0.80, 0.24, 1.0], "metallic": 0.98, "roughness": 0.14, "surfacePattern": "hammeredMetal", "patternScale": 1.8}),
        ("material_create", {"name": "AndeanCloudGrass", "baseColor": [0.18, 0.46, 0.14, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "emeraldMoss", "patternScale": 0.52}),
        ("material_create", {"name": "BridgeCedarPlank", "baseColor": [0.40, 0.25, 0.13, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "stainedOakPlanks", "patternScale": 1.5}),
        ("material_create", {"name": "BraidedIchuRope", "baseColor": [0.76, 0.60, 0.30, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "wovenRattan", "patternScale": 2.4}),
        ("material_create", {"name": "CeremonialFireGlow", "baseColor": [1.0, 0.76, 0.28, 1.0], "metallic": 0.0, "roughness": 0.18, "emissive": [1.0, 0.52, 0.12], "emissiveStrength": 8.5}),
        ("material_create", {"name": "HuaynaPicchuCliff", "baseColor": [0.22, 0.30, 0.18, 1.0], "metallic": 0.0, "roughness": 0.88, "surfacePattern": "emeraldMoss", "patternScale": 0.22}),
        ("material_create", {"name": "AndeanPlazaCobble", "baseColor": [0.56, 0.54, 0.48, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "cobblestone", "patternScale": 0.75}),

        # Foreground Ceremonial Plaza Plateau + Chasm Void + Stepped Inca Agricultural Terraces via V7.6 `scene_create_terrace_steps`!
        ("object_add_primitive", {"kind": "cube", "name": "ForegroundCeremonialPlaza", "size": 1.0, "translation": [0.0, -0.5, 8.2], "scale": [26.0, 1.0, 10.5], "material": "AndeanPlazaCobble"}),
        ("object_add_primitive", {"kind": "cube", "name": "ForegroundPlazaGrassL", "size": 1.0, "translation": [-9.5, 0.03, 8.2], "scale": [6.5, 0.08, 10.2], "material": "AndeanCloudGrass"}),
        ("object_add_primitive", {"kind": "cube", "name": "ForegroundPlazaGrassR", "size": 1.0, "translation": [9.5, 0.03, 8.2], "scale": [6.5, 0.08, 10.2], "material": "AndeanCloudGrass"}),

        # Ascending 4-Tier Machu Picchu Terraces on the far cliff side!
        ("scene_create_terrace_steps", {
            "tiers": 4,
            "baseWidth": 26.0,
            "tierDepth": 2.6,
            "tierHeight": 0.85,
            "startZ": -2.4,
            "wallMaterial": "TerraceAshlarStone",
            "grassMaterial": "AndeanCloudGrass",
            "namePrefix": "MachuTerrace"
        }),

        # Iconic Eroded Huayna Picchu Emerald & Granite Mountain Peaks rising dramatically behind the Sanctuary!
        ("object_add_terrain", {"name": "HuaynaPicchuPeakL", "style": "alpinePeaks", "width": 38.0, "depth": 26.0, "maxHeight": 17.5, "resolution": 56, "seed": 761, "translation": [-17.5, -0.5, -34.0], "valleyMaterial": "AndeanCloudGrass", "rockMaterial": "MachuPicchuGranite", "snowMaterial": "HuaynaPicchuCliff"}),
        ("object_add_terrain", {"name": "HuaynaPicchuPeakR", "style": "alpinePeaks", "width": 40.0, "depth": 26.0, "maxHeight": 19.5, "resolution": 56, "seed": 769, "translation": [18.5, -0.5, -35.0], "valleyMaterial": "AndeanCloudGrass", "rockMaterial": "MachuPicchuGranite", "snowMaterial": "HuaynaPicchuCliff"}),

        # Hero Centerpiece Summit: V7.6 Machu Picchu Curved Inca Sun Temple in `incaPolygonalStone` (#51!) & Beaten 24k Sun Gold!
        ("object_add_inca_sun_temple", {
            "name": "MachuPicchuSunTemple",
            "width": 10.2,
            "height": 6.0,
            "stoneMaterial": "MachuPicchuGranite",
            "terraceMaterial": "TerraceAshlarStone",
            "goldMaterial": "IncaIntiSunGold",
            "translation": [0.0, 3.42, -13.5]
        }),

        # Midground Dramatic Catenary V7.6 Andean Suspension Rope Bridge spanning the Chasm!
        ("object_add_rope_bridge", {
            "name": "AndeanChasmBridge",
            "span": 13.5,
            "stoneMaterial": "MachuPicchuGranite",
            "plankMaterial": "BridgeCedarPlank",
            "ropeMaterial": "BraidedIchuRope",
            "translation": [0.0, 0.25, 0.4],
            "rotationDegrees": [0.0, 12.0, 0.0]
        }),

        # Foreground Hero: Ceremonial Stone Altar Table draped in vibrant V7.6 `wovenAndeanTextile` (#52!) Peruvian Alpaca Tapestry + Golden Sun Brazier!
        ("object_add_primitive", {"kind": "cube", "name": "CeremonialAltarStone", "size": 1.0, "translation": [-3.4, 0.42, 6.2], "scale": [2.6, 0.84, 1.5], "material": "MachuPicchuGranite"}),
        ("object_add_primitive", {"kind": "cube", "name": "AlpacaTapestryRunner", "size": 1.0, "translation": [-3.4, 0.86, 6.2], "scale": [2.72, 0.06, 1.62], "material": "CuscoAlpacaTapestry"}),
        ("object_add_primitive", {"kind": "cube", "name": "TapestryFrontDrape", "size": 1.0, "translation": [-3.4, 0.56, 7.01], "scale": [2.35, 0.62, 0.05], "material": "CuscoAlpacaTapestry"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "IncaBrazierBowlL", "radius": 0.34, "height": 0.36, "segments": 12, "translation": [-3.4, 1.06, 6.2], "material": "IncaIntiSunGold"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "IncaBrazierFlameL", "radius": 0.22, "translation": [-3.4, 1.32, 6.2], "material": "CeremonialFireGlow"}),

        # Companion Right Ceremonial Tapestry Banner & Golden Torch Brazier
        ("object_add_primitive", {"kind": "cube", "name": "TapestrySteleRight", "size": 1.0, "translation": [4.2, 1.15, 5.8], "scale": [1.55, 2.3, 0.28], "material": "MachuPicchuGranite"}),
        ("object_add_primitive", {"kind": "cube", "name": "TapestryHangingRight", "size": 1.0, "translation": [4.2, 1.20, 5.97], "scale": [1.22, 1.85, 0.05], "material": "CuscoAlpacaTapestry"}),
        ("object_add_primitive", {"kind": "cylinder", "name": "IncaBrazierBowlR", "radius": 0.32, "height": 0.95, "segments": 12, "translation": [2.85, 0.48, 5.8], "material": "IncaIntiSunGold"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "IncaBrazierFlameR", "radius": 0.22, "translation": [2.85, 1.10, 5.8], "material": "CeremonialFireGlow"}),

        # V7.6 `andeanCloudSea` (#15) 1024x512 High-Altitude Mountain Sunrise above a Sea of Golden-Pearl Clouds!
        ("environment_set", {
            "preset": "andeanCloudSea",
            "backgroundColor": [0.36, 0.56, 0.86],
            "exposureStops": -0.38,
            "ambientIntensity": 0.36,
            "hdriRotationDegrees": -12.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AndeanSunriseKey", "kind": "directional", "position": [24.0, 12.5, 10.0], "target": [0.0, 4.5, -10.0], "color": [1.0, 0.84, 0.58], "intensity": 5.6, "castsShadows": True}),
        ("object_add_light", {"name": "TapestryFillArea", "kind": "area", "position": [-1.2, 3.2, 9.6], "target": [-3.4, 0.9, 6.2], "color": [1.0, 0.92, 0.78], "intensity": 14.0, "areaWidth": 2.4, "areaHeight": 1.6, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "goldenHour", "filmGrain": 0.09, "anamorphicGlare": 0.38, "chromaticAberration": 0.06, "vignetteIntensity": 0.18}),
        ("configure_atmosphere", {
            "fogDensity": 0.007,
            "fogColor": [0.84, 0.76, 0.68],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.4,
            "fogStartDistance": 16.0,
            "fogMaxOpacity": 0.44
        }),
        ("object_add_camera", {"name": "AndeanSummitCam", "position": [0.25, 2.75, 12.6], "target": [0.0, 3.85, -11.0], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "AndeanSummitCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 13.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("MachuPicchuAndeanCondorTemple", calls)


def build_petra_rose_city_treasury_canyon():
    """Example 57 (V7.7): Petra Rose-City Treasury & Siq Canyon — 228 Native MCP Tools · 54 Built-In 3D Shaders · 16 Procedural HDRI Domes!
    Showcases V7.6 `goldenSaharaDunes` (#16) 1024px amber desert sky, V7.7 `object_add_petra_treasury` (Al-Khazneh) glowing at the end
    of a narrow rose-sandstone gorge built via V7.7 `scene_create_canyon_corridor`, wind-sculpted V7.7 Shader #54 `desertSandRipples`,
    carved V7.7 Shader #53 `egyptianHieroglyphs` limestone obelisk steles, and a foreground V7.7 `object_add_caravan_tent` with glowing oasis lantern!"""
    macpoly_path = os.path.join(EXAMPLES, "PetraRoseCityTreasuryCanyon.macpoly")
    usdz_path = os.path.join(EXAMPLES, "PetraRoseCityTreasuryCanyon.usdz")
    png_path = os.path.join(EXAMPLES, "PetraRoseCityTreasuryCanyon.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "PetraRoseCityTreasuryCanyon"}),
        # V7.7 Shader #53: Karnak / Luxor Carved Hieroglyphic Limestone Cartouches!
        ("material_create", {"name": "HieroglyphLimestone", "baseColor": [0.88, 0.72, 0.50, 1.0], "metallic": 0.0, "roughness": 0.74, "surfacePattern": "egyptianHieroglyphs", "patternScale": 1.15}),
        # V7.7 Shader #54: Wind-Sculpted Sahara Erg Desert Sand Ripples & Quartz Micro-Sparkle!
        ("material_create", {"name": "SaharaErgRipples", "baseColor": [0.88, 0.56, 0.28, 1.0], "metallic": 0.0, "roughness": 0.68, "surfacePattern": "desertSandRipples", "patternScale": 1.35}),
        # Rose-Red Nabataean Petra Sandstone & Carved Frieze Trim
        ("material_create", {"name": "PetraRoseSandstone", "baseColor": [0.82, 0.44, 0.30, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "sandstoneCarving", "patternScale": 0.52}),
        ("material_create", {"name": "PetraCarvedFrieze", "baseColor": [0.90, 0.62, 0.42, 1.0], "metallic": 0.0, "roughness": 0.64, "surfacePattern": "sandstoneCarving", "patternScale": 0.85}),
        ("material_create", {"name": "SiqCanyonWallRock", "baseColor": [0.64, 0.30, 0.20, 1.0], "metallic": 0.0, "roughness": 0.84, "surfacePattern": "sandstoneCarving", "patternScale": 0.34}),
        # Royal Silk-Road Caravan Tent Tapestry, Cedar/Brass & Glowing Desert Firelight
        ("material_create", {"name": "CaravanSilkTapestry", "baseColor": [0.84, 0.16, 0.22, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "wovenAndeanTextile", "patternScale": 1.45}),
        ("material_create", {"name": "CarvedBrassPole", "baseColor": [0.94, 0.74, 0.28, 1.0], "metallic": 0.94, "roughness": 0.18, "surfacePattern": "hammeredMetal", "patternScale": 1.8}),
        ("material_create", {"name": "SanctuaryTorchGlow", "baseColor": [1.0, 0.62, 0.20, 1.0], "metallic": 0.0, "roughness": 0.16, "emissive": [1.0, 0.44, 0.10], "emissiveStrength": 4.8}),
        ("material_create", {"name": "OasisLanternWarm", "baseColor": [1.0, 0.84, 0.44, 1.0], "metallic": 0.0, "roughness": 0.16, "emissive": [1.0, 0.66, 0.22], "emissiveStrength": 7.5}),

        # Wind-Rippled Sahara Sand Floor + Eroded Layered Siq Canyon Mesa Cliffs framing the Treasury!
        ("object_add_primitive", {"kind": "plane", "name": "PetraSandFloor", "size": 120.0, "translation": [0.0, 0.0, -14.0], "material": "SaharaErgRipples"}),
        ("object_add_terrain", {"name": "SiqCanyonMesaL", "style": "canyonMesa", "width": 22.0, "depth": 44.0, "maxHeight": 15.5, "resolution": 52, "seed": 771, "translation": [-17.5, -0.4, -8.0], "valleyMaterial": "SaharaErgRipples", "rockMaterial": "SiqCanyonWallRock", "snowMaterial": "PetraRoseSandstone"}),
        ("object_add_terrain", {"name": "SiqCanyonMesaR", "style": "canyonMesa", "width": 22.0, "depth": 44.0, "maxHeight": 16.0, "resolution": 52, "seed": 779, "translation": [17.5, -0.4, -8.0], "valleyMaterial": "SaharaErgRipples", "rockMaterial": "SiqCanyonWallRock", "snowMaterial": "PetraRoseSandstone"}),

        # Monumental Centerpiece: V7.7 Al-Khazneh Petra Rock-Cut Nabataean Treasury Facade!
        ("object_add_petra_treasury", {
            "name": "PetraAlKhazneh",
            "width": 12.2,
            "height": 12.6,
            "stoneMaterial": "PetraRoseSandstone",
            "trimMaterial": "PetraCarvedFrieze",
            "portalMaterial": "SanctuaryTorchGlow",
            "translation": [0.0, 0.0, -16.5]
        }),

        # Foreground Left Hero: V7.7 Royal Silk-Road Desert Caravan Pavilion Tent with Glowing Hanging Lantern!
        ("object_add_caravan_tent", {
            "name": "SilkRoadOasisTent",
            "width": 4.4,
            "height": 3.1,
            "fabricMaterial": "CaravanSilkTapestry",
            "poleMaterial": "CarvedBrassPole",
            "lanternMaterial": "OasisLanternWarm",
            "translation": [-4.4, 0.0, 2.2],
            "rotationDegrees": [0.0, 26.0, 0.0]
        }),

        # Foreground Right Hero: Carved Limestone Obelisk & Sanctuary Stele in V7.7 `egyptianHieroglyphs` (#53!) + Glowing Desert Torch!
        ("object_add_obelisk", {
            "name": "HieroglyphDesertObelisk",
            "height": 5.6,
            "stoneMaterial": "HieroglyphLimestone",
            "goldMaterial": "CarvedBrassPole",
            "translation": [5.6, 0.0, -3.5],
            "rotationDegrees": [0.0, -24.0, 0.0]
        }),
        ("object_add_primitive", {"kind": "cube", "name": "HieroglyphSteleFG", "size": 1.0, "translation": [3.8, 0.95, 3.8], "scale": [1.35, 1.9, 0.34], "rotationDegrees": [0.0, -32.0, 0.0], "material": "HieroglyphLimestone"}),
        ("object_add_lantern_post", {"name": "PetraTorchL", "height": 2.8, "baseRadius": 0.16, "armReach": 0.35, "translation": [-2.8, 0.0, -7.8], "ironMaterial": "CarvedBrassPole", "glassMaterial": "SanctuaryTorchGlow"}),
        ("object_add_lantern_post", {"name": "PetraTorchR", "height": 2.8, "baseRadius": 0.16, "armReach": 0.35, "translation": [2.8, 0.0, -7.8], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "CarvedBrassPole", "glassMaterial": "SanctuaryTorchGlow"}),

        # V7.6 `goldenSaharaDunes` (#16) 1024x512 Amber-Copper Sahara Desert Sky Dome!
        ("environment_set", {
            "preset": "goldenSaharaDunes",
            "backgroundColor": [0.84, 0.46, 0.22],
            "exposureStops": -0.42,
            "ambientIntensity": 0.32,
            "hdriRotationDegrees": 16.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        # Warm Raking Desert Sun slicing down the Siq Canyon onto the Treasury Facade!
        ("object_add_light", {"name": "SiqRakingDesertSun", "kind": "directional", "position": [16.0, 16.0, 14.0], "target": [0.0, 5.5, -15.0], "color": [1.0, 0.76, 0.42], "intensity": 6.2, "castsShadows": True}),
        ("object_add_light", {"name": "TentLanternLight", "kind": "point", "position": [-4.0, 1.8, 2.8], "color": [1.0, 0.68, 0.26], "intensity": 28.0, "castsShadows": False}),
        ("object_add_light", {"name": "SteleWarmFill", "kind": "area", "position": [1.2, 2.8, 8.2], "target": [3.6, 1.2, 4.2], "color": [1.0, 0.88, 0.68], "intensity": 16.0, "areaWidth": 2.2, "areaHeight": 1.6, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "goldenHour", "filmGrain": 0.11, "anamorphicGlare": 0.44, "chromaticAberration": 0.08, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.009,
            "fogColor": [0.86, 0.54, 0.30],
            "fogHeightFalloff": 0.08,
            "fogBaseHeight": 2.2,
            "fogStartDistance": 12.0,
            "fogMaxOpacity": 0.48
        }),
        ("object_add_camera", {"name": "PetraSiqCam", "position": [0.25, 2.35, 11.4], "target": [0.0, 4.45, -14.5], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "PetraSiqCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 14.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("PetraRoseCityTreasuryCanyon", calls)


def build_kyoto_sakura_teahouse_koi_bridge():
    """Example 58 (V7.8): Kyoto Sakura Teahouse & Koi Moon Bridge — 232 Native MCP Tools · 56 Built-In 3D Shaders · 1-Click Purge UI!
    Showcases rose-gold spring dawn (`alpineDawn`), a lakeside V7.8 `object_add_japanese_teahouse` radiating warm lantern light
    through V7.8 9th self-illuminated shader #56 `shojiPaperLattice`, overhanging V7.8 `object_add_sakura_tree` cherry blossom groves
    dressed in V7.8 shader #55 `cherryBlossomPetals`, an arched crimson Japanese Moon Bridge, and a curving garden stepping-stone
    walkway created via V7.8 `scene_create_stepping_stone_path`!"""
    macpoly_path = os.path.join(EXAMPLES, "KyotoSakuraTeahouseKoiBridge.macpoly")
    usdz_path = os.path.join(EXAMPLES, "KyotoSakuraTeahouseKoiBridge.usdz")
    png_path = os.path.join(EXAMPLES, "KyotoSakuraTeahouseKoiBridge.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "KyotoSakuraTeahouseKoiBridge"}),
        # V7.8 Shader #55: Kyoto Spring Sakura Cherry Blossom Petals!
        ("material_create", {"name": "SakuraCanopyPink", "baseColor": [0.96, 0.54, 0.70, 1.0], "metallic": 0.0, "roughness": 0.56, "surfacePattern": "cherryBlossomPetals", "patternScale": 0.72}),
        ("material_create", {"name": "SakuraBlushIvory", "baseColor": [1.0, 0.76, 0.86, 1.0], "metallic": 0.0, "roughness": 0.50, "surfacePattern": "cherryBlossomPetals", "patternScale": 0.90}),
        # V7.8 Shader #56 (9th Self-Illuminated Shader!): Warm Backlit Japanese Kumiko Shoji Paper Lattice!
        ("material_create", {"name": "KyotoShojiGlow", "baseColor": [1.0, 0.88, 0.62, 1.0], "metallic": 0.0, "roughness": 0.44, "surfacePattern": "shojiPaperLattice", "patternScale": 1.15}),
        # Hinoki Cedar, Slate Pagoda Roof, Vermilion Bridge Lacquer, Mirror Koi Pond & Mossy Stepping Stones
        ("material_create", {"name": "HinokiDarkCedar", "baseColor": [0.22, 0.12, 0.07, 1.0], "metallic": 0.0, "roughness": 0.54, "surfacePattern": "stainedOakPlanks", "patternScale": 1.6}),
        ("material_create", {"name": "KyotoSlateRoof", "baseColor": [0.16, 0.18, 0.22, 1.0], "metallic": 0.14, "roughness": 0.42, "surfacePattern": "scales", "patternScale": 1.8}),
        ("material_create", {"name": "VermilionBridgeRed", "baseColor": [0.80, 0.10, 0.08, 1.0], "metallic": 0.08, "roughness": 0.22, "clearcoat": 0.85}),
        ("material_create", {"name": "GoldGiboshiCap", "baseColor": [0.96, 0.78, 0.26, 1.0], "metallic": 0.98, "roughness": 0.14}),
        ("material_create", {"name": "MirrorKoiPond", "baseColor": [0.04, 0.14, 0.18, 1.0], "metallic": 0.16, "roughness": 0.03, "clearcoat": 1.0, "clearcoatRoughness": 0.015, "surfacePattern": "waterRipples", "patternScale": 0.55}),
        ("material_create", {"name": "ZenGardenMoss", "baseColor": [0.18, 0.44, 0.16, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "emeraldMoss", "patternScale": 0.65}),
        ("material_create", {"name": "CherryTreeBark", "baseColor": [0.20, 0.13, 0.10, 1.0], "metallic": 0.0, "roughness": 0.82, "surfacePattern": "woodGrain", "patternScale": 1.8}),
        ("material_create", {"name": "SteppingGranite", "baseColor": [0.46, 0.45, 0.43, 1.0], "metallic": 0.0, "roughness": 0.64, "surfacePattern": "terrazzo", "patternScale": 1.8}),
        ("material_create", {"name": "WarmLanternPaper", "baseColor": [1.0, 0.84, 0.48, 1.0], "metallic": 0.0, "roughness": 0.20, "emissive": [1.0, 0.68, 0.24], "emissiveStrength": 7.5}),

        # Tranquil Mirror Koi Pond + Mossy Foreground & Background Garden Banks
        ("object_add_primitive", {"kind": "plane", "name": "KyotoMirrorPond", "size": 140.0, "translation": [0.0, 0.0, -16.0], "material": "MirrorKoiPond"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "GardenBankFG", "radius": 1.0, "translation": [0.0, -1.65, 9.2], "scale": [16.0, 1.85, 5.2], "material": "ZenGardenMoss"}),
        ("object_add_primitive", {"kind": "uvSphere", "name": "TeahouseIsland", "radius": 1.0, "translation": [-1.8, -1.55, -10.5], "scale": [12.0, 1.85, 6.2], "material": "ZenGardenMoss"}),
        ("object_add_terrain", {"name": "ArashiyamaMistyHills", "style": "alpinePeaks", "width": 62.0, "depth": 26.0, "maxHeight": 12.5, "resolution": 52, "seed": 781, "translation": [0.0, -0.8, -32.0], "valleyMaterial": "ZenGardenMoss", "rockMaterial": "KyotoSlateRoof", "snowMaterial": "SakuraCanopyPink"}),

        # Centerpiece Hero: V7.8 Lakeside Kyoto Zen Teahouse glowing with 9th Self-Illuminated Shader `shojiPaperLattice` (#56)!
        ("object_add_japanese_teahouse", {
            "name": "LakesideChashitsu",
            "width": 6.8,
            "height": 5.0,
            "timberMaterial": "HinokiDarkCedar",
            "roofMaterial": "KyotoSlateRoof",
            "shojiMaterial": "KyotoShojiGlow",
            "translation": [-2.2, 0.12, -9.2],
            "rotationDegrees": [0.0, 14.0, 0.0]
        }),

        # Right-Center Graceful Vermilion Japanese Moon Bridge arching over the Koi Pond!
        ("object_add_pagoda_bridge", {
            "name": "CrimsonKoiMoonBridge",
            "span": 7.2,
            "width": 1.75,
            "woodMaterial": "HinokiDarkCedar",
            "lacquerMaterial": "VermilionBridgeRed",
            "goldMaterial": "GoldGiboshiCap",
            "translation": [4.4, 0.02, -4.6],
            "rotationDegrees": [0.0, -32.0, 0.0]
        }),

        # Lush V7.8 Sakura Cherry Blossom Tree Grove framing BOTH sides of the Teahouse & Pond!
        ("object_add_sakura_tree", {
            "name": "SakuraHeroLeft",
            "height": 5.2,
            "barkMaterial": "CherryTreeBark",
            "blossomMaterial": "SakuraCanopyPink",
            "accentMaterial": "SakuraBlushIvory",
            "translation": [-5.8, 0.08, 1.4],
            "rotationDegrees": [0.0, 22.0, 0.0]
        }),
        ("object_add_sakura_tree", {
            "name": "SakuraHeroRight",
            "height": 4.9,
            "barkMaterial": "CherryTreeBark",
            "blossomMaterial": "SakuraBlushIvory",
            "accentMaterial": "SakuraCanopyPink",
            "translation": [6.0, 0.08, 1.8],
            "rotationDegrees": [0.0, -38.0, 0.0]
        }),
        ("object_add_sakura_tree", {
            "name": "SakuraIslandBack",
            "height": 5.6,
            "barkMaterial": "CherryTreeBark",
            "blossomMaterial": "SakuraCanopyPink",
            "accentMaterial": "SakuraBlushIvory",
            "translation": [-6.8, 0.12, -10.8],
            "rotationDegrees": [0.0, 75.0, 0.0]
        }),
        # Smooth organic Catmull-Clark subdivision on the foreground Sakura cherry blossom canopies!
        ("modifier_add", {"object": "SakuraHeroLeft", "kind": "subdivide", "levels": 1}),
        ("modifier_add", {"object": "SakuraHeroRight", "kind": "subdivide", "levels": 1}),

        # Organic S-Curved Zen Garden Stepping-Stone Walkway across the Koi Pond via V7.8 `scene_create_stepping_stone_path`!
        ("scene_create_stepping_stone_path", {
            "start": [-0.6, 0.06, 5.2],
            "end": [-1.8, 0.08, -5.6],
            "count": 10,
            "curveAmplitude": 0.95,
            "stoneRadius": 0.46,
            "material": "SteppingGranite",
            "namePrefix": "KoiSteppingStone"
        }),

        # Warm Glowing Stone Garden Lanterns along the Pond Edge
        ("object_add_lantern_post", {"name": "KyotoGardenLampL", "height": 2.4, "baseRadius": 0.16, "armReach": 0.30, "translation": [-4.0, 0.12, 3.8], "ironMaterial": "HinokiDarkCedar", "glassMaterial": "WarmLanternPaper"}),
        ("object_add_lantern_post", {"name": "KyotoGardenLampR", "height": 2.4, "baseRadius": 0.16, "armReach": 0.30, "translation": [3.8, 0.12, 3.6], "rotationDegrees": [0.0, 180.0, 0.0], "ironMaterial": "HinokiDarkCedar", "glassMaterial": "WarmLanternPaper"}),

        # Rose-Gold Spring Alpenglow Dawn Sky (`alpineDawn`) + Soft Morning Mist + AgX Golden Hour Grade!
        ("environment_set", {
            "preset": "alpineDawn",
            "backgroundColor": [0.62, 0.38, 0.44],
            "exposureStops": -0.38,
            "ambientIntensity": 0.36,
            "hdriRotationDegrees": 18.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "KyotoSpringDawnSun", "kind": "directional", "position": [22.0, 11.5, 10.0], "target": [-1.0, 2.5, -8.0], "color": [1.0, 0.82, 0.68], "intensity": 5.2, "castsShadows": True}),
        ("object_add_light", {"name": "TeahouseShojiSpill", "kind": "point", "position": [-2.0, 2.0, -6.5], "color": [1.0, 0.74, 0.34], "intensity": 34.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "goldenHour", "filmGrain": 0.09, "anamorphicGlare": 0.40, "chromaticAberration": 0.06, "vignetteIntensity": 0.18}),
        ("configure_atmosphere", {
            "fogDensity": 0.0085,
            "fogColor": [0.88, 0.68, 0.72],
            "fogHeightFalloff": 0.09,
            "fogBaseHeight": 2.0,
            "fogStartDistance": 12.0,
            "fogMaxOpacity": 0.46
        }),
        ("object_add_camera", {"name": "KyotoSakuraCam", "position": [0.25, 2.45, 9.8], "target": [-0.35, 2.35, -9.0], "focalLengthMM": 25.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "KyotoSakuraCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 11.5, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("KyotoSakuraTeahouseKoiBridge", calls)


def build_neuschwanstein_winter_fairytale():
    """59th Flagship Showcase (MacPoly V7.9 — 236 Native MCP Tools · 58 Built-In 3D Metal Shaders · 1-Click Master Light Scaler!):
    Neuschwanstein Bavarian winter fairytale palace perched atop a snow-dusted Alpine crag beneath the northern Aurora Borealis (`auroraNight`),
    featuring V7.9 `#57 frostedSnowSparkle` glistening crystalline snowbanks & pine caps, `#58 stainedTudorTimber` Bavarian half-timbered lodge,
    an arched stone mountain bridge over a mirror alpine tarn, and a seeded `scene_create_pine_forest` of snow-laden conifers!"""
    macpoly_path = os.path.join(EXAMPLES, "NeuschwansteinWinterFairytale.macpoly")
    usdz_path = os.path.join(EXAMPLES, "NeuschwansteinWinterFairytale.usdz")
    png_path = os.path.join(EXAMPLES, "NeuschwansteinWinterFairytale.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "NeuschwansteinWinterFairytale"}),

        # V7.9 Shaders #57 Frosted Snow Sparkle & #58 Bavarian Tudor Timber + Castle Palette
        ("material_create", {"name": "AlpinePowderSnow", "baseColor": [0.95, 0.97, 1.0, 1.0], "metallic": 0.0, "roughness": 0.40, "clearcoat": 0.25, "clearcoatRoughness": 0.12, "surfacePattern": "frostedSnowSparkle", "patternScale": 1.35}),
        ("material_create", {"name": "BavarianTudorPlaster", "baseColor": [0.92, 0.87, 0.78, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "stainedTudorTimber", "patternScale": 1.15}),
        ("material_create", {"name": "BavarianLimestone", "baseColor": [0.76, 0.74, 0.70, 1.0], "metallic": 0.0, "roughness": 0.68, "surfacePattern": "brick", "patternScale": 1.35}),
        ("material_create", {"name": "RoyalCobaltSlate", "baseColor": [0.09, 0.17, 0.34, 1.0], "metallic": 0.16, "roughness": 0.36, "clearcoat": 0.40, "surfacePattern": "scales", "patternScale": 2.6}),
        ("material_create", {"name": "PalaceFinialGold", "baseColor": [0.98, 0.78, 0.30, 1.0], "metallic": 0.96, "roughness": 0.18}),
        ("material_create", {"name": "BanquetWindowGlow", "baseColor": [1.0, 0.80, 0.34, 1.0], "metallic": 0.0, "roughness": 0.14, "emissive": [1.0, 0.64, 0.18], "emissiveIntensity": 4.8}),
        ("material_create", {"name": "GlacierTarnWater", "baseColor": [0.03, 0.07, 0.14, 1.0], "metallic": 0.08, "roughness": 0.022, "clearcoat": 0.96, "surfacePattern": "waterRipples", "patternScale": 1.05}),
        ("material_create", {"name": "AlpineGraniteCrag", "baseColor": [0.24, 0.27, 0.32, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "incaPolygonalStone", "patternScale": 1.15}),
        ("material_create", {"name": "SpruceCedarBark", "baseColor": [0.15, 0.09, 0.055, 1.0], "metallic": 0.0, "roughness": 0.86, "surfacePattern": "woodGrain", "patternScale": 2.4}),
        ("material_create", {"name": "SpruceEvergreen", "baseColor": [0.024, 0.095, 0.058, 1.0], "metallic": 0.0, "roughness": 0.72, "surfacePattern": "emeraldMoss", "patternScale": 2.8}),
        ("material_create", {"name": "WroughtLanternIron", "baseColor": [0.08, 0.09, 0.11, 1.0], "metallic": 0.88, "roughness": 0.34}),

        # Shimmering midnight Alpine glacier tarn reflecting the glowing palace spires & Aurora!
        ("object_add_primitive", {"name": "GlacierMirrorTarn", "kind": "plane", "size": 80.0, "translation": [0.0, 0.0, -10.0], "material": "GlacierTarnWater"}),

        # Sweeping left & right foreground snowbanks sparkling with V7.9 #57 frostedSnowSparkle!
        ("object_add_terrain", {"name": "LeftSnowbank", "style": "rollingHills", "size": 16.0, "heightScale": 1.25, "resolution": 40, "seed": 791, "translation": [-9.6, -0.35, 2.2], "material": "AlpinePowderSnow"}),
        ("object_add_terrain", {"name": "RightSnowbank", "style": "rollingHills", "size": 16.0, "heightScale": 1.35, "resolution": 40, "seed": 792, "translation": [9.8, -0.35, 2.0], "material": "AlpinePowderSnow"}),

        # Dramatic Bavarian Alpine granite crag pedestal + soaring snow-clad mountain backdrop!
        ("object_add_terrain", {"name": "CastleRockyCrag", "style": "alpinePeaks", "size": 21.0, "heightScale": 5.2, "resolution": 48, "seed": 793, "translation": [0.6, -0.25, -14.8], "material": "AlpineGraniteCrag"}),
        ("object_add_terrain", {"name": "AlpineBackdropLeft", "style": "alpinePeaks", "size": 36.0, "heightScale": 18.5, "resolution": 48, "seed": 794, "translation": [-16.5, -0.6, -31.0], "material": "AlpinePowderSnow"}),
        ("object_add_terrain", {"name": "AlpineBackdropRight", "style": "alpinePeaks", "size": 38.0, "heightScale": 20.0, "resolution": 48, "seed": 795, "translation": [17.5, -0.6, -32.0], "material": "AlpinePowderSnow"}),

        # HERO: V7.9 Neuschwanstein Fairytale Palace seated solidly into the granite crag!
        ("object_add_fairytale_castle", {
            "name": "NeuschwansteinPalace",
            "scaleFactor": 1.08,
            "stoneMaterial": "BavarianLimestone",
            "slateRoofMaterial": "RoyalCobaltSlate",
            "goldMaterial": "PalaceFinialGold",
            "windowGlowMaterial": "BanquetWindowGlow",
            "translation": [0.5, 1.85, -14.5],
            "rotationDegrees": [0.0, -10.0, 0.0]
        }),

        # Left Foreground Hero: Bavarian Half-Timbered Gatehouse Lodge clad in V7.9 #58 stainedTudorTimber!
        ("object_add_swiss_chalet", {
            "name": "BavarianTudorGatehouse",
            "width": 4.8,
            "depth": 4.2,
            "height": 4.1,
            "timberMaterial": "BavarianTudorPlaster",
            "roofStoneMaterial": "AlpinePowderSnow",
            "windowMaterial": "BanquetWindowGlow",
            "translation": [-7.4, 0.12, -1.6],
            "rotationDegrees": [0.0, 28.0, 0.0]
        }),

        # Arched Stone Alpine Bridge spanning the glacier tarn toward the castle approach!
        ("object_add_arched_bridge", {
            "name": "MarienAlpineBridge",
            "span": 8.4,
            "width": 1.85,
            "archRise": 1.60,
            "material": "BavarianLimestone",
            "translation": [0.2, 0.02, -5.8],
            "rotationDegrees": [0.0, 6.0, 0.0]
        }),
        ("object_add_lantern_post", {"name": "BridgeLanternLeft", "ironMaterial": "WroughtLanternIron", "glassMaterial": "BanquetWindowGlow", "translation": [-3.0, 0.42, -4.6]}),
        ("object_add_lantern_post", {"name": "BridgeLanternRight", "ironMaterial": "WroughtLanternIron", "glassMaterial": "BanquetWindowGlow", "translation": [3.4, 0.42, -5.4]}),

        # Hero Flanking Snow-Laden Conifers + Seeded Organic Alpine Pine Forest (`scene_create_pine_forest`)!
        ("object_add_snowy_pine", {"name": "HeroPineRightFront", "height": 6.8, "tiers": 7, "barkMaterial": "SpruceCedarBark", "foliageMaterial": "SpruceEvergreen", "snowMaterial": "AlpinePowderSnow", "translation": [6.8, 0.15, -1.0]}),
        ("object_add_snowy_pine", {"name": "HeroPineRightMid", "height": 5.6, "tiers": 6, "barkMaterial": "SpruceCedarBark", "foliageMaterial": "SpruceEvergreen", "snowMaterial": "AlpinePowderSnow", "translation": [8.6, 0.25, -6.2]}),
        ("object_add_snowy_pine", {"name": "HeroPineLeftFar", "height": 6.4, "tiers": 6, "barkMaterial": "SpruceCedarBark", "foliageMaterial": "SpruceEvergreen", "snowMaterial": "AlpinePowderSnow", "translation": [-10.2, 0.25, -8.5]}),
        ("scene_create_pine_forest", {
            "center": [0.5, 0.1, -18.5],
            "count": 14,
            "innerRadius": 9.8,
            "outerRadius": 18.5,
            "minHeight": 4.4,
            "maxHeight": 7.8,
            "seed": 79,
            "barkMaterial": "SpruceCedarBark",
            "foliageMaterial": "SpruceEvergreen",
            "snowMaterial": "AlpinePowderSnow"
        }),

        # Magical Arctic Aurora Borealis Winter Night Sky + Balanced Moonlight & Warm Castle Glow!
        ("environment_set", {
            "preset": "auroraNight",
            "backgroundColor": [0.02, 0.05, 0.11],
            "exposureStops": -0.44,
            "ambientIntensity": 0.20,
            "hdriRotationDegrees": 22.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "AlpineMoonKey", "kind": "directional", "position": [-18.0, 16.0, 14.0], "target": [0.5, 4.5, -14.0], "color": [0.72, 0.86, 1.0], "intensity": 3.4, "castsShadows": True}),
        ("object_add_light", {"name": "CastleWarmUplight", "kind": "point", "position": [0.6, 3.8, -9.2], "color": [1.0, 0.70, 0.30], "intensity": 20.0, "castsShadows": False}),
        ("object_add_light", {"name": "TudorLodgeGlow", "kind": "point", "position": [-5.0, 1.8, 0.4], "color": [1.0, 0.74, 0.36], "intensity": 12.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.10, "anamorphicGlare": 0.40, "chromaticAberration": 0.07, "vignetteIntensity": 0.24}),
        ("configure_atmosphere", {
            "fogDensity": 0.0075,
            "fogColor": [0.10, 0.18, 0.32],
            "fogHeightFalloff": 0.085,
            "fogBaseHeight": 2.4,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.46
        }),
        ("object_add_camera", {"name": "FairytaleCastleCam", "position": [0.2, 2.55, 11.4], "target": [0.2, 5.1, -14.5], "focalLengthMM": 23.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "FairytaleCastleCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 16.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("NeuschwansteinWinterFairytale", calls)


def build_pandora_floating_crystal_citadel():
    """60TH FLAGSHIP GRAND MILESTONE SHOWCASE (MacPoly V8.0 — 240 NATIVE MCP TOOLS · 60 BUILT-IN 3D METAL SHADERS · 18 PROCEDURAL HDRI SKY DOMES!):
    Mystical Pandora twilight sky (`bioluminescentTwilight` #17) featuring a giant luminous ringed gas-giant moon and teal-magenta aurora veils
    above a shimmering mirror lagoon reflecting the levitating V8.0 `FloatingCrystalCitadel` infused with MacPoly's 60th Shader `#60 galaxyNebulaCrystal`
    (10th self-illuminated 3D shader!), orbiting `scene_create_floating_islands` archipelago, foreground marble viewing dais draped in `#59 damaskRoyalSilk`
    royal crimson-gold banners, and glowing bioluminescent lagoon coral clusters!"""
    macpoly_path = os.path.join(EXAMPLES, "PandoraFloatingCrystalCitadel.macpoly")
    usdz_path = os.path.join(EXAMPLES, "PandoraFloatingCrystalCitadel.usdz")
    png_path = os.path.join(EXAMPLES, "PandoraFloatingCrystalCitadel.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "PandoraFloatingCrystalCitadel"}),

        # V8.0 Shaders #59 Royal Damask Silk & #60 Galaxy Nebula Crystal (60th Shader · 10th Self-Illuminated!)
        ("material_create", {"name": "GalaxyNebulaCore", "baseColor": [0.22, 0.56, 0.98, 1.0], "metallic": 0.08, "roughness": 0.10, "clearcoat": 0.90, "clearcoatRoughness": 0.05, "iridescence": 0.45, "surfacePattern": "galaxyNebulaCrystal", "patternScale": 0.92}),
        ("material_create", {"name": "RoyalDamaskBanner", "baseColor": [0.58, 0.08, 0.18, 1.0], "metallic": 0.14, "roughness": 0.52, "sheenColor": [0.98, 0.80, 0.40], "sheenRoughness": 0.35, "surfacePattern": "damaskRoyalSilk", "patternScale": 1.35}),
        ("material_create", {"name": "LevitatingBasaltCrag", "baseColor": [0.16, 0.19, 0.26, 1.0], "metallic": 0.04, "roughness": 0.74, "surfacePattern": "incaPolygonalStone", "patternScale": 1.05}),
        ("material_create", {"name": "CitadelPearlMarble", "baseColor": [0.88, 0.90, 0.95, 1.0], "metallic": 0.0, "roughness": 0.24, "clearcoat": 0.35, "surfacePattern": "marble", "patternScale": 1.4}),
        ("material_create", {"name": "AstralCrownGold", "baseColor": [0.98, 0.78, 0.30, 1.0], "metallic": 0.96, "roughness": 0.16}),
        ("material_create", {"name": "PandoraLagoonWater", "baseColor": [0.03, 0.12, 0.22, 1.0], "metallic": 0.08, "roughness": 0.020, "clearcoat": 0.96, "surfacePattern": "waterRipples", "patternScale": 0.90}),
        ("material_create", {"name": "BioCoralCyan", "baseColor": [0.08, 0.88, 0.92, 1.0], "metallic": 0.0, "roughness": 0.32, "surfacePattern": "bioluminescentCoral", "patternScale": 1.6}),
        ("material_create", {"name": "RunicObsidianStone", "baseColor": [0.12, 0.14, 0.20, 1.0], "metallic": 0.12, "roughness": 0.42, "surfacePattern": "bioluminescentRunes", "patternScale": 1.1}),

        # Shimmering Pandora twilight mirror sea reflecting the levitating citadel & giant gas moon!
        ("object_add_primitive", {"name": "PandoraMirrorLagoon", "kind": "plane", "size": 90.0, "translation": [0.0, 0.0, -12.0], "material": "PandoraLagoonWater"}),

        # HERO: V8.0 Floating Crystal Citadel suspended majestically above the mirror lagoon!
        ("object_add_floating_citadel", {
            "name": "PandoraCrystalCitadel",
            "scaleFactor": 1.0,
            "rockMaterial": "LevitatingBasaltCrag",
            "marbleMaterial": "CitadelPearlMarble",
            "crystalMaterial": "GalaxyNebulaCore",
            "goldMaterial": "AstralCrownGold",
            "translation": [0.0, 6.2, -13.2],
            "rotationDegrees": [0.0, 14.0, 0.0]
        }),

        # Orbiting Levitating Sky-Island Archipelago framing the backdrop cleanly (`scene_create_floating_islands`)!
        ("scene_create_floating_islands", {
            "center": [0.0, 7.6, -21.0],
            "count": 8,
            "innerRadius": 11.5,
            "outerRadius": 22.0,
            "minElevation": -2.2,
            "maxElevation": 4.2,
            "seed": 84,
            "rockMaterial": "LevitatingBasaltCrag",
            "crystalMaterial": "GalaxyNebulaCore"
        }),

        # Foreground Marble Sanctuary Pier & Twin Royal Damask Silk Ceremonial Banners (`#59 damaskRoyalSilk`)!
        ("object_add_primitive", {"name": "SanctuaryPierDeck", "kind": "cube", "size": 1.0, "translation": [0.0, 0.22, 3.8], "scale": [10.6, 0.44, 3.4], "material": "CitadelPearlMarble"}),
        ("object_add_primitive", {"name": "RunicAltarStep", "kind": "cylinder", "size": 1.0, "translation": [0.0, 0.56, 3.4], "scale": [2.2, 0.28, 2.2], "material": "RunicObsidianStone"}),

        # Twin foreground ceremonial banners on clean flanking gold masts + crossbars showcasing V8.0 Shader #59 `damaskRoyalSilk`!
        ("object_add_primitive", {"name": "BannerPoleLeft", "kind": "cylinder", "size": 1.0, "translation": [-4.65, 2.22, 3.2], "scale": [0.09, 3.60, 0.09], "material": "AstralCrownGold"}),
        ("object_add_primitive", {"name": "BannerCrossbarLeft", "kind": "cube", "size": 1.0, "translation": [-4.05, 3.92, 3.38], "scale": [1.35, 0.09, 0.09], "rotationDegrees": [0.0, 18.0, 0.0], "material": "AstralCrownGold"}),
        ("object_add_primitive", {"name": "RoyalDamaskBannerLeft", "kind": "cube", "size": 1.0, "translation": [-4.05, 2.55, 3.38], "scale": [1.18, 2.65, 0.06], "rotationDegrees": [0.0, 18.0, 0.0], "material": "RoyalDamaskBanner"}),

        ("object_add_primitive", {"name": "BannerPoleRight", "kind": "cylinder", "size": 1.0, "translation": [4.65, 2.22, 3.2], "scale": [0.09, 3.60, 0.09], "material": "AstralCrownGold"}),
        ("object_add_primitive", {"name": "BannerCrossbarRight", "kind": "cube", "size": 1.0, "translation": [4.05, 3.92, 3.38], "scale": [1.35, 0.09, 0.09], "rotationDegrees": [0.0, -18.0, 0.0], "material": "AstralCrownGold"}),
        ("object_add_primitive", {"name": "RoyalDamaskBannerRight", "kind": "cube", "size": 1.0, "translation": [4.05, 2.55, 3.38], "scale": [1.18, 2.65, 0.06], "rotationDegrees": [0.0, -18.0, 0.0], "material": "RoyalDamaskBanner"}),

        # Centerpiece Faceted Nebula Crystal Relic hovering above the foreground runic pedestal!
        ("object_add_gemstone", {"name": "ForegroundAstralCrystal", "cut": "brilliant", "radius": 0.62, "material": "GalaxyNebulaCore", "translation": [0.0, 1.38, 3.4]}),

        # Bioluminescent Coral Reefs glowing along the shallow lagoon waters!
        ("object_add_coral_reef", {"name": "LagoonCoralLeft", "radius": 2.0, "height": 2.1, "coralMaterial": "LevitatingBasaltCrag", "polypMaterial": "BioCoralCyan", "translation": [-7.2, -0.1, -2.8]}),
        ("object_add_coral_reef", {"name": "LagoonCoralRight", "radius": 2.0, "height": 2.1, "coralMaterial": "LevitatingBasaltCrag", "polypMaterial": "BioCoralCyan", "translation": [7.4, -0.1, -2.6]}),

        # V8.0 #17 `bioluminescentTwilight` 1024x512 FP16 Sky Dome (Giant Gas Moon + Bioluminescent Veils + Starfield!)
        ("environment_set", {
            "preset": "bioluminescentTwilight",
            "backgroundColor": [0.02, 0.05, 0.14],
            "exposureStops": -0.36,
            "ambientIntensity": 0.24,
            "hdriRotationDegrees": 14.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "GasMoonRimKey", "kind": "directional", "position": [-18.0, 18.0, 10.0], "target": [0.0, 6.0, -13.2], "color": [0.68, 0.88, 1.0], "intensity": 4.2, "castsShadows": True}),
        ("object_add_light", {"name": "CitadelNebulaBounce", "kind": "point", "position": [0.0, 7.6, -9.8], "color": [0.85, 0.42, 1.0], "intensity": 44.0, "castsShadows": False}),
        ("object_add_light", {"name": "PierWarmAccent", "kind": "point", "position": [0.0, 2.8, 6.2], "color": [1.0, 0.84, 0.62], "intensity": 24.0, "castsShadows": False}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "kodak2383", "filmGrain": 0.08, "anamorphicGlare": 0.46, "chromaticAberration": 0.08, "vignetteIntensity": 0.22}),
        ("configure_atmosphere", {
            "fogDensity": 0.0068,
            "fogColor": [0.10, 0.20, 0.38],
            "fogHeightFalloff": 0.075,
            "fogBaseHeight": 3.0,
            "fogStartDistance": 14.0,
            "fogMaxOpacity": 0.42
        }),
        ("object_add_camera", {"name": "PandoraCitadelCam", "position": [0.0, 2.85, 11.8], "target": [0.0, 6.1, -13.2], "focalLengthMM": 23.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "PandoraCitadelCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 5.6, "focusDistance": 16.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("PandoraFloatingCrystalCitadel", calls)


def build_bora_bora_coral_atoll_bungalows():
    """61st Flagship Showcase (MacPoly V8.1 — 244 Native MCP Tools · 62 Built-In 3D Metal Shaders · 14-Core Parallel HDRI Engine!):
    Crystal-clear Polynesian paradise under V8.0 `#18 sunlitCoralAtoll` zenith sky featuring a Bora Bora Overwater Bungalow resort boardwalk
    (`scene_create_lagoon_resort_pier`), shimmering `#44 crystalWaterCaustics` turquoise shallows, iconic Mount Otemanu volcanic peak clad in V8.1
    `#61 basaltHexColumns`, gilded `#62 solarGoldLeaf` pier lanterns, tropical yacht & coral reefs!"""
    macpoly_path = os.path.join(EXAMPLES, "BoraBoraCoralAtollBungalows.macpoly")
    usdz_path = os.path.join(EXAMPLES, "BoraBoraCoralAtollBungalows.usdz")
    png_path = os.path.join(EXAMPLES, "BoraBoraCoralAtollBungalows.png")

    calls = [
        ("scene_new", {"template": "empty", "name": "BoraBoraCoralAtollBungalows"}),

        # V8.1 Shaders #61 Giant's Causeway Basalt & #62 Florentine 24k Gold Leaf + Polynesian Lagoon Palette
        ("material_create", {"name": "OtemanuHexBasalt", "baseColor": [0.22, 0.28, 0.22, 1.0], "metallic": 0.0, "roughness": 0.78, "surfacePattern": "basaltHexColumns", "patternScale": 0.45}),
        ("material_create", {"name": "FlorentineGoldLeaf", "baseColor": [1.0, 0.82, 0.30, 1.0], "metallic": 0.96, "roughness": 0.16, "surfacePattern": "solarGoldLeaf", "patternScale": 1.6}),
        ("material_create", {"name": "TurquoiseLagoonCaustics", "baseColor": [0.06, 0.72, 0.82, 1.0], "metallic": 0.04, "roughness": 0.035, "clearcoat": 0.94, "surfacePattern": "crystalWaterCaustics", "patternScale": 0.55}),
        ("material_create", {"name": "SunBleachedTeak", "baseColor": [0.58, 0.38, 0.22, 1.0], "metallic": 0.0, "roughness": 0.68, "surfacePattern": "stainedOakPlanks", "patternScale": 1.5}),
        ("material_create", {"name": "WovenPalmThatch", "baseColor": [0.84, 0.65, 0.32, 1.0], "metallic": 0.0, "roughness": 0.84, "surfacePattern": "wovenRattan", "patternScale": 2.6}),
        ("material_create", {"name": "VillaWarmGlass", "baseColor": [0.16, 0.38, 0.46, 1.0], "metallic": 0.12, "roughness": 0.06, "clearcoat": 0.96, "surfacePattern": "shojiPaperLattice", "patternScale": 0.95}),
        ("material_create", {"name": "YachtGlossWhite", "baseColor": [0.96, 0.97, 0.99, 1.0], "metallic": 0.05, "roughness": 0.12, "clearcoat": 0.90}),
        ("material_create", {"name": "YachtCanvasSail", "baseColor": [0.98, 0.96, 0.92, 1.0], "metallic": 0.0, "roughness": 0.62}),
        ("material_create", {"name": "TropicalCoralSand", "baseColor": [0.94, 0.88, 0.72, 1.0], "metallic": 0.0, "roughness": 0.80, "surfacePattern": "desertSandRipples", "patternScale": 1.2}),
        ("material_create", {"name": "LushAtollMoss", "baseColor": [0.12, 0.44, 0.18, 1.0], "metallic": 0.0, "roughness": 0.76, "surfacePattern": "emeraldMoss", "patternScale": 1.4}),

        # Shimmering crystal-turquoise Bora Bora coral lagoon floor!
        ("object_add_primitive", {"name": "BoraBoraLagoonSea", "kind": "plane", "size": 140.0, "translation": [0.0, 0.0, -25.0], "material": "TurquoiseLagoonCaustics"}),

        # HERO: V8.1 Overwater Bungalow Resort Pier (`scene_create_lagoon_resort_pier`)!
        ("scene_create_lagoon_resort_pier", {
            "pairs": 3,
            "spacingZ": 8.6,
            "pierHalfOffset": 7.1,
            "startZ": 6.0,
            "timberMaterial": "SunBleachedTeak",
            "thatchMaterial": "WovenPalmThatch",
            "glowMaterial": "VillaWarmGlass"
        }),

        # Gilded Florentine 24k Gold Leaf (`#62 solarGoldLeaf`) Pier Entrance Bollard Lanterns!
        ("object_add_lantern_post", {"name": "PierLanternLeft", "height": 2.5, "ironMaterial": "FlorentineGoldLeaf", "glassMaterial": "VillaWarmGlass", "translation": [-1.25, 1.32, 3.2]}),
        ("object_add_lantern_post", {"name": "PierLanternRight", "height": 2.5, "ironMaterial": "FlorentineGoldLeaf", "glassMaterial": "VillaWarmGlass", "translation": [1.25, 1.32, 3.2]}),
        ("object_add_lantern_post", {"name": "PierLanternMidL", "height": 2.5, "ironMaterial": "FlorentineGoldLeaf", "glassMaterial": "VillaWarmGlass", "translation": [-1.25, 1.32, -5.2]}),
        ("object_add_lantern_post", {"name": "PierLanternMidR", "height": 2.5, "ironMaterial": "FlorentineGoldLeaf", "glassMaterial": "VillaWarmGlass", "translation": [1.25, 1.32, -5.2]}),

        # Iconic Volcanic Mount Otemanu Spire Peak rising majestically behind the lagoon in V8.1 `#61 basaltHexColumns`!
        ("object_add_terrain", {"name": "MountOtemanuVolcano", "style": "alpinePeaks", "width": 54.0, "depth": 38.0, "maxHeight": 19.0, "resolution": 56, "seed": 811, "skirtBase": False, "translation": [4.5, -0.5, -48.0], "valleyMaterial": "LushAtollMoss", "rockMaterial": "OtemanuHexBasalt", "snowMaterial": "OtemanuHexBasalt"}),
        ("object_add_terrain", {"name": "MountPahiaFlank", "style": "alpinePeaks", "width": 42.0, "depth": 34.0, "maxHeight": 13.5, "resolution": 48, "seed": 814, "skirtBase": False, "translation": [-22.0, -0.5, -46.0], "valleyMaterial": "LushAtollMoss", "rockMaterial": "OtemanuHexBasalt", "snowMaterial": "OtemanuHexBasalt"}),
        ("object_add_terrain", {"name": "AtollMotuIsletLeft", "style": "rollingHills", "width": 22.0, "depth": 18.0, "maxHeight": 2.4, "resolution": 36, "seed": 812, "skirtBase": False, "translation": [-22.0, -0.35, -30.0], "valleyMaterial": "TropicalCoralSand", "rockMaterial": "LushAtollMoss", "snowMaterial": "LushAtollMoss"}),
        ("object_add_terrain", {"name": "AtollMotuIsletRight", "style": "rollingHills", "width": 24.0, "depth": 18.0, "maxHeight": 2.6, "resolution": 36, "seed": 813, "skirtBase": False, "translation": [24.0, -0.35, -32.0], "valleyMaterial": "TropicalCoralSand", "rockMaterial": "LushAtollMoss", "snowMaterial": "LushAtollMoss"}),

        # Sleek White Luxury Sailing Yacht gliding across the open turquoise channel at the end of the pier!
        ("object_add_sailing_yacht", {
            "name": "LagoonCatamaranYacht",
            "hullMaterial": "YachtGlossWhite",
            "mastMaterial": "FlorentineGoldLeaf",
            "sailMaterial": "YachtCanvasSail",
            "translation": [-1.8, 0.05, -24.5],
            "rotationDegrees": [0.0, 56.0, 0.0]
        }),

        # V8.0 #18 `sunlitCoralAtoll` 1024x512 FP16 Zenith Sky + Bright Equatorial Sun & Fuji Velvia Tropical Color!
        ("environment_set", {
            "preset": "sunlitCoralAtoll",
            "backgroundColor": [0.22, 0.68, 1.0],
            "exposureStops": -0.42,
            "ambientIntensity": 0.40,
            "hdriRotationDegrees": 15.0,
            "hdriBackgroundBlur": 0.0,
            "hdriVisibleInBackground": True
        }),
        ("object_add_light", {"name": "PolynesianEquatorialSun", "kind": "directional", "position": [22.0, 24.0, 14.0], "target": [0.0, 2.0, -14.0], "color": [1.0, 0.96, 0.88], "intensity": 6.4, "castsShadows": True}),
        ("configure_post_process", {"preset": "cinema", "toneMapper": "agx", "colorLook": "fujiVelvia", "filmGrain": 0.05, "anamorphicGlare": 0.28, "chromaticAberration": 0.04, "vignetteIntensity": 0.14}),
        ("configure_atmosphere", {
            "fogDensity": 0.0038,
            "fogColor": [0.58, 0.88, 0.96],
            "fogHeightFalloff": 0.06,
            "fogBaseHeight": 2.5,
            "fogStartDistance": 22.0,
            "fogMaxOpacity": 0.34
        }),
        ("object_add_camera", {"name": "BoraBoraResortCam", "position": [0.0, 4.35, 11.4], "target": [0.0, 4.2, -22.0], "focalLengthMM": 23.0, "setActive": True}),
        ("scene_save", {"path": macpoly_path}),
        ("export_usdz", {"outputPath": usdz_path, "allowLoss": ["all"]}),
        ("render_frame", {"engine": "pathtracer", "camera": "BoraBoraResortCam", "width": 960, "height": 600, "spp": 96, "bounces": 8, "denoise": True, "apertureFStop": 8.0, "focusDistance": 16.0, "outputPath": png_path, "includeBase64Image": False}),
    ]
    run_mcp_session("BoraBoraCoralAtollBungalows", calls)


if __name__ == "__main__":
    os.makedirs(EXAMPLES, exist_ok=True)
    builders = [
        ("MechanicalShowcase", build_mechanical_showcase),
        ("SculptedVaseStudio", build_sculpted_vase_studio),
        ("PhysicsDominoDrop", build_physics_domino_drop),
        ("ModernPavilion", build_modern_pavilion),
        ("AlpineLandscape", build_alpine_landscape),
        ("ArticulatedRobot", build_articulated_robot),
        ("CinematicWatchMacro", build_cinematic_watch_macro),
        ("SciFiSpacecraft", build_scifi_spacecraft),
        ("MistyLanternGarden", build_misty_lantern_garden),
        ("JewelersAtelier", build_jewelers_atelier),
        ("CosmicObservatory", build_cosmic_observatory),
        ("VenetianCanalBridge", build_venetian_canal_bridge),
        ("MidCenturyLounge", build_midcentury_lounge),
        ("IridescentArtGallery", build_iridescent_art_gallery),
        ("GrandChessAtelier", build_grand_chess_atelier),
        ("ConcertGrandPiano", build_concert_grand_piano),
        ("CoastalLighthouseStorm", build_coastal_lighthouse_storm),
        ("RenaissanceCathedral", build_renaissance_cathedral),
        ("BotanicalConservatory", build_botanical_conservatory),
        ("KyotoAutumnTemple", build_kyoto_autumn_temple),
        ("JadeTeaCeremony", build_jade_tea_ceremony),
        ("HypercarStudioReveal", build_hypercar_studio_reveal),
        ("HighlandCastleKeep", build_highland_castle_keep),
        ("LeicaOpticalAtelier", build_leica_optical_atelier),
        ("StradivariusLuthierAtelier", build_stradivarius_luthier_atelier),
        ("MediterraneanSailingSunset", build_mediterranean_sailing_sunset),
        ("ArtDecoStarportNoir", build_art_deco_starport_noir),
        ("AlpineExpressViaduct", build_alpine_express_viaduct),
        ("SaharaOasisTwilight", build_sahara_oasis_twilight),
        ("CappadociaSunriseBalloons", build_cappadocia_sunrise_balloons),
        ("VersaillesCrystalBallroom", build_versailles_crystal_ballroom),
        ("DeepSeaBathysphere", build_deep_sea_bathysphere),
        ("SamuraiDojoArmory", build_samurai_dojo_armory),
        ("LunarCraterOutpost", build_lunar_crater_outpost),
        ("VictorianClocktowerFog", build_victorian_clocktower_fog),
        ("CosmicBiplaneOdyssey", build_cosmic_biplane_odyssey),
        ("CelestialHarpObservatory", build_celestial_harp_observatory),
        ("ArcticAirshipGalleon", build_arctic_airship_galleon),
        ("NotreDamePipeOrgan", build_notre_dame_pipe_organ),
        ("AlhambraZelligeCourtyard", build_alhambra_zellige_courtyard),
        ("VolcanicMayanSanctuary", build_volcanic_mayan_sanctuary),
        ("GatsbyJazzLounge", build_gatsby_jazz_lounge),
        ("NeoTokyoCyberAlley", build_neo_tokyo_cyber_alley),
        ("RedPlanetColonyOutpost", build_red_planet_colony_outpost),
        ("EmeraldForestVikingFjord", build_emerald_forest_viking_fjord),
        ("KintsugiCelestialSanctuary", build_kintsugi_celestial_sanctuary),
        ("SantoriniSunsetVilla", build_santorini_sunset_villa),
        ("AtlantisBioluminescentTemple", build_atlantis_bioluminescent_temple),
        ("SwissAlpineChaletMotorcycle", build_swiss_alpine_chalet_motorcycle),
        ("TajMahalAlpenglowPalace", build_taj_mahal_alpenglow_palace),
        ("GoldenGateTwilightBay", build_golden_gate_twilight_bay),
        ("DutchWindmillTulipCanals", build_dutch_windmill_tulip_canals),
        ("CyberRainStormSkyline", build_cyber_rain_storm_skyline),
        ("VenetianCarnivalGondolaPiazza", build_venetian_carnival_gondola_piazza),
        ("ParisianAstralPortalEiffel", build_parisian_astral_portal_eiffel),
        ("MachuPicchuAndeanCondorTemple", build_machu_picchu_andean_condor_temple),
        ("PetraRoseCityTreasuryCanyon", build_petra_rose_city_treasury_canyon),
        ("KyotoSakuraTeahouseKoiBridge", build_kyoto_sakura_teahouse_koi_bridge),
        ("NeuschwansteinWinterFairytale", build_neuschwanstein_winter_fairytale),
        ("PandoraFloatingCrystalCitadel", build_pandora_floating_crystal_citadel),
        ("BoraBoraCoralAtollBungalows", build_bora_bora_coral_atoll_bungalows),
    ]
    requested = set(sys.argv[1:])
    ran = 0
    for name, fn in builders:
        if not requested or name in requested:
            fn()
            ran += 1
    print(f"Generated {ran} MacPoly V8.1 showcase example(s) successfully!")
