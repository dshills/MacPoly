# Beautiful at every step

Item A of docs/BLENDER_BACKLOG.md. Davin: "I want it to go, wow, look at that... beautiful at every step... sometimes you have to reduce it down to a small outline so you can work on it."

## What each moment shows today (main, aff6e75e; from reading the code)

| Moment | Today | Cause |
| --- | --- | --- |
| First launch, new project | A gray 2 m cube, half below the ground line, no shadow | `DocumentSnapshot.makeDefault` centers it on the origin; `DocumentEditorState.shadingMode` starts as `.solid` |
| Opening a file | Nothing until all of it is read, then gray shapes, even in a lit scene | `MacPolyDocumentController.openDocument` shows the window after reading; `.solid` ignores materials and lights |
| Adding an object | Gray, 0.5 base color | `MaterialResource` default, and `.solid` |
| Selecting | Every triangle edge drawn in orange over the object | `encodeOverlaysPass` step 2 draws `wireIndexBuffer` |
| Editing | Dark cage on gray | `appendEditModeComponents`, `.solid` |
| Material shading | Real materials, but no shadow, ground or smoothed edges | Studio rig casts no shadow; FXAA only when the project asks for it |

## The view

- **V-01 Beautiful is the normal view.** Real materials, a key light with a soft shadow, light from all around, a ground, and smooth edges.
- **V-02 The stage is only a view.** It is never saved in a project, exported, or in a final picture. It is an app preference. Davin picked Golden Hour on 2026-12-23, so that is the default, in dark and light. Isolated sessions such as tests start without a look.
- **V-03 A project's own light wins.** With its own lights, fog or sky picture, the project is shown in them. Otherwise it stands on the stage. Choosing a built-in sky keeps the stage and lights it with that sky's sun, shade and ground, for agents and in the app. The untouched key light of a new project becomes that sun, so final pictures match. A project saved with a sky before this opens in Scene Light as it always has.
- **V-04 Ground.** At height 0, or at the scene's lowest point if that is lower. It receives shadow, fades into the background, and cannot be picked. From below it is a dark sheet of glass with the grid on it, and nothing in front of the shapes. Under it the background gets darker.
- **V-05 One switch.** Beautiful or Working, one click or key, there and back to the same view. Working is today's Solid, grid and full outlines; in light mode its canvas is darker, because plain shapes are nearly white, and its axes are ribbons that stand out from it. Views in a scene's own light have the same canvas. Wireframe keeps the bright one for its dark lines. In a scene with its own light the button has a sun instead of sparkles and says so. The five shading modes stay.
- **V-06 Quiet grid.** Fine lines on the ground that fade with distance. Full strength in Working.
- **V-07 Selection is a rim.** One line around the silhouette instead of all edges. Hidden parts show a fainter line (not built yet: today the line is equally strong everywhere).
- **V-08 Edit mode keeps the material.** Thin edges that contrast with the surface under them; selected parts in orange. On the stage a selected edge is a ribbon 2.5 points wide with a dark border, and selected faces have one around their outline. From 3,000 edges the border goes, and from 30,000 they are hairlines again. The plain view keeps its hairlines.
- **V-10 New shapes fit in.** A quickly added shape is as large as the middle one of its neighbors, in steps of half and a quarter, and never larger than usual. Typed measurements stay exact.
- **V-09 Smooth on an M1 mini.** 60 frames per second at 2560 by 1440 for the starter scenes. In heavy scenes, soft shadow and edge smoothing step down while the view turns and return when it stops.
- **V-11 Smooth edges in every light.** A still view averages its frames also in Scene Light and Material, not only on the stage. While it moves, a quick filter softens the edges. Smoke and the path tracer have their own way.

## The moments

- **M-01 New project.** A small still life of three editable shapes with fitting materials, not a cube. "Empty" stays available. `makeDefault` itself is untouched, because files, tests and MCP use it.
- **M-02 Opening.** A project opens in its beautiful view with nothing selected. No waiting picture: the largest examples read in about 0.2 seconds. The time to the first drawn frame is still to be measured.
- **M-03 New objects.** Stand on the ground, shown in a finish from the look's own small palette, a different one each time. The finish is only displayed: no material is stored, and exports gain none. Imported parts without a material get the same.
- **M-04 Coming back.** The same view angle and look as when the project was closed. Kept in the app's preferences for the last 60 projects, not in the project.

## Three looks to choose from

| | Gallery | Golden Hour | Showroom |
| --- | --- | --- | --- |
| Feeling | A calm sunlit museum room | Outdoors, just before sunset | A product photograph |
| Light mode | Warm white plaster, wide soft shadow | Low sun, long shadow, peach horizon | White sweep, crisp highlights |
| Dark mode | Same room at night, one pool of warm light | Blue hour, last glow on the horizon | Black, with bright rim lights and a sheen on the ground |
| New objects | Glazed ceramic, oak, brass | Terracotta, sandstone, copper | Lacquer, brushed metal, glass |

## Groundwork shared by all three

`StageLook.swift` (values), `StageDome.swift` (reflection map), `StageShaderSource.swift` and `StageRenderer.swift` (background, ground, shadow, grid), later `SelectionRim.swift`. Hooks: one in `MetalViewportRenderer.drawViewport`, one in `ViewportNSView.syncRendererFromState`.

## Checks

1. With the stage off, live frames are identical to before, byte for byte. Final pictures are identical with it on or off.
2. The stage never reaches `OffscreenRenderer`, the path tracers, exports or saved files.
3. Text and handles stay readable on each look in dark, light and Increase Contrast.
4. Frame times with the stage on and off, for three scenes, on the M1 mini.
