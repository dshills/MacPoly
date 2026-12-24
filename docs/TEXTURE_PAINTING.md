# Texture Painting

Paint color, roughness, metal and height straight onto an object, in layers. Open **UV & Materials**, choose **Paint**, select a shape and turn on **Brush is on**. Automation uses the MCP tool `object_paint`.

## Start

Drag on the shape. The first stroke makes a layer above the material. The original material stays below and can come back at any time. Hold Option and drag to look around.

If something is in the way, the panel says what it is and offers the fix:

| Message | What to do |
| --- | --- |
| Unwrap needed | Choose **Unwrap**. Images already on the object stay where they are |
| Made with nodes or several UV maps | Choose **Turn into Images**. Removing all layers brings the original back. Glow, glass, sheen and depth that nodes make keep one value over the whole surface |
| Shared material | Paint shows on every object with this material. **Make Its Own** gives this object a copy. Unwrapping and turning into images need that copy first, because the other objects have UV maps of their own |
| Shared places | Mirrored or repeated parts use the same place in the UV map, so they share their paint |
| Several UV squares | Choose **Use Separate Images** to give each square an image of its own (UDIM) |

One stroke paints one material. Click a part with another material to switch to it.

## Tools

| Tool | Effect |
| --- | --- |
| Brush | Puts down the channels that are on |
| Erase | Takes paint off the chosen layer |
| Smear, Blur | Drag or soften the paint of the chosen layer |
| Clone | Copies another place. Option-click to pick it |
| Fill | Fills the whole object, the selected faces, one UV piece, or a connected area of similar color |
| Gradient | Drag from the start to the end. Straight or round, fading out or going to a second color |

The brush follows the surface, not the UV map. A stroke crosses UV seams without a gap and keeps its width where UV pieces have different scales.

**Size** is measured on the screen or on the object. The tip can be one of the built-in tips or a PNG or JPEG file, where bright places paint. **Paint with a Picture** uses a picture as the color. **More Brush Options** has spacing, scatter, turning, turning along the stroke, and pen pressure. **Mirror left and right** also paints the other side, across the object's own X axis.

## What it paints

Turn on any of **Color**, **Roughness**, **Metal** and **Height**. One stroke paints all of them. Height 50 is level, higher rises and lower sinks. It shows as bumps, and the shape itself does not change. **Bump height** sets how strong the bumps are for the whole material.

## Layers

Each layer has a name, an eye, an opacity and a blending mode: Normal, Multiply, Screen, Overlay, Add, Subtract or Color. The menu of a layer has Rename, Duplicate, Move, Merge Down, Clear Paint, Delete and the mask commands. With a mask, choose **Paint on: Mask** and paint 0 to hide the layer or 100 to show it.

- **Flatten** keeps the look as ordinary images and lets the layers go.
- **Remove All** puts the original material back exactly as it was. Deleting the last layer does the same.

**Merge Down** looks the same when both layers use Normal blending. With other modes the look can change a little, because the lower layer still has to work on what is below it.

While a material has layers, its color, bump, metal and roughness images are made by the layers and cannot be chosen by hand. **Replace** on a picture below the layers works, and the paint stays on top. For a material that was turned into images, remove the layers first.

## Paint through a picture

Open **Paint Through a Picture** and choose a file. Drag it into place on the canvas, use its two handles to resize and turn it, then switch **Dragging** to **Paints** and brush it onto the surface from the current view.

## Wear and dirt

Paint goes below wear. The wear is hidden while the brush is on. Afterwards **Wear and Dirt** says it is out of date, and **Update Wear** makes it again on top of the paint.

## Limits

- New images are 256 to 4096 pixels wide. A material that has images keeps their size. A stroke that reaches its memory limit stops and keeps what it has.
- All images of a project together can take up to 1 GB when opened, which is sixteen 4096 pixel images. Painting that would go past it is refused with a message, because the project could not be saved.
- Patterns under **Coat, Glass and Pattern**, ray portals, and missing or HDR images cannot be turned into images.
- Generated shapes need **Convert Copy to Mesh** first.
- Selected faces are the faces you select in Edit Mode. They stay chosen for painting when you go back to Object Mode. The fill covers everything that sculpt levels and modifiers make of them. If a modifier replaces them completely, MacPoly says so and paints nothing.
- Images that repeat as mirrored tiles are painted as if they repeat normally.
- Smear, Blur and Clone work on layers, not on masks.

## Files

The layers are flattened into ordinary images. GLB and Blender files receive color, metal, roughness and bumps. FBX carries what it carries for every material. USD files have no bumps, and the export says so. The layers themselves stay in MacPoly. A project with paint layers needs MacPoly 1.14.0 or later to open. Projects without them are unchanged.

## MCP

`object_paint` has the actions `inspect`, `setup`, `stroke`, `fill`, `gradient`, `add_layer`, `change_layer`, `duplicate_layer`, `move_layer`, `merge_down`, `remove_layer`, `clear_layer`, `mask`, `bump`, `flatten` and `remove`. Each change is one undo step.

```json
{"object": "Crate", "action": "stroke", "view": "front", "points": [[0.3, 0.5], [0.7, 0.5, 0.4]],
 "color": [0.8, 0.2, 0.1], "roughness": 0.3, "height": 0.8, "radius": 0.05, "tip": "chalk"}
```

Points run from 0 at the left and top of the canvas to 1 at the right and bottom, with an optional pressure. The canvas views `front`, `back`, `left`, `right`, `top` and `bottom` hold the whole object. `camera` looks through the active camera. Pictures for `tip`, `picture` and `stencil` are images of the project. `setup` with `unwrap` makes a UV layout, and it also turns node materials into images.
