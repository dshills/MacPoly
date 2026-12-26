# Material Nodes

Build a surface from patterns, pictures and colors, and watch the material change while you work. MacPoly turns the nodes into ordinary images for color, metal, roughness, bumps and glow, so the result looks the same in every view and travels to other apps.

## Your first material

1. Select a shape and give it a material. Open the node editor and choose its material graph.
2. Add a **Noise** node. It makes soft clouds.
3. Add a **Color Ramp** and connect the noise to it. Pick two or three colors, such as rust and steel.
4. Connect the ramp to **Color** on the **Surface** node. The shape changes at once.
5. Connect the same noise to a **Bump** node, and the bump to **Bumps** on the Surface node. Now the pattern has depth.

You can also start from a ready material and change it. Each is an ordinary set of nodes.

Every change is one undo step. An input of the Surface node without a connection stays a plain value and makes no image.

## Match Voronoi cells from Blender

Choose **Lapis Mosaic** in **Ready Materials** or pass `lapisMosaic` to `material_nodes_apply_ready`. The UV map places cobalt tiles on the surface. The distance to each border controls color, metallic reflectance and raised gold inlays. Increase Scale for smaller tiles. Lower Randomness to make them more regular.

In **Voronoi Cells**, choose **Sampling → Blender**. Use the same vector, scale and randomness as Blender 5.3 with **3D**, **Detail 0** and **Normalize** off. Cells, Second Nearest, Soft Cells and Cell Borders correspond to F1, F2, Smooth F1 and Distance to Edge. Round, Diamond and Square correspond to Euclidean, Manhattan and Chebychev distance. Softness maps to Smoothness. Cell Borders measures Euclidean distance. Its extra Color and Position sockets provide the nearest cell, a MacPoly extension.

Older materials retain MacPoly sampling unless you opt in. Blender sampling requires `blender-voronoi.v1` and uses the baked maps for Metal. Standalone Metal source export is unavailable for these nodes.

Run `bash Scripts/Parity/voronoi.sh <new-directory> <built-products-directory>` on Apple silicon. This compares 26 UV sheets against Blender 5.3.0 Cycles. The test includes negative coordinates, a nonzero Z coordinate, two randomness levels and three distance metrics. It checks the distance output and, for round cells, RGB colors. At 128 × 128 pixels per sheet, mean absolute error in 8-bit sRGB fell from 37.081 levels to below 0.000001 across 1,277,952 channels. The largest difference fell from 238 levels to one. This comparison covers the baked color map, excluding shader lighting and geometry.

## Match waves from Blender

Choose **Ripple Enamel** in **Ready Materials** or pass `rippleEnamel` to `material_nodes_apply_ready`. The graph uses the same wave to place raised rings, mix gold with teal enamel and vary metallic reflectance. Move the Mapping node’s offset to change the center or adjust Scale for more rings.

In a **Wave** node, choose **Spacing → Blender** and set **Distortion** to zero. Match the source vector coordinates, Scale and Phase Offset. Use Smooth for Sine, Saw for Sawtooth and Triangle for Triangle. In Rings mode, the Diagonal option measures the full 3D radius like Blender’s Spherical direction. X, Y and Z measure around the chosen axis. For rings centered on the UV map, connect Texture Coordinates → UV through Mapping with Move set to (−0.5, −0.5, 0).

Blender spacing measures from the vector origin, changes wave frequency and starts the smooth profile at its low point. Nonzero Distortion still uses MacPoly noise. The live material baker supplies ordinary color and surface maps to Metal. Standalone Metal source export is unavailable for Blender spacing. Saved graphs default to MacPoly spacing. Only graphs using Blender spacing request `blender-wave.v1` and reader 1.17.0.

Run `bash Scripts/Parity/waves.sh <new-directory> <build-products>` to compare 24 undistorted textures with Blender 5.3 Cycles. The test snaps the unlit shader to the centers of a 128 × 128 grid with offset (−0.5, −0.5, 0.17), Scale 3.7 and Phase −0.41. It compares the baked grayscale PNG channel against an sRGB8 encoding of Blender’s linear OpenEXR values. Across 393,216 texels, the mean absolute difference went from 77.49 levels with the original spacing to zero with Blender spacing. All original sheets retained their exact pixels. These figures describe this sampling grid and quantization only.

## Nodes

### Inputs

| Node | What it does |
| --- | --- |
| Texture Coordinates | Where a point lies, on the UV map or on the object itself. |
| Fresnel | How strongly a surface facing you reflects. |
| Number | One number to use in several places. |
| Color | One color to use in several places. |

### Patterns and Images

| Node | What it does |
| --- | --- |
| Noise | Soft clouds, grime and natural variation. |
| Voronoi Cells | Cells, scales, cracks, pebbles and dots. |
| Checker | Two colors in alternating squares. |
| Wave | Bands or rings, for wood grain, marble and ripples. |
| Image | A picture from this project. |
| Gradient | A smooth fade in a line, a circle or a ball. |
| Bricks | Rows of bricks or tiles with mortar. |
| Magic | Swirling psychedelic colors. |
| White Noise | A random number or color for every point or cell. |

### Color

| Node | What it does |
| --- | --- |
| Color Ramp | Turns a number into colors along a gradient. |
| Mix Colors | Blends two colors, such as Multiply, Screen or Overlay. |
| Color Curves | Reshapes brightness or each color channel with a curve. |
| Hue and Saturation | Shifts hue, strength of color and brightness. |
| Brightness and Contrast | Makes a color lighter, darker, stronger or flatter. |
| Gamma | Darkens or lightens the middle tones. |
| Invert | Swaps light and dark. |
| Separate Color | Splits a color into three numbers. |
| Combine Color | Builds a color from three numbers. |
| Color to Gray | The brightness of a color as a number. |

### Bumps

| Node | What it does |
| --- | --- |
| Bump | Raises and lowers the surface from light and dark. |
| Normal Map | Reads fine surface detail from a normal map image. |

### Placement

| Node | What it does |
| --- | --- |
| Mapping | Moves, turns and stretches a pattern. |
| Separate XYZ | Splits a position into X, Y and Z. |
| Combine XYZ | Builds a position from X, Y and Z. |
| Vector Math | One calculation on positions or directions. |

### Numbers

| Node | What it does |
| --- | --- |
| Math | One calculation on up to three numbers. |
| Map Range | Stretches one range of numbers onto another. |
| Clamp | Keeps a number between two limits. |

### Surface

| Node | What it does |
| --- | --- |
| Surface | The finished surface: color, metal, roughness, bumps, glow and see-through areas. |

A Color Ramp holds 1 to 32 colors. A Color Curves node has one curve for all channels and one each for red, green and blue, with 2 to 16 points. Colors in automation are linear.

## Following a shape

Patterns normally lie on the flat UV map, so they can break at a seam. Choose an object to follow, and patterns use its real shape instead and run across seams.

The object needs a UV map in which every face has its own place. If it has none, allow MacPoly to make one. When the shape changes later, the material says that it is out of date. Update it to make the images again. If the object is deleted, the material keeps its look and says which shape is missing.

## Image size

Choose 256, 512, 1024, 2048 or 4096 pixels. 1024 suits most objects. Larger images show finer detail, take longer and make the project bigger.

## Copies and removal

- A duplicate starts with the same images. Changing one leaves the other as it is.
- A material that comes from a library brings its nodes, pictures and images along. When both you and the library changed it, you choose one version as a whole.
- Replacing a picture that an Image node uses needs an update of the material.
- Removing the nodes keeps the look as ordinary images.

## Files

The nodes stay in MacPoly. Exports carry the images made from them and say so. A picture inside an Image node is not exported by itself.

| Format | Color and opacity | Metal and roughness | Bumps | Glow |
| --- | --- | --- | --- | --- |
| GLB | Image | Image | Image | Image |
| USD | Image | Image | Image | Image |
| Blender | Image | Image | Image | Image |
| FBX | Image | Average value | Image | Image |
| OBJ | Color image | Average value | No | No |

USD and OBJ hold one UV map for each mesh. MacPoly writes the one that the images use. USD refuses a mesh whose images use different maps. GLB limits glow colors to 1 and says when it does.

A project with live nodes, a picture inside a node or one of the newer nodes needs MacPoly 1.14.0 or later to open. Other projects are unchanged.

## Edge Tint and reusable colors

In the material Node Editor choose **Edge Tint** on a visual graph. Pick Pearl, Amber, Peacock or the finish from another material. Orbit the shape. Color A keeps the original pattern, and Color B takes over near the silhouette. Adjust the Fresnel node’s IOR and Mix Colors’ Color B to change the effect. Each insertion has independent controls and undoes in one step.

### Link a color network

Drop a PNG, JPEG, HEIC or TIFF from Finder into the visual Node Editor. MacPoly stores the picture in the project and connects it to Base Color in one undo step. With no active material it creates one for the selection. Existing cards stay on the canvas, so you can reconnect the old color later. If colors are linked, the new image applies to the group.

Give two materials different surface finishes, such as matte stone and polished metal. In the Node Editor, choose the second material and open **Link Color**. Select the first material under **Link Color from**. It must have a live visual graph in this project.

- Edit the ramp, picture or pattern on either material. Drag a slider to preview both, then release to save the update in one undo step. **Linked** shows the group size and lets you jump between members.
- The shared network includes the nodes feeding the Surface color, including Edge Tint when present. Other surface inputs stay local. A wire from a shared node into another local input still carries that node’s changes. Card positions, image sizes and followed objects remain local.
- **Make Color Local** keeps an editable copy and its current appearance. Choosing another group moves just the active material. Deleting the original material leaves the other members linked.
- Save and reopen a MacPoly project to continue editing the group. A reader must support `material-color-groups.v1`. Exports carry the baked appearance.

### Copy without linking

For an independent color network, open the More menu and choose **Reuse Color Nodes**. Pick a source material from the same scene. MacPoly copies the nodes feeding its surface color and reconnects them to this surface. Texture nodes keep their image references. Prior nodes stay available, and other channels keep their original connections.

The viewport, CPU and Metal path tracers recognize Fresnel directly driving the amount of a regular Mix Colors connected to Base Color. Leave IOR and Normal unconnected and use a constant Color B or a Color node there. The baked texture holds the face-on result. The renderer blends that result toward Color B by the fifth power of one minus the absolute view cosine. Exported images and unsupported graph shapes retain the baked appearance.

## Limits

- Except for Edge Tint, visual nodes produce images. Volumes and real displacement are outside this graph.
- Up to 512 nodes and 2,048 connections in one material.
- An Image node reads one picture, not a set of UDIM tiles.
- Color groups belong to a single project and cannot be nested. **Reuse Color Nodes** makes an independent copy, even on a previously linked material.

## Automation

| MCP tool | Use |
| --- | --- |
| `material_nodes_catalog` | List nodes with their sockets, settings, ranges and choices, and the ready materials |
| `material_nodes_get` | Read the nodes, image size, followed object and problems of a material |
| `material_nodes_set` | Build a material from a list of nodes and links |
| `material_nodes_edit` | Add, change, connect, disconnect and remove nodes as one undo step |
| `material_nodes_apply_ready` | Apply a ready material |
| `material_nodes_update` | Make the images again |
| `material_nodes_remove` | Remove the nodes and keep the look |

```json
{"material": "Paint", "resolution": 1024, "followObject": "Crate", "unwrap": true,
 "nodes": [
   {"id": "noise", "kind": "noiseTexture", "settings": {"scale": 12}},
   {"id": "ramp", "kind": "colorRamp", "ramp": [{"position": 0, "color": [0.2, 0.05, 0.02]}, {"position": 1, "color": [0.6, 0.6, 0.6]}]},
   {"id": "out", "kind": "principledOutput"}],
 "links": [{"from": "noise.Fac", "to": "ramp.Fac"}, {"from": "ramp.Color", "to": "out.BaseColor"}]}
```

`unwrap` is off unless requested. The command-line tool has no commands for materials. Use `macpoly mcp` instead.
