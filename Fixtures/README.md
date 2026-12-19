# MacPoly Development Fixtures & Reference Artifacts

This directory stores deterministic development fixtures used by acceptance and regression tests (`specs/ACCEPTANCE.md`).

## Contents

- `textures/blade_quadrants.png` — Programmatically generated 4-quadrant sRGB PNG texture with distinct colored quadrants, front directional arrow, and contrasting back detail used on the reference `Windmill.macpoly` blades. The installed `Examples/Windmill.macpoly` embeds its own content-addressed copy under `images/<sha256>.png` and requires no external files.

## Regenerating Reference Examples & Fixtures

All reference assets (`Examples/Windmill.macpoly`, `Examples/StarterProp.macpoly`, `Examples/Windmill.glb`, `Examples/Tower.obj`, and `Fixtures/textures/blade_quadrants.png`) are built purely through normal MacPoly editor commands via `WindmillBuilder` and `StarterPropBuilder` in `Tests/MacPolyIntegrationTests/WindmillBuilder.swift`.

To regenerate all canonical artifacts:

```sh
MACPOLY_UPDATE_EXAMPLES=1 xcodebuild test \
  -project MacPoly.xcodeproj \
  -scheme MacPoly-Metal \
  -only-testing:MacPolyIntegrationTests/AcceptanceIntegrationTests/testWindmillFullEndToEndWalkthrough
```

## Deterministic Performance Fixtures (`ACCEPTANCE.md` §3)

- **Seed 421 — 50,000-triangle grid**: `MeshHandle.sinusoidGrid(quadsX: 250, quadsZ: 100, sizeX: 10.0, sizeZ: 4.0, amplitude: 0.05, seed: 421)`
- **Seed 421 — 250,000-triangle grid**: `MeshHandle.sinusoidGrid(quadsX: 500, quadsZ: 250, sizeX: 20.0, sizeZ: 10.0, amplitude: 0.08, seed: 421)`
