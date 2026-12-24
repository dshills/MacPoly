# Compositing

The compositing graph finishes a picture after it is rendered: color, glow, blur by distance, masks, blending. It is stored with the project in `DocumentSnapshot.compositeGraph` and works in linear Rec.709 light with premultiplied opacity.

This page covers the operations, ready looks, storage and automation. Using the graph in renders, object and material masks and the canvas are built separately.

## A graph

- **Nodes** are operations. Each has inputs, settings and one result. `CompositeOperation.info` describes them for menus, cards and automation.
- **Results** are colors, masks, distances, directions, motion or identities. A color goes into a mask input as its brightness. Everything goes into a color input as colors one can look at.
- **Open inputs** are allowed. An effect passes its picture on, a missing mask means everywhere, and a missing distance leaves the picture as it is. An output with nothing behind it is transparent.
- **Muted** nodes let their main input through. What only they read is not rendered.
- **Sources** give names to renders (scene, view layer, camera, frame offset) and to pictures in the project. `Render` is the shot itself. A graph reads up to 8 renders, and two frames of one source count twice.
- `isActive` uses the graph in renders. It is off until someone turns it on.
- `layout` holds the places of cards. Moving a card calculates nothing.

`validateStructure()` accepts a graph that is still being built. `validate()` and `schedule()` want every input connected. `resolution(for:showing:)` turns the first kind into the second for one size and lists the films it reads: passes and masks for each source.

## Operations

Besides the older operations there are:

| | |
|---|---|
| Color | Color Balance, Hue and Saturation, Brightness and Contrast, Curves, Color Ramp, Vignette, Film Grain |
| Light and blur | Glare (bloom, streaks, star), Defocus, Sharpen, Lens |
| Masks | Object Mask, Material Mask, Distance Mask, Even Mask, Combine Masks, Grow Shrink Soften, Green Screen, Brightness Key |
| Combine | Blend with the modes of paint layers, Separate Channel, Combine Channels |

Most effects have an Amount and a Mask input that limit where they work. With settings that change nothing the picture stays the same to the last bit.

Things worth knowing:

- Colors are taken out of their opacity before they are changed. Glow on transparent pixels keeps its light and adds no opacity.
- Curves and Color Balance work on a scale close to what the eye sees. Everything else works on light.
- A distance of 0 means nothing was hit, and counts as infinitely far away. Films average distances within a pixel, so where an object ends before an empty background the real distance is taken from the neighbors.
- Defocus blurs up to 64 pixels at the size of the graph. Things in front of the focus spread over what lies behind them. A sharp thing does not smear into the blur behind it. What a blurred thing hides cannot be seen through its soft edge.
- Film Grain changes with every frame and is the same each time a frame is rendered.

## Sizes

Lengths in pixels belong to the canvas of the graph. For another size they scale with the height of the picture, so a look keeps its character. The older operations keep their upper limits, so a very wide Blur or Simple Glare can come out smaller at large sizes.

## Ready looks

Soft Glow, Cinema, Crisp, Noir, Dreamy, Depth Haze, Shallow Focus and Object in Color. `CompositeLook.graph(canvas:options:)` makes an ordinary graph. Depth Haze and Shallow Focus take the distance to the subject, Object in Color the objects that keep their color.

## How it is calculated

`CompositeEffectProgram` turns an effect into a list of passes and works out everything that needs sines, exponents or placement. `CompositeEffectsCPU` and `CompositeEffectsMetal` follow the same list with the same functions, which is why they agree. To add an operation, add its kind and settings in PolyCore, its passes in the program, and each new pass in both files. `CompositeEffectsTests` compares every kind on both.

Metal splits work into portions, so that a large picture does not hold the graphics processor for long.

`CompositeProcessor` keeps results it has calculated. After a change only what follows it is calculated again. Pass `identities` for films whose contents are already known, otherwise they are read again to recognize them. `render(…showing:)` gives the result of any node in colors.

`CompositeFilms.gather` collects what a resolved graph reads, from any `FrameFilmSource` and from the pictures of the project.

## Files

A project whose graph uses any of this asks for the feature `composite-canvas.v1` and a reader of version 1.17.0. Projects with older graphs are written as before. Pictures that a graph uses stay in the project when unused ones are removed. Export to other formats does not carry the graph and says so.

## Automation

The MCP tool `composite_graph` lists operations, applies looks, builds and edits graphs, uses them in renders and writes the picture of any node to a PNG file. Every change is one undo step. A refused change leaves the project as it was. Its pictures are path traced and shown in plain sRGB, without the project's exposure and tone mapping.
