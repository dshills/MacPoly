# Real Materials

MacPoly comes with 103 materials: woods, stones, bricks, walls, metals, fabrics, leather, ceramic, soil, bark, leaves, paint, plastic, glass, skin, water, honey, syrup and caramel. They are in the [asset library](ASSET_LIBRARY.md). MacPoly draws every one of them itself, so there are no outside pictures or licenses to think about.

## Skin at portrait scale

In **UV & Materials → Coat, Glass and Pattern**, enable **Skin profile** on an
opaque, nontransmitting material. Start with **Scattering** at 0.45. The red,
green and blue sliders set distances in millimeters. The defaults are 2.4,
0.95 and 0.5 mm. Work at real size, with one world unit per meter. A scale
error changes the apparent thickness of an ear. **Skin tint** colors light
coming through the surface. **Normal detail** multiplies the existing normal
map strength, from 0 to 2. It leaves the roughness map alone.

**Mask with packed red** uses the red channel of the metallic and roughness
texture to vary scattering. Black blocks scattering and white keeps its full
strength. Green and blue still control roughness and metal. Without a map the
strength is uniform. Avoid using a red occlusion channel as a skin mask unless
you want that pattern. A texture set needs red for occlusion, so its derived
surface disables the mask and reports that change.

Set strength to zero to turn off the effect while keeping the settings.
Turn off **Skin profile** to return to the earlier glow with the existing
strength and tint. Old files and library presets keep their earlier behavior.
A saved profile requires a reader that supports `skin-profile.v1`.

MCP `material_create` accepts `subsurface`, `subsurfaceColor`, `skinRadiusMM`,
`skinMask` and `skinDetail`. To edit, send `automation_run` a version 1 request
with a `material.set` command, the `materialID` and the same fields in
`settings`. Use `materials.list` to read the settings. Scripts use the same
`material.add` or `material.set` commands. Any of the three skin fields opts
in. Set `skinRadiusMM` to `[0, 0, 0]` without other skin fields to reset.

```python
import macpoly
with macpoly.script("Portrait", needs=["material.read", "material.edit"]) as scene:
    face, = scene.materials()  # Single-material study
    face.set(subsurface=0.45, subsurface_color=[1, 0.38, 0.22],
             skin_radius_mm=[2.4, 0.95, 0.5], skin_mask=False, skin_detail=1)
```

The Metal tracer samples nearby diffuse lighting from explicit lights at
the first visible surface. Indirect lighting stays local. The viewport uses
a directional wrap approximation. CPU renders omit the native skin profile.
For active profiles, `render-tiles --engine cpu` (with or without shutter)
and `sequence` exports that render scene strips issue one
`RENDER_CPU_SKIN_APPROXIMATION` warning on stderr or in JSON `warnings`.
The `render --engine pathtracer` command requires Metal ray tracing.
See the [portrait study](../Scripts/Portrait/README.md#skin-comparison) for
the limits and matched renders.

## Color that depends on depth

Honey is almost clear in a thin thread and amber in a full jar. Any see-through material can do that. In **UV & Materials**, raise **Color depth**: it's the distance after which light has the material's color. Thin places are paler, and deep ones are darker. At 0 the surface is tinted once, however thick the object is.

When you put honey, syrup or another material with a color depth from the library on an object, the depth is fitted to that object. A drop and a full jar then both have the color you saw in the library. Objects of very different size each get a material of their own. Change **Color depth** afterwards when you want true sizes, where a drop is paler than a jar.

Scripts and agents set it as `tintDepth`. `asset_library` with `use` fits it too.

## Soft edges

Real things have no perfectly sharp edges. In **UV & Materials**, raise **Soft edges**, and hard edges catch the light as if they were a little rounded, in the working view and in final pictures. No triangles are added, so the outline of the object stays sharp.

About 12 mm suits a wooden crate and 4 mm a sword. The width is measured in the real world. Small faces get a narrower rounding by themselves, so their middle stays flat. Edges in a groove and edges that bend by less than 30 degrees stay as they are, and separate objects that touch do not blend into each other.

For a game, make a [texture set](TEXTURE_SETS.md). The soft edges are then in its normal map, and the setting goes back to 0.

Facets that meet at less than 60 degrees get a narrower line, and none below 30, so a low-poly barrel keeps its facets.
Scripts and agents set it as `softEdges`, in meters.

## Real size

Each material knows how large it is. A brick is as long as a real brick, on a doll's house and on a tower, and stretching an object does not stretch its pattern. No UV map is needed.

Open **UV & Materials**, choose **Materials**, and open **Real Size**.

| Setting | Effect |
| --- | --- |
| Keep the true size on every object | On: measured in the real world. Off: the pictures follow the UV map |
| Picture width | How much of the real world one picture covers, from 1 mm to 10 m |
| Turn | Turns the pattern |
| Run along the longer side | Lets wood grain follow the length of a beam or a board |
| Move with the shape | Follows the UV map instead, for characters and other shapes that bend. **UV map width** then sets the scale |

Downloaded materials use the tile dimensions supplied by the provider. For example, a tile that measures 1 m across and 2 m high repeats twice across a 2 m wall and once up it. Changing **Picture width** keeps those proportions. If the provider gives no dimensions, the pictures follow the UV map until you turn on **Real Size**.

It works with your own pictures too. Turn it on for any material that has a color picture.

So that a large wall does not show the same knot again and again, stone, plaster and concrete are mixed from overlapping places, boards each come from another part of the wood, and rows of bricks trade places. Woven cloth and other regular patterns simply repeat.

## Limits

- [Texture painting](TEXTURE_PAINTING.md) needs the real size turned off first, because paint follows the UV map.
- On curved surfaces, the CPU renderer uses the nearest-facing side for repeating tiles. Metal blends the projections where sides meet.
- Other apps lay the pictures out by the UV map, so the pattern can change size in exported files. The export report names the materials.
- Projects that use a real size need MacPoly 1.17.0 or later to open.

## For developers

The surfaces are drawn by `Sources/PolyGeometry/src/pg_synth*.cpp`, and named in `Sources/PolyCore/RealMaterials.swift`. No pictures are kept in git. `Scripts/make_materials.sh` runs while the app is built. It draws the library once for each version of the maker, and keeps it in `~/Library/Caches/MacPoly/Materials`.

The library in the app carries pictures 256 pixels wide, about 8 MB for everything. `RealMaterialLibrary.finish` draws the full ones when a material is dragged, used or linked, and keeps the last twelve in memory. A project always holds the full pictures of the materials it uses. Opening a library project itself shows the small ones. `pg_jpeg_write` writes the pictures, because the system's JPEG writer halves the color channels, and that blurs relief.

To draw the library by hand:

```bash
macpoly make-materials --output ~/Desktop/Materials --family Wood
```

## Copies that differ

Bricks, planks, crates and stones often share one shape and one material, and then a wall looks stamped. Open **Vary the Copies** in the Material tab and turn on *Make each copy a little different*. It starts with a gentle setting.

- **Tone** makes copies lighter, darker, warmer or cooler.
- **Shine** makes them smoother or rougher. Mirrors stay mirrors.
- **Show another part of the pictures** moves pictures and patterns, so that no two planks have the same knot. It needs an opaque material whose pictures repeat.

Each object and each scattered piece keeps its look when you move it, save it or play an animation. The working view and final pictures show the same. A wall that is a single mesh counts as one copy. Files for games and for Blender do not carry the differences: all copies look alike there, and MacPoly says so when you export.

## For agents and scripts

`material_vary_copies` has the actions `set`, `remove` and `inspect`, with `materials`, `tone`, `shine` and `shift`.


`material_real_size` has the actions `set`, `remove` and `inspect`. `set` starts from the present values and changes only what is passed: `meters`, `spread` (`repeat`, `scatter`, `boards` or `rows`) with `count` and `along`, `followsLength`, `turn`, and `movesWithShape` with `uvMeters` for shapes that bend.
