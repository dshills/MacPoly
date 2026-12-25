# Compositing

Compositing finishes a picture after it is rendered: color, glow, blur by distance, haze, masks and blending. The render itself stays as it is, so you can change your mind at any time.

## Start with a look

1. Open the **Render** workspace and choose **Choose a Look…** in the **Compositing** section, or **View > Compositing**.
2. Every look is shown on your own shot. Click one. The picture above the cards changes.
3. Change what you like on the cards.
4. Render as always. Pictures and movies now get the finished look. Turn off **Use in Renders** to render the plain shot.

You can also begin with **Start with the Plain Picture** and add steps one by one.

## Work with cards

Each card is one step. The picture runs from left to right, and the card at the end is the finished picture.

- **Add a step:** **Add Step** lists everything by purpose and has a search. Or drag a wire from a dot to an empty place: you get the steps that fit there.
- **Connect:** drag from dot to dot.
- **See what a step does:** click **Show** on its card, and **Show Finished Picture** to go back. **Before** shows the shot without any steps.
- **Leave a step out:** turn it off on its card. The picture passes through unchanged.
- **Limit a step to a part of the picture:** connect a mask to its Mask dot. On an Object Mask or Material Mask, press **Click in Picture** and click the things you mean. Click again to take one out.
- **Tidy Up** in the **More** menu arranges the cards. **List** shows them as a list that works from the keyboard.

Undo takes back every change, looks included.

## Good to know

- The picture on the canvas is quick or realistic, as you choose. Surface directions, and steps that read them, need **Realistic**.
- Under **Reads**, a card that brings in a picture can use this shot, another camera, a picture in the project, or an image or EXR file. EXR files stay chosen until the project closes, and renders do not read them. Save the shown picture instead.
- If a picture or file is missing, its card says which one and has a button to choose it again.
- **Save…** writes the shown picture in full size as PNG or EXR.
- **Remove Compositing** in the **More** menu gives you the plain shot back.
- Other formats such as GLB or USD do not carry these steps. MacPoly says so when you export.

The rest of this page is for people who build on MacPoly. The graph is stored with the project in `DocumentSnapshot.compositeGraph` and works in linear Rec.709 light with premultiplied opacity.

## A graph

- **Nodes** are operations. Each has inputs, settings and one result. `CompositeOperation.info` describes them for menus, cards and automation.
- **Results** are colors, masks, distances, directions, motion or identities. A color goes into a mask input as its brightness. Everything goes into a color input as colors one can look at.
- **Open inputs** are allowed. An effect passes its picture on, a missing mask means everywhere, and a missing distance leaves the picture as it is. An output with nothing behind it is transparent.
- **Muted** nodes let their main input through. What only they read is not rendered.
- **Sources** give names to renders (scene, view layer, camera, frame offset) and to pictures in the project. `Render` is the shot itself. A graph reads up to 8 renders, and two frames of one source count twice.
- **Light layers** of a Realistic render are passes too: `Diffuse` (Matte Light), `Glossy` (Reflections), `Transmission` (Light Through Glass), `Emission` (Glow and Sky), `Volume` (Fog and Smoke), `Direct`, `Indirect` (Bounced Light) and `Shadow`. The first five add up to the picture.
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
- Ink lines of drawn materials are in the picture before the graph, so that a blur or a move takes them along. In Quick pictures with glow or soft corner shading switched on in the project, they can look slightly different from a render without a graph.
- In Realistic pictures the glow of the scene is in the main picture before the graph, so it is applied once. The separate passes and EXR passes do not have it. Quick adds the glow after the graph.
- Compositing, render regions and motion blur work up to 4,096 pixels a side. A larger picture is refused when the graph is used in renders or a region is set. Motion blur is left out there, and the render says so.
- Curves and Color Balance work on a scale close to what the eye sees. Everything else works on light.
- A distance of 0 means nothing was hit, and counts as infinitely far away. Films average distances within a pixel, so where an object ends before an empty background the real distance is taken from the neighbors.
- Defocus blurs up to 64 pixels at the size of the graph. Things in front of the focus spread over what lies behind them. A sharp thing does not smear into the blur behind it. What a blurred thing hides cannot be seen through its soft edge.
- Film Grain changes with every frame and is the same each time a frame is rendered.

## Sizes

Lengths in pixels belong to the canvas of the graph. For another size they scale with the height of the picture, so a look keeps its character. The older operations keep their upper limits, so a very wide Blur or Simple Glare can come out smaller at large sizes.

## Ready looks

Studio, Soft Glow, Cinema, Crisp, Noir, Dreamy, Depth Haze, Shallow Focus and Object in Color. `CompositeLook.graph(canvas:options:)` makes an ordinary graph. Depth Haze and Shallow Focus take the distance to the subject, Object in Color the objects that keep their color.

## How it is calculated

`CompositeEffectProgram` turns an effect into a list of passes and works out everything that needs sines, exponents or placement. `CompositeEffectsCPU` and `CompositeEffectsMetal` follow the same list with the same functions, which is why they agree. To add an operation, add its kind and settings in PolyCore, its passes in the program, and each new pass in both files. `CompositeEffectsTests` compares every kind on both.

Metal splits work into portions, so that a large picture does not hold the graphics processor for long.

`CompositeProcessor` keeps results it has calculated. After a change only what follows it is calculated again. Pass `identities` for films whose contents are already known, otherwise they are read again to recognize them. `render(…showing:)` gives the result of any node in colors.

`CompositeFilms.gather` collects what a resolved graph reads, from any `FrameFilmSource` and from the pictures of the project.

## Files

A project whose graph uses any of this asks for the feature `composite-canvas.v1` and a reader of version 1.17.0. Projects with older graphs are written as before. Pictures that a graph uses stay in the project when unused ones are removed. Export to other formats does not carry the graph and says so.

## Automation

The MCP tool `composite_graph` lists operations, applies looks, builds and edits graphs, uses them in renders and writes the picture of any node to a PNG file. Every change is one undo step. A refused change leaves the project as it was. Its pictures are path traced and shown in plain sRGB, without the project's exposure and tone mapping.
