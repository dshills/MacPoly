# Wear and Dirt

Rub edges bare, gather dirt in corners, and add dust, drips, fingerprints and wetness. MacPoly reads the object's own shape, with its modifiers, and writes the result into ordinary image maps. Open **UV & Materials**, choose **Materials**, select a shape and open **Wear and Dirt**. Automation uses the MCP tool `object_wear`.

## Start

Pick **Painted Metal**, **Bare Metal**, **Wood**, **Stone** or **Plastic**. The preset is applied at once and its widths follow the size of the object. Then change the sliders and choose **Apply Changes**. Each application is one undo step. **Cancel** stops it and changes nothing.

| Setting | Effect |
| --- | --- |
| Amount | How strongly the wear or dirt covers the material |
| Width | How far it reaches from an edge or a corner. It is measured on the object before its scale, so it looks the same everywhere, whatever the UV layout |
| Breakup | 0 is an even band. For edges, 100 leaves scattered chips. For dirt, it makes blotches |
| Color | The color of the bared material, or of the dirt |
| Metal, Roughness | The finish of worn edges. Dirt is always dull and never metallic |
| Image size | 256 to 4096 pixels. Larger images show finer chips and take longer |
| Shuffle | Another arrangement of chips and blotches |

## Dust, drips, fingerprints and wetness

Each has one slider, from 0 (off) to 100. They can be used alone or together with worn edges and dirt.

| Slider | Effect |
| --- | --- |
| Dust | Settles on surfaces that face up and lie open. Sheltered places and undersides stay clean |
| Drips | Dark streaks that start at ledges and tops, and fade on their way down |
| Fingerprints | Smudges the size of real fingertips. They show most on glossy surfaces |
| Wetness | Water lies on top first, then runs down the sides, and at 100 soaks everything in the open. Wet places are darker and shinier |

They follow the way the object stands when you apply them. After turning it over, choose **Update Wear**.

Edges count as worn where the surface turns outward by 35° or more, including small bevels and roundings. Smooth round shapes have none. The same settings on the same shape always give the same pixels.

## The original material

The object gets a material of its own. The original stays in the project, and other objects that use it do not change. Turn on **Also on other objects with this material** to include them.

- **Remove** puts the original back exactly as it was.
- **Edit Original Material** shows the material below the wear. Change it there, then choose **Update Wear**. Applying always starts from the original, so wear never builds up.
- Putting another material on the object makes that one the new original.
- Colors, images and node materials all work. Nodes are turned into images first. An object with several materials gets a set of images for each one.

When the shape, its UVs or the original material changes, the section says **Wear is out of date**. Choose **Update Wear** to make it again. Moving the object does not need an update. Neither does turning or scaling it, unless it has dust, drips, fingerprints or wetness.

## Materials with a real size

On a material that keeps its [real size](REAL_MATERIALS.md), wear lies on top as a layer of its own, so wood grain and pores stay as sharp as before. Other apps cannot show that layer. Exported files get the material without its wear, and the export report says so.

## UVs

Every part of the surface needs its own place in the UV map. If it has none, the section offers **Unwrap and Add Wear**. If images on the object rely on the present UVs, the unwrap goes into a second UV map and those images stay where they are.

## Limits

- Marble, brick and the other patterns under **Coat, Glass and Pattern**, ray portals, and missing or HDR images cannot be turned into images. The section says which one is in the way.
- Generated shapes need **Convert Copy to Mesh** before they can be unwrapped. Objects made only of instances need to become a mesh first.
- Mirrored and repeated parts that share one place in the UV map also share their wear.
- Only the object's own surface counts. Dirt does not gather where two separate objects touch.
- Wear is made from the resting shape. It does not change as a character moves. An animated original keeps its resting values.
- Up to 32 materials on one object.

## Files

GLB, USD and Blender files receive the finished color, metal and roughness images. OBJ receives the color image. FBX receives it too, and the metal and roughness images go beside the file, packed for the engine. USD holds one UV map for each mesh, so it refuses an object whose wear uses a second map while other images, such as bumps, use the first. The settings stay in MacPoly, and the Blender export says so. A project with wear needs MacPoly 1.13.0 or later to open, or 1.17.0 or later when it uses dust, drips, fingerprints or wetness, or wear on a material with a real size. Projects without it are unchanged.

## MCP

`object_wear` has the actions `apply`, `remove` and `inspect`. `apply` starts from the object's present settings, or from `preset`, and changes only what is passed:

```json
{"object": "Crate", "action": "apply", "preset": "wood", "edgeWidth": 0.02, "seed": 4, "unwrap": true}
```

`dust`, `drips`, `fingerprints` and `wetness` take 0 to 1, and 0 removes that effect.

`unwrap` and `includeSharing` are off unless requested. `inspect` reports whether the object is ready, whether its wear is up to date, and which objects share its material.
