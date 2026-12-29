# Automotive challenge · Hypercar on rollers

In a clean checkout with a built MacPolyCLI and Blender installed, run the following command with a new output directory.

```sh
python3 -B Scripts/Parity/challenge_car.py .build/DerivedData/Build/Products/Debug/macpoly .build/car-run
```

The [driver](../Scripts/Parity/challenge_car.py) starts with the corrected Hypercar Studio Reveal. It uses MCP to add five rotation keys per wheel at 24 fps, saves a new project, then reopens it in a fresh process. One full revolution about world X takes one second. The four brake assemblies must remain stationary. All original mesh and material files must remain byte-identical in the new project. The script also checks the source and delivered project's contents after export.

The CLI must reject an unapproved export without writing a file. For this disposable test alone, the script explicitly allows the loss of lighting and materials. [Blender](../Scripts/Parity/challenge_car_blender.py) imports the resulting GLB offline. At every frame from 0 through 24 inclusive, each application's eight world matrices are checked against the analytic rotations, scales and hub centers within 0.00001 in matrix norm. The probe also checks mesh object names, wheel and brake triangle counts, material assignments, shared meshes and selected Principled factors.

## First run

At `ee0c3f245` on M4 Pro, the Debug CLI took 0.305 s for authoring and save, 0.634 s for reopen and 200 evaluations, and 0.761 s for approved export. These times include CLI launches. Blender 5.3.0 took 0.303 s for import, excluding launch. One run under background load establishes a baseline only.

All 39 mesh objects arrived. Each set of four wheels and four brakes retained its own shared mesh. The largest matrix errors were 1.35 × 10⁻¹⁵ in MacPoly and 2.11 × 10⁻⁶ in Blender. The first export requested only lighting approval, yet the carbon weave on ForgedCarbonAero and hexagonal pattern on IntakeMesh arrived as plain materials. The GLB had no textures. The delivery is incomplete for appearance.

Read `report.json` for observed losses and timings, `denied.json` and `approved.json` for approvals, and `native.json` and `blender.json` for the sampled matrices. A successful probe measures delivery and identifies plain materials. It does not certify rendered appearance, lighting reconstruction, motion blur or reciprocal Blender editing.

## Delivering the surface patterns

GLB preflight now lists the materials whose procedural patterns it will omit. For the unbaked car, approving lighting alone must leave the destination untouched. Approving both `lighting` and `materials` intentionally produces plain PBR materials for the two patterned surfaces. The expected status for that route in `report.json` is `reported loss`.

For a textured delivery, work on a copy. In MCP, run `texture_set` with `{"objects":["Intakes"],"size":512,"padding":2,"name":"AtlasIntakes"}`, then `scene_save` to a new package. The following check isolates the baked part because other car parts still use live patterns.

```sh
.build/DerivedData/Build/Products/Debug/macpoly export .build/Intakes.macpoly \
  --object Intakes --format glb --output .build/Intakes.glb --allow-loss lighting --json
```

The Intakes test produced two sets of 512 × 512 images. Blender read 104 distinct RGB values in one color map and 82 in the other. All four color and packed surface images matched the saved PNG bytes. Both normal maps matched every decoded RGB pixel after accounting for the reversed green channel in glTF. This isolates texture transport on one part. The next check covers the complete car.

## Full-car delivery

Run the [bake challenge](../Scripts/Parity/challenge_car_bake.py) in a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_car_bake.py .build/DerivedData/Build/Products/Debug/macpoly .build/car-bake
```

The driver keeps an editable control in `unbaked/Roll.macpoly` and writes a separate `Roll.macpoly` for delivery. The control must refuse export with only lighting approved. A direct six-part bake initially failed on Underside. The driver therefore calls MCP `uv_unwrap_and_pack` on that object before `texture_set`. It selects every mesh using either procedural material. After reopening the baked copy, only lighting loss is allowed. The final car is `Roll.glb` in the output root.

The [offline reader](../Scripts/Parity/challenge_car_bake_blender.py) matches the six parts’ triangles by local vertex coordinates and winding. It follows the imported shader connections, checks texture pixels against the native PNGs and samples the base color at each originally patterned triangle’s UV centroid. Metallic values must match the original material within half an 8-bit step and clearcoat weights within 0.00001. It also repeats the motion checks. See `control.json`, `bake.json`, `approved.json`, `textures.json` and `report.json` for the measurements.

On `558da3c45`, Debug on M4 Pro took 8.52 s to unwrap, bake and save, then 2.10 s to reopen and export. Blender 5.3.0 took 0.72 s to import the 8,247,952-byte GLB. A second run took 10.36 s, 0.86 s and 0.21 s respectively and produced a byte-identical GLB. Both runs used the same CLI under varying background load. All 39 mesh objects arrived. Three texture sets carried eight images, six at 1024 × 1024 and two at 128 × 128. The 10,220 patterned triangles sampled 51 to 66 distinct RGB values per part and source material.

This delivery retains motion and varied surface textures at the tested scale. The five area lights and environment still need reconstruction. Scaling the baked parts stretches their patterns. The probe does not establish equivalent shading under relighting or judge the weave at close range.
