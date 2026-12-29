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
