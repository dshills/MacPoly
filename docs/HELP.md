# The MacPoly Manual

MacPoly is a 3D studio for the Mac. You build shapes, give them color and light, make them move, and turn them into pictures, movies or parts of a game. You can create and render with the bundled examples offline. Online previews, asset downloads and cloud AI clients need a connection.

[Studio guide](README.md) · [Illustrated reference](studio/reference/README.md) · [Your first picture](studio/start.md) · [Scene gallery](../Examples/README.md)

New here? **Help > MacPoly Help** starts with seven small steps for your first day. Search all guides in the sidebar, choose **Academy** for a project or select **Scene Gallery** to open an example. Use **Help → Help for Current Tool** from the studio to find the relevant chapter. The lessons, pictures, example files and motion previews come with the app. Links to the repository need a connection.

---

## Explore the gallery

Choose **Library → Examples** or the gallery in Help. **Featured** opens with finished scenes. **Learn** groups exercises for modeling, lighting and animation. Search in the Library looks across collections. Click a card and use **File → Save As…** for your version.

The standard set contains eight featured projects and sixteen lessons. The [earlier examples](../Examples/README.md#earlier-projects) still open by path or by name through automation. Optional local projects appear only when present. **Studies** contains works in progress and stays hidden until a study is available.

For the same catalog through MCP, call `scene_examples` with optional `collection` (`featured`, `learn` or `studies`) and `query`. Pass a returned title as `path` to `scene_open`. In Python request `tools.run` and use `scene.tools.scene_examples(collection="learn")`. Start a script on a copy with `macpoly script run edit.py --example Windmill --preview`. Use `--output` with a new location instead of `--preview` to keep edits.

## 1. Getting Started

A new project opens with something on the stage: a few simple shapes in warm light, or a single cube when the plain view is on. **File > New Empty Scene** starts with nothing. New projects start with a wider sun, which gives soft shadows in Realistic, and a gentle glow around bright things. Change them in **Effects** and in the **Softness** of a light. Projects you already have keep their look.

Opening a `.macpoly` project from Finder starts directly in that project. **File → Open Recent** lists recent projects, shows folders for identical filenames and marks unavailable files. Choosing an already open project selects its tab or window. **Clear Menu** removes the list and leaves the files intact.

### Window Layout

- **Top Toolbar:** **Add** and **Library**, the five stages, **Find a Command**, **Preview** and **Export**.
- **Scene panel (left):** Every object, with search, filters and visibility, render and lock buttons.
- **Canvas:** Object, Edit and Sculpt at the top left, how the scene is drawn at the top, the axis compass and view buttons at the top right, tools on the left, and lighting, materials, effects, lens and pictures along the bottom.
- **Panel on the right:** Settings for the selection or the current stage.
- **Timeline (bottom):** Opens in Animate, or with **Timeline** at the bottom right.
- **Guide line (bottom):** What is selected and a useful next step. The scene check is at its right end.

### Five Workspaces

Switching workspaces keeps your model, selection, and undo history intact:

1. **Model** — Object and component editing, scene panel and modifiers.
2. **Sculpt** — Brush shelf (`Draw`, `Smooth`, `Grab`, `Inflate`, `Mask`), radius/strength/falloff, X symmetry, and masks.
3. **UV & Materials** — Three tasks: **Materials** for color and finish, **Paint** to brush on the object, and **Unwrap** to lay the surface out flat beside the 3D view.
4. **Animate** — Camera preview, timeline, dope sheet, and Hermite value curves.
5. **Render** — Choose **Image** or **Movie**, then the shot, quality and size. The canvas shows the shot with the lighting of the chosen quality.

### What else MacPoly can do

- **Library:** Click **Library** at the top for ready models, materials, lighting and many example projects. Right-click an object in the Scene panel and choose **Add to Library** to keep it for all your projects. See [the asset library](ASSET_LIBRARY.md).
- **Quick wheel:** Hold the pointer over the canvas and press `Q` for the tools and views you use most.
- **Effects:** **Effects** at the bottom adds glow, fog, film looks and more.
- **Shapes that combine:** Cut, join, repair, bend, repeat and rebuild shapes. See [Shape with modifiers](#shape-with-modifiers) and [Quad Remesh and Quad Draw](RETOPOLOGY.md).
- **Characters:** [Design a figure in Character Studio](#make-a-character-in-character-studio), use a ready figure or give your own mesh bones. See [Rig and pose a character](#rig-and-pose-a-character).
- **Smoke, fire and fog:** They are in the **Add** panel. See [Smoke, fire and fog](VOLUMES.md).
- **Realistic pictures:** **Realistic** in **Render** follows real light, with soft shadows, reflections and blur. It shows the glow of the scene as the view does. Turn off **Scene glow** to leave it out. The glow goes by the height of the picture, in the view, in **Quick** and in **Realistic**, so a small picture shows the same look as a large one.
- **Many files at once:** **File > Deliver Asset Package** makes a folder with GLB, USDZ and OBJ. It never replaces a folder that is already there.
- **AI agents:** Connect one in **Settings > Agents**, then watch it build, pause it or take over. See [Agents and MCP](MCP.md).

> **While a tool is at work**, such as Extrude, Inset or Bevel, press **Return** to keep the change or **Escape** to drop it. Saving and rendering leave an unfinished change out.

### Bring a MacCad assembly into MacPoly

1. Choose **File > MacCad Live Link…** and select the `.cadlink` snapshot from MacCad. Choose **Play Motion** to see moving parts, then pause to edit. If the file isn’t a MacCad snapshot, or it is damaged, MacPoly says so and opens nothing.
2. Choose a part in the panel. The viewfinder button frames it. Adjust color, metallic, roughness or opacity. Watch the preview in the viewport, then choose **Apply Finish** to keep it or **Reset** to cancel. **Restore CAD Finish** removes your local finish changes.
3. For parts with a sculpt region, set the offset in millimeters and click **Apply Sculpt**. For a shaped grip, choose **Four corners** when available and set each corner separately. **Uniform** starts at their average. Only the weighted area moves. **Zero** followed by **Apply Sculpt** restores the original shape.
4. Choose **Save Return for Review…** to write a `.cadreturn` for MacCad. The source assembly stays untouched.
5. Use **Refresh** for the next revision, or enable **Watch for new revisions** while the panel is open. Apply or reset unfinished edits first. A confirmed review becomes the new base. If there is a conflict, save your MacPoly project before reconciling the changes.

**Studio Preview** sets up a photograph of the linked assembly. Choose **Landscape**, **Square** or **Side View**. MacPoly adds a camera, soft lights, a dark tabletop and fine surface detail, then opens Render Preview. Try the finish sliders with that window open. To remove the setup or switch to another composition immediately, choose **Edit > Undo**. A project saved with the studio already set up shows **Render Preview** instead.

If you already added lights, choose **Preview Existing Lighting** to keep them as they are. Studio Preview adds its lights alongside yours, which can overexpose the image. Start with a fresh link to use the preset alone.

The studio changes the local presentation, including lighting and render settings. Your return still includes only finish and sculpt edits. New links have smooth reflections on curved parts. Older projects get the same shading when you set up the studio.

Saving the MacPoly project keeps the assembly and local edits. After reopening, use **Choose Snapshot…** to reconnect to the local file. See [MacCad Live Link over MCP](MCP.md#maccad-live-link) for automation.

---

## 2. Trackpad, Mouse & Keyboard-Only Controls

Every workflow in MacPoly works comfortably on a MacBook trackpad or two-button mouse—no middle mouse button and no numeric keypad are needed.

### Viewport Navigation

| Action | Trackpad / 2-Button Mouse | Optional 3-Button Mouse |
| --- | --- | --- |
| **Orbit around focus** | `Option` + drag | Middle-button drag |
| **Pan in view plane** | Two-finger scroll, or `Shift` + `Option` + drag | `Shift` + middle-button drag |
| **Zoom about cursor** | Pinch-to-zoom, or scroll wheel | Scroll wheel |
| **Frame selected** | Press `F` | Press `F` |
| **Frame visible scene** | Press `Shift-F` | Press `Shift-F` |
| **Axis & Camera Views** | Click an end of the **compass** in the top-right canvas corner, or use **Perspective** and **Shot View** below it | Same |

### Set up the workspace

In **MacPoly → Settings → General → Workspace Theme**, choose System to follow macOS or pick a theme such as Graphite, Blueprint or High Contrast. The choice applies across document windows. It leaves scene materials, lighting and rendered colors unchanged.

Select a mesh and open the **Object** inspector. Choose **Local** or **World** above Position, Rotation and Scale. The modifier stack sits directly below Transform. Expand **Procedural Shape** to start a graph.

Use **Frame** to work on one part. **Fit All** includes the whole visible set, even large studio floors. Both sit below the compass in the upper-right corner. A saved project opens on its shot camera view, and moving around there never moves the camera.

### Save a viewpoint

Choose **Views → Save Current View** below the compass. Give the view a unique name. Use the menu beside a saved view to rename, update or delete it. The four quick slots in **Lens** share the same list. Save up to 32 views per document on this Mac. Copies with the same document ID share this list.

Return to editor view before saving a viewpoint. Recalling a view restores your framing, projection and lens without editing shot cameras or adding an undo step.

### Preview while you work

Click **Preview** in the top toolbar or press **⇧⌘R**. Move the window beside your model. A fast draft follows your edits, then resolves to the full output size when you pause. You can try an edit, inspect the result and cancel the edit without saving a file.

- **My View** follows your orbit, pan and zoom. **Shot Camera** keeps the shot framed while you work from another angle. A document with an active shot camera starts there. Without a camera, Preview uses My View.
- Click **Live** to hold the image for comparison. **Refresh** updates it once. Click **Paused** to resume automatic updates.
- **100%** shows one image pixel per display pixel. Scroll to inspect detail, then click **Fit**. **Copy Image** copies the finished PNG.

Preview uses the document’s output size (1920 × 1080 by default), transparency and current frame. It starts with Metal path tracing at 32 samples per pixel on supported Macs and uses raster rendering otherwise. To choose yourself, pick **Quick** or **Realistic** in **Render → Quality**. The preview follows your choices for this editing session. **Picture** below the canvas saves a finished picture of the current view.

### Frame a shot with a camera

1. Find a good view, then choose **Add → Camera**. The camera sees what you saw, and you look through it.
2. Choose a lens in the panel on the right. **Portrait** suits faces, **Wide** suits rooms.
3. Click **Set Focus** above the picture, then click what should be sharp. The rest blurs, and the focus follows the object when it moves. **Blur** in the panel makes the background softer.

The bright frame is the picture that will render. **Guides** draws thirds, the center, diagonals and safe areas. **Move with View** lets you orbit, pan and zoom the camera itself, one undo step at a time.

In **Focus**, the map shows the scene from above. Drag the line to move the focus. The colored band is what stays sharp.

**Pull focus in a movie:** open the **…** menu in **Focus** and add a key. Go to another frame and set focus again. Each new focus adds a key.

**Match a real camera:** open **Sensor and Shift**, choose the sensor, then set the lens you used. Drag the shift pad to show more of a tall building without tilting the camera. For a wide-screen (anamorphic) lens, set **Squeeze** to the number on the lens, such as 2.

**Line up with a photo or movie:** open **Camera View** and click **Add Picture or Movie…**. It shows behind or in front of the scene in the camera view, and never in renders.

The blur shows in **Realistic** pictures. **Quick** pictures stay sharp.

### Set up a shot and render

Select **Render** to see the scene through the shot camera at the output shape. Finish any active modeling preview first. Choose **Image** or **Movie**, then the camera and frames under **Shot**, **Quick** or **Realistic** under **Quality**, and the size and file type under **Size and File**. The button at the bottom starts the render, and the line above it says what you will get.

The panel button at the right end of the toolbar hides the controls so you can examine the composition. Choose **Model** to go back to editing.

Under **More Options**, existing files are kept unless you choose to replace them. MacPoly checks the destination and codec dimensions before rendering, then publishes a movie only after encoding succeeds.

**Finish a picture:** In the Render workspace, choose **Choose a Look…** under **Compositing**, or **View > Compositing**. Every look is shown on your own shot. Pictures and movies use it at once. See [Compositing](COMPOSITING.md).

### Draw over a shot

Choose **Render → Draw a Picture…**. Try a round brush with light pressure at the start of the stroke, then press harder as you turn a corner. The stroke widens through the turn without a dark spot where the segments meet. For a filled shape with fine gaps, zoom in on the edge. MacPoly combines the covered portions of each pixel and applies the fill opacity once.

Choose **Apply to Document** to keep the drawing editable in the scene. **Save As** makes a separate `.mpdraw` file. **Export Frame** gives you a PNG or an EXR.

### Put 3D objects into your own video
Film a place where nothing moves, and walk a step or two sideways while you film. Then drop the video on the MacPoly window, or choose **File > Match Video…**. MacPoly follows points in the picture and finds out how your camera moved.

1. Look at the grid. It should lie on the floor and stay there while you play the clip. If it does not, click on the floor in the picture.
2. To give everything its true size, choose **Size** and drag along something on the floor whose length you know. Then type the length.
3. Click **Set Up Scene**. You now look through a camera that moves like yours, with the video behind your scene. Whatever you put on the floor stays in its place.

The window says whether the match is good, fair or poor, and what would help. These clips do not work well: a camera that only turns, a zoom, much blur, and people or cars that fill the picture. Still renders and ordinary movie exports leave the video out.

To include the video in a movie, ask your agent to render the matched clip with the original footage behind the objects. For `render_movie`, set `backgroundVideo` to the same local file you used for `match_video` and choose a different `outputPath`. Keep the matched camera and the original picture proportions. The movie is silent. To anchor an object on the floor, ask for a **shadow catcher**. To put a real object in front of it, ask your agent to outline that object with a **foreground mask**. Add another outline wherever the object moves or changes shape. The mask keeps the original video in front of both the model and its shadow. [Movie controls and example](MATCH_VIDEO_NEXT.md).

### Split a picture into its light

With **Realistic** chosen, open **Finish the Footage → Light Layers…** in **Render**. MacPoly renders a small picture and shows its light in parts: matte light, reflections, light through glass, glow and sky, and fog and smoke. Together these are the picture. Direct light, bounced light and shadow show the same light in another way.

Click a layer to see it alone, tick the ones you need, and choose **Save Layers…**. An EXR file keeps the full range of light for a compositing app, and a folder of PNG files is easy to look at. Pictures up to 4096 by 2160 pixels can be split. Ink lines and the scene glow are on the whole PNG picture only, so add glow in your compositing app if you use the EXR file.

The compositing canvas reads the same layers. On a card that shows a render, choose one instead of **Picture**, such as **Reflections** or **Fog and Smoke**. See [Compositing](COMPOSITING.md).

### Export to another app

Click **Export** and choose where the model is going: a game engine or the web, Apple devices, other 3D apps, Blender or a 3D printer. When the file type cannot hold something in the scene, the export window lists it with a box to tick. Exporting never changes your project.

**Characters in USD:** The file holds the bones, the motion and the shape keys of a character, with one clip. If something cannot come along, the export window names it and says why. See [Characters in USD](OPEN_MORE_FILES.md#characters-in-usd).

**Leaves, cloth and other thin shapes:** MacPoly shows both of their sides, in the live view and in final pictures. Game engines hide the back unless **Show both sides** is on in the material, so turn it on before you export.

### Bring in pictures and models

Drop pictures, models or projects on the window, or use the **File** menu.

- **Reference pictures:** choose **File → Add Reference Pictures…** to model over a drawing or photo. They never appear in renders or exports. See [Reference pictures](REFERENCE_PICTURES.md).
- **Scenes from other programs:** **File → Import…** opens FBX, USD, Alembic, glTF, OBJ, STL and PLY files. It shows a picture, what comes in and what stays behind before anything changes. See [Bring in scenes from other programs](OPEN_MORE_FILES.md).

### Draw ropes, vines and fences

Open **Add**, search for **Draw Things**, then choose **Rope**, **Vine** or **Fence**. Drag across a visible model and watch the stroke follow its surface. Lift to keep it, or press Escape during the drag to discard it. Choose **Done** when you finish.

Use **Size** for larger or smaller parts. Increase **Steady** to smooth a shaky stroke. The triangle count turns orange when even the simplest version exceeds your budget. Shorten the stroke or raise the budget. Each stroke has its own editable curve and undo step.

### Bend and repeat along a curve

Add the **Curve** modifier to bend a mesh along a curve. To repeat it, add **Array** and set **Arrange** to **Along a curve**. **Add Curve** makes a guide if the scene has none. See [Curve tools](CURVE_TOOLS.md).

### Shape with modifiers

**Add** in the Modifiers section shows every modifier as a picture of what it does. Use **Where** on its card to limit it to a selection, a painted area, a height, or the surroundings of another object. See [Modifiers and groups](MODIFIERS.md).

### Make it realistic

Ask your agent to **make it look realistic**, or choose **Materials → Make the Scene Realistic**. The canvas switches to Scene Lit from a simpler view. A sketch appears first. Surface detail and edge wear follow as you look around. Use **Keep** for one undoable change, **Cancel** to discard it or **Stop** to keep working with the finished surfaces. **Make the Selection Realistic** leaves the rest of the scene and its lighting alone.

MacPoly uses names such as Oak Door, Honey and Copper Pot to choose procedural grain, bump detail, roughness maps and light scattering. A question mark identifies a guess you can correct. **What It Added** lets you leave out individual surface effects. Existing pictures, shader nodes and glowing materials keep their finishes.

The scene treatment adds corner shading, softens unshaped shadow lights and gives a bare studio a broad key light. It uses physical reflections that strengthen at grazing angles, gentle haze in sunlight, bloom around glowing objects and ACES highlights. Cameras, lamp placement and custom render settings stay in place. The first Realistic render defaults to 64 samples, eight bounces and noise reduction.

Name a plain material **Water** or an unpainted mesh **Water** to give it transmission and moving underwater light patterns. Try **Polished Floor** for a sharper reflection. In **Scene Lit** and **Material Preview** the largest suitable flat surface can mirror objects outside the frame. Other shiny surfaces use what the camera sees. Smoke volumes, X-ray and painting can disable these live reflections. Use a Realistic render for full ray-traced reflections.

Ask for rain or snow separately or use **Weather**. You can change wind, intensity and wetness. Shelter keeps covered ground dry.

### Add wear and dirt

**Wear and Dirt** rubs edges bare and gathers dirt in corners, with presets for metal, wood, stone and plastic. Your original material stays untouched. See [Wear and dirt](WEAR_AND_DIRT.md). Dust, drips, fingerprints and wetness have one slider each.

**Real Size** keeps a material true to life on every object: a brick stays as long as a brick. See [Real materials](REAL_MATERIALS.md).

**Vary the Copies** gives bricks, planks and stones that share a material a slightly different tone and shine each, so a wall does not look stamped.

### Build shapes from nodes

Geometry nodes can follow curves, read other objects and show their settings in the Inspector. Select an object, open **Procedural Shape** and pick a ready graph. See [Geometry nodes](GEOMETRY_NODES.md).

### Edit UVs on the map

Select, drag, relax, stitch, straighten and pack UVs directly on the map in **UV & Materials**. See [Editing UVs](UV_EDITING.md).

### Paint in layers

Open **UV & Materials → Paint** and drag on the object to paint color, roughness, metal and height in layers. **Remove All** brings the original back. See [Texture painting](TEXTURE_PAINTING.md).

### Color a shape without images

Open **UV & Materials → Paint** and choose **On Points and Faces**. The colors belong to the shape, so it needs no unwrapping. They suit low-poly game models and go along to GLB and FBX.

- **Whole Faces** keeps every face one flat color. **Points, Softly** lets colors run into each other.
- Select several shapes to paint them in one stroke. **Mirror left and right** paints both sides of each shape.
- Option-click takes a color from the shape. The bracket keys change the brush size. Escape puts the brush away.
- You get exactly the color you pick. The first stroke moves the plain color of the material into the paint and turns the material white, so the shape looks as before. Other shapes with the same material keep theirs. **Erase** brings back the color from before.
- A material with a picture, a pattern or nodes goes on tinting the paint, and the panel says so.

The colors show in every view except Wireframe, and in final pictures. While you paint, modifiers stay visible. A texture and painted colors multiply, as in game engines. Models from other programs keep their point colors, also 3D scans in PLY files. **Low-Poly Island in Three Seasons** in the Library is colored this way, with a palette that has a spring, an autumn and a winter look.

### Share a palette and change the whole look

A palette holds a few named colors that materials, painted shapes and characters share. It can have several looks, such as Summer, Winter and Night. Find **Palette** in **UV & Materials**, both on **Materials** and on **Paint → On Points and Faces**.

- **Collect from Project** makes a palette from the plain materials and painted colors you already have. Nothing changes its look.
- Click a color to paint with it, or on **Materials** to put it on the selected shapes. Double-click a color to change it everywhere.
- **New Look** starts as a copy of the look that shows. Change its colors, then click the looks to compare them. Each change is one undo step, and going back to a look brings the same colors back.
- Soft edges between two palette colors change along with both. Colors painted from outside the palette stay as they are.
- Color settings of buildings and other geometry nodes can follow the palette too. Select the object and choose a color with the small palette button beside its color, such as **Walls**. Choose a color by hand or **Stop Following** to let go. **Collect from Project** ties the buildings you already have, and new buildings take colors named Walls, Ground Floor, Frames and Trim, Roof, Door, Glass, and Lit Windows.
- New characters take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes from the palette. Hairstyles follow the color Hair, and choosing another hair color lets go of it. Brows follow the hair, unless the palette has a color named Brows.
- A material that follows the palette says so under **Color and Finish**. **Let Go** makes it independent again.

### Sculpt with stamps and face sets

Sculpting has stamps, face sets, automatic protection, mask outlines and trimming. With **Mirror left and right** and **Only the side facing me** both on, a stroke shapes both halves alike, even when you look from the side. See [Sculpt tools](SCULPT_TOOLS.md).

### Make a character in Character Studio

Open **File → Character Studio…** from the scene that will receive the figure. Choose a preset, then try [a three-pose wink](studio/portrait.md). On a layered haircut, use **Hair → Guides** to lock a guide while you adjust a neighbor. Choose **Body → Dynamics → Add Natural v1** to [check movement in clothes](CHARACTER_STUDIO.md#check-movement-in-clothes).

Press **Command-S** in Studio to keep an editable `.mpcharacter` draft. Choose **Add to Scene** and save the scene separately. Adding the draft again creates another figure. To remove the last insertion, undo in the scene window.

[Character Studio controls](CHARACTER_STUDIO.md) · [Drafts, previews and GLB export in MCP and scripts](CHARACTER_STUDIO_MCP.md)

### Rig and pose a character

Place a human rig by dragging dots into the joints, turn bones on the canvas and paint skin weights. For a game, take away the bones that nobody will miss. See [Character posing](CHARACTER_POSING.md).

- **Relax or Push:** While posing, open **Relax or Push**. Left settles the pose toward the keys around it, right makes it stronger, and the middle leaves it as it is.
- **Carry Forward:** Gives later keys the pose of this frame: the next key, all later keys, or keys up to a frame. It says beforehand how many keys change.
- **Key sets:** Choose what K, **Record** and **Auto Key** store: **Whole Pose**, **Only What Has Keys**, or a set of your own that is saved with the project. Your own set needs no selection.
- **Turn into Keys:** Turns motion that comes from rules, physics or blinking into ordinary keys that you can edit. Hair and skirts go on swinging.

### Give a character hair

Select a character and choose a hairstyle under **Hair** in the inspector. Length, volume, part, curl and color stay adjustable. See [Hair](HAIR.md).

Click clothes under **Outfit**. They fit every build, bend with the character and go into game files with it. Characters from a file can wear them too, whatever their bones are called. If MacPoly does not know an arm or a leg, the Outfit section says which bones to name. See [Outfits](OUTFITS.md).

Pose the fingers of a detailed character under **Hands**, or close them around an object. See [Hands](HANDS.md).

### Make and animate faces

Add a shape under **Shape Keys**, move its points, mirror it to the other side and animate it with sliders beside the face. See [Shape keys and faces](SHAPE_KEYS.md).

### Build materials from nodes

Combine patterns, pictures and colors in the node editor, and the material changes while you work. See [Material nodes](MATERIAL_NODES.md).

### Share textures between objects

Give several objects one material and one set of images, or draw a detailed model onto its light copy. See [Shared textures](TEXTURE_SETS.md).

Bake light and shadow into a second UV map or into the points, so that a low-poly model looks lit in a game. See [Baked light](BAKED_LIGHT.md).

### Scripts

Build and change scenes with Python, Go or any other language. See [Scripts](SCRIPTING.md).

### Make things fall, hang and drape

Select a shape, open **Physics** in the Object tab and choose what it does: **Falls**, **Obstacle**, **Cloth** or **Soft**. Press **Simulate** and MacPoly works out the motion and plays it. One Undo takes it out again, and you can change any setting and press **Update**.

- **Settings, joints and pinned points:** [Physics controls](PHYSICS_CONTROLS.md). Joints hold two objects together or hang one on a point: Fixed, Hinge, Ball, Slider, Spring and Distance.
- **On the canvas:** Click a joint to select it, place it with Move (W) and Rotate (E), and remove it with Delete. See [Physics on the canvas](PHYSICS_CANVAS.md).
- **How things behave:** [Rigid bodies and joints](RIGID_BODIES.md), [Cloth and soft bodies](CLOTH.md) and [Collision shapes](COLLISION_SHAPES.md).
- To break a model into pieces, choose **Shatter** in the Object tab. If the pieces separate under their own weight, use **Make It Firm Enough** to apply a tested strength. Check for a gap above the floor if the model cracks when the simulation starts. See [Forces and shattering](FORCES_AND_SHATTERING.md).
- **Saving and exporting:** The motion is stored in the project. Other formats take what they can hold, and the export window lists the rest. See [Physics in files](PHYSICS_FILES.md).
- **From tools:** Physics can also be set up and run through MCP or with `macpoly physics`. See [Physics from tools and the command line](PHYSICS_AUTOMATION.md).

### Let objects follow each other

A piston, a foot on a hill, a latch that opens with its lid: a rule moves such parts for you, without keys.

1. Select the object that should follow.
2. In the inspector, open **Follow and Limit** and choose **Add**. You can also find each rule by its name with **Find a Command**.
3. The canvas asks what to follow. Click an object or a bone, or use **Choose by Name**. Escape cancels.

The rule appears as a card with its settings. To follow something else later, press the target button beside **Target** (**Click in Canvas**), then click it. Quiet lines and rings in the canvas show what a selected object holds on to. The order of the cards counts: each rule starts from what the one above it made.

| Rule | What it does |
| --- | --- |
| **Match Another Object** | Takes the place, turn and size of something else |
| **Follow a Mix** | Follows up to eight things together, such as a ball between two hands. A bigger share pulls harder. |
| **Move in Step With** | One movement drives another, such as a lid that opens a latch |
| **Keep a Distance** | Stays as far away as a **Rod**, a **Rope** or a **Bumper** would keep it |
| **Stay on a Surface** | Stands on the ground, also when it is uneven |
| **Limit Scale** | Grows and shrinks only so far |

- **A piston:** give it **Keep a Distance** to the pin on the wheel, and set **Slides** to the direction of its cylinder.
- **A lid and its latch:** close both. Give the latch **Move in Step With** and click the lid. Then open both by hand and choose **Set End**.
- **On the ground:** **Gap** is the space between the underside of the object and the ground. At 0 they touch. An empty has no shape, so its gap starts at its pivot.
- **A walk over hills:** choose **Ride over it**. The steps keep their own ups and downs, and the ground is added.
- **On a slope:** **Lean with the slope** turns the object along with the ground. Inside a house, **Pass by roofs** ignores the ceiling.

A character’s foot follows the height of the ground and tilts with the slope, so heel and toes both stay down. **Tilt with the goal** on the leg’s card turns that on or off.

Bones can lead almost every rule, so a sword can aim along a finger and a lamp can keep its distance from a head. Only **Carried By**, **Follow a Curve** and the ground need an object. To let a bone carry something, use **Attach to Bone**.

**Influence** fades a rule in and out, and can have keys for the six rules above. If two rules cannot both be right, the object stands in the middle and the card says so. A turn can only be read within one full circle, so choose a start and an end that are less than 360° apart.

Renders show the result. GLB and FBX files carry it as finished motion.

### Smoke, fire and fog

Select a shape, choose **Add → Smoke** or **Fire**, then press **Bake**. MacPoly works out the motion and plays it. Fog needs no bake.

- **The box:** Drag the dots to resize it. A new size needs a new bake. In Wireframe a bake shows only its box.
- **The look:** Density, color and glow change at once and need no new bake.
- **Flame Detail:** Adds fine tongues of flame when the fire is drawn. At 0 you see only the simulation.
- **Lights Its Surroundings:** Flames light the ground and the objects around them. **Firelight** sets how strongly. While you work, this light casts no shadows, and a very large, thick or wild fire can light its surroundings up to about a third less than in a Realistic picture. The undersides of things near a fire also look darker, because this light does not bounce back from the ground. Shiny things show a soft glow of the fire while you work, and its mirror image in a Realistic picture. Surfaces with a drawn look keep their own light.
- **Brightness:** The Ray Traced view shows thick white smoke darker than a finished picture, because it follows light through fewer bounces. Use a finished picture to judge it.

### Find objects in a large scene

Type words from a collection, parent and object name together in **Find an object**. Combine the search with **Filters** for type, visibility, lock state or selection. The count excludes ancestors shown for context. Expanding or collapsing results leaves the original tree layout intact.

In Object mode, **Select Matches** replaces your selection with all unlocked matches, including those in collapsed branches. Clearing filters preserves the selection. In Edit mode, page through component IDs in groups of 200 or enter the exact ID to bring it to the top.

### Rename several objects

In Object mode, Shift-click rows or search and choose **Select Matches**. Choose **Edit → Batch Rename** or the pencil above the tree. Review all selected objects, including selected rows outside the current filter. Choose a base name, start and minimum digits to number in document order, add a prefix or suffix, or replace exact text. New names must be nonempty and distinct. **Cancel** leaves the project untouched. **⌘Z** reverses the entire rename.

### Edit transforms precisely

In **Object → Transform**, change a field and press Return. Unchanged fields retain their underlying precision. Positions accept `m`, `cm` and `mm`. World values include the placement of root collections. If the parent introduces shear that cannot be represented by position, rotation and scale, switch to **Local**.

### Align and distribute meshes

Select two or more static meshes in Object mode. Choose **Align & Distribute** in the Object inspector or Edit menu. On X, Y or Z, align minimum, center or maximum bounds to the active object or to the selection. With three or more meshes, choose **Even Centers** or **Equal Gaps** to keep the two outer centers fixed and space the interior objects. Equal gaps require room for the meshes to fit.

Review the world-space offsets, then **Apply**. One Undo restores all positions. The tool checks evaluated geometry, including modifiers, before moving anything. It rejects animated or constrained transform chains, individual procedural placements and selections that include both a parent and its child.

### Organize selected objects

Use **Edit → Move to Collection** or the folder button above the tree. The row menu moves all selected objects when you click a selected row. An unselected row moves on its own. Search for a destination by path, or check **Create a new collection** to add a child there. Undo restores the original memberships and removes a newly created collection together.

Moves preserve parent links, transforms and scene membership. Destinations must be unlocked and in the current scene. MacPoly blocks moves between incompatible placements or collections shared by different scenes, and reports visibility changes before you apply.

### Save a selection

In Object mode click **Selection Sets** beside New Collection. Save the current selection, then click its name to recall it. The actions menu lets you rename, replace or delete a set. MacPoly remembers the order and active object using stable object IDs. Recall reports removed, hidden, locked or out-of-scene members. If none are available your selection stays unchanged.

Sets are local to this Mac and shared by copies with the same document ID. You can save up to 32 sets with a combined 16,384 members per document. Saving a set leaves the project and Undo history untouched.

### Review object deletion

The row menu deletes the object you clicked. The Delete key acts on the selection. MacPoly asks you to review groups, parent objects, hidden objects, the shot camera, animated objects and objects that others follow or use. A character goes at once, with its bones and motion, unless it is hidden. Children keep their world transforms unless you select **Also delete descendants**. Escape cancels the review. Removing the secondary mesh during a Boolean operation also keeps its children, and Undo reverses the entire operation.

When you delete an object that others follow or use, MacPoly also removes what no longer has a purpose: the Track To of a lamp, for example, or a Boolean that cut with the object. The review says what changes, such as “3 objects no longer follow ‘Crate’.” One Undo brings the object and all of this back.

Sometimes MacPoly asks you to do something else first, and names the object and the step:

- Something you keep is carried by the object, moves along it, or is held by one of its bones. Detach it or choose another object.
- An animation strip or a driver still uses the object. Remove the strip or the driver.
- Keys or a driver place a child you want to keep. Delete the child too, or remove those keys.

A project from before may still point to an object that is gone. MacPoly leaves it as it is when you open it. In the inspector, an orange note at that spot says what is missing and what you can do. Smoke keeps its settings when you delete an object that emits or blocks it.

### Keyboard-Only & VoiceOver Accessibility

- **Find a Command** in the toolbar opens the command palette. Press `⌘K` or `⇧⌘P`, type a search, use the arrow keys to choose a result, then press Return to run or Escape to cancel. Rebinding the palette or assigning `⌘K` elsewhere takes precedence over the extra shortcut.
- **Scene Tree & Component List:** Tab into the Scene Tree to browse objects and collections by keyboard. In Edit mode, open the **Searchable Component List** to select vertices, edges, or faces by persistent 64-bit ID.
- **Focus Priority:** Typing in an inspector field, sheet, or dialog always takes priority over single-key viewport shortcuts.
- **Visual Accessibility:** Selection, active, and hover states combine shape/line-weight cues with color. MacPoly respects macOS **Increase Contrast** and **Reduce Motion** settings.

---

## 3. Keyboard Shortcut Reference

Shortcuts can be customized and reset in **MacPoly → Settings → Keymap** (`⌘,`). Duplicate bindings within the same scope are prevented automatically.

### Navigation & View

| Shortcut | Action |
| --- | --- |
| `Option` + Drag | Orbit camera about focus point |
| `Shift` + `Option` + Drag | Pan camera |
| `F` | Frame current selection (10% margin) |
| `Shift-F` | Frame all visible scene objects |
| `⌘K` or `⇧⌘P` | Find Command |
| `⌘⌥F` | Toggle viewport-only focus mode (preserves pane sizes) |
| `⌃⌘F` | macOS Full Screen |

### Selection & Modes

| Shortcut | Action |
| --- | --- |
| `Click` | Replace selection (nearest vertex/edge within 6 pt, or frontmost face/object) |
| `Shift` + `Click` | Toggle element/object in selection |
| Drag empty space | Select with a box, lasso or brush (`V`, `L`, `B`) |
| `Double-click` (Edit Edge) | Select quad edge loop until pole or boundary |
| `Tab` | Toggle between **Object** mode and **Edit** mode |
| `1` / `2` / `3` (Edit mode) | Switch domain: **Vertex** (`1`), **Edge** (`2`), **Face** (`3`) |
| `Option-Z` | Toggle **X-Ray** selection (include occluded components) |
| `⌘A` | Select all in active domain |
| `⌘I` | Invert selection |
| `H` / `⇧H` / `⌥H` | Hide selected, hide unselected, reveal hidden |
| `/` | Isolate the selection, or show everything again |
| `⌘X` / `⌘C` / `⌘V` | Cut, copy and paste objects, also between projects |

See [Everyday commands](EVERYDAY_COMMANDS.md) for hiding, copying, adjusting and snapping.

### Transforms & Precision

| Shortcut | Action |
| --- | --- |
| `G` | Move the selection with the pointer or an exact number |
| `⇧R` | Turn the selection the same way. In Edit mode, `R` does it too |
| `S` | Resize the selection the same way |
| `W` | Show the arrows of the **Move** tool |
| `E` / `R` (Object mode) | Show the rings of the **Rotate** tool (`E`) or the handles of the **Scale** tool (`R`) |
| `G` / `R` / `S` (while posing bones) | Show the arrows, rings or handles for the selected bones. Drag them to pose |
| `X` / `Y` / `Z` (during `G`, `⇧R` or `S`) | Keep to the X, Y or Z axis. With `Shift`, leave that axis out |
| Type a number, with `m`, `cm` or `mm` if you like | Set the exact amount, such as `G`, `Y`, `25cm`, `Return`. A turn is in degrees |
| `Return` | Commit active transform or tool preview |
| `Escape` | Cancel active transform or tool preview (restores prior state) |
| `Shift-Tab` | Turn snapping on or off. The **Snap** panel sets the targets, steps, directions and turning point |
| `P` | Put the anchor under the pointer |

### Modeling (Edit Mode)

| Shortcut | Action |
| --- | --- |
| `E` | Extrude a face region, or extend a selected open boundary in Edge mode |
| `I` | **Inset** the selected faces. Faces in one plane share a border, or turn on **Each Face** to give every face its own |
| `⌘B` | **Bevel** the selected edges (width and 1–32 segments) |
| `⌘R` | **Loop Cut and Slide** (1–32 cuts across quad strips) |
| `M` | **Merge** the selected vertices at their center |
| `Delete` / `⌫` | Delete selected domain elements (or dissolve edges via menu) |
| `Shift-D` | Duplicate object (independent mesh copy) |
| `Option-D` | Duplicate Linked (shares base mesh data) |

In Edit mode, press Return to apply a preview or Escape to cancel it. Each applied operation is one undo step, including multi-object edits.

- **Boundary extrusion** works on edges with one incident face. Press `E`, choose an axis with `X`, `Y` or `Z`, and enter a distance such as `12mm`. Shared endpoints stay connected. A move parallel to an edge would collapse a wall and is refused.
- **Mesh → Knife** (also **More** in the tool rail) cuts along the points you click. Return applies, Escape cancels and Delete removes the last point. See [Cut and bevel](CUT_AND_BEVEL.md).
- **Mesh → Knife Between Edges** cuts between two selected edges. For a multi-face cut, choose endpoints with an unambiguous path across the surface. Drag horizontally to move the first cut point and vertically to move the active one, or enter the two fractions in the inspector.
- **Mesh → Vertex Slide** moves each selected vertex toward an unselected neighbor. Cycle neighbors with `[` and `]`. **Edge Slide** accepts multiple independent strips of quads. Slide factors stop short of merging the endpoints.
- **Bevel** accepts lengths in meters, centimeters or millimeters. Drag in the viewport to adjust the width and press `[` or `]` to change the number of segments. Shift slows dragging. For knife and slide previews, hold Control during a drag to snap to tenths.

### Animation & History

| Shortcut | Action |
| --- | --- |
| `Space` | Play / Pause active animation clip |
| `K` | Insert keyframe(s) for selected transform/property channels |
| `←` / `→` (after a click in the timeline) | Step backward / forward one frame |
| `⌘Z` | Undo named transaction in active document |
| `⌘⇧Z` | Redo named transaction in active document |
| `⌥⌘Z` | Show the history and go to any step |
| `.` | Repeat the last action |
| `,` | Show or close the card with the values of the last action |
| `⌘S` / `⌘⇧S` | Save / Save As |

---

## 4. Build a Box in Five Minutes

Make a box with recessed panels, give it a picture and send it to a game engine. A trackpad and the keyboard are enough.

### Minute 1: Shape the box

1. Choose **File > New Empty Scene**, click **Add** and pick **Cube**.
2. Press `Tab` to change the shape itself, then `3` to choose faces.
3. Click the front. Press `I`, type `0.15` and press `Return`. A smaller face appears inside the front.
4. Press `E`, type `-0.12` and press `Return`. The panel moves inward.

### Minute 2: Round the edges and mirror it

1. Press `2` to choose edges. Hold `Shift` and click the four outer edges of the front.
2. Press `⌘B`, set **Width** to `0.05 m` and press `Return`.
3. Press `Tab` to get back to the whole object.
4. Open **Modifiers** on the right, click **Add** and choose **Mirror**. Set its axis to Z, and the back gets the same panel.

### Minute 3: Give it a picture

1. Choose the stage **UV & Materials**, then **Unwrap**.
2. Select the edges where the surface may be cut open and click **Mark Cut**. Then click **Unfold** and **Pack Pieces**.
3. Choose **Materials** and click **New**. Under **Images**, add a PNG or JPEG for the color. The picture is saved inside your project.

### Minute 4: Save it

Press `⌘S` and choose a place. You can still change everything later: change the front panel, and the back follows.

### Minute 5: Send it to a game

1. Click **Export** at the top and choose **Game Engine or Web**.
2. The window lists what the file cannot hold, such as area lights. Tick the box if that is fine.
3. Click **Export**. Godot and other engines open the GLB file directly.

### If something surprises you

- **Clicked a generated modifier face and can't edit it?** Generated geometry (such as the mirrored half) is marked read-only so you don't accidentally fight the stack. Either select the corresponding face on the **edit cage** (highlighted overlay) or click **Apply Through Here** in the Modifier Inspector to bake that prefix into an editable mesh.
- **A bevel is refused?** The message names the place and, when there is one, a smaller width that works there. If no width works, leave the named edges out of the selection. See [Cut and bevel](CUT_AND_BEVEL.md#bevel).
- **See a pink/black checker and a Missing Texture warning?** Click the warning in the status strip to jump straight to the affected material well, then click **Relink…** or **Replace…** to choose a valid PNG/JPEG file. Your work is never lost.

---

## 5. Look Inside the Windmill

**Help > Open Windmill Example** opens a small project that uses a bit of everything:

1. **The tower** is a cube with recessed doors, a rounded roof and a sculpted stone base.
2. **The blades** are four linked copies of one blade. Change one, and all four change. **Make Mesh Unique** sets one free.
3. **The colors** come from one picture that is laid over the blades, and a red material for the tip.
4. **The motion** turns the hub once around in 48 frames, so it can repeat without a jump.
5. **To finish**, render it as a movie or export it as GLB with its motion.

---

## 6. GLB & OBJ Conversion Limits and Loss Codes

GLB opens as an unsaved document by default. Choose **Add to current scene** to import into the current project. Unsupported features can be inspected in a separate read-only preview when you enable partial previews. OBJ displays converted bounds as you adjust the source units or up axis and imports into the current project.

Choose **Cancel Import** or press Escape to dismiss a running import. Parsing checks for cancellation as it works. The scene changes only when a complete import is ready. One Undo removes the imported group, including its new meshes, images, rigs and actions. A change to the destination during loading invalidates the pending import.

### Bring in a new version of a file

Objects remember the file they came from. When you change that file in another program and import it again, the import window says **Already in Your Scene** and offers **Replace It**:

- The new shapes come from the file. Names, places, materials, modifiers, collision and motion stay as they are in your scene.
- Objects that you have not moved go where the file has them now. Objects that you moved stay where you put them.
- New objects are added. Objects that the file no longer has stay in your scene, and the window names them.
- If you changed a shape here too, the window asks which version stays.
- One Undo brings everything back.

**Add Another Copy** imports the file beside the first one. MacPoly remembers the name of the file, not its folder.

**Characters** with bones can be replaced too. The window says how many bones match and which moves change. The body, the skin weights and the bones come from the file. Moves that you made or changed in MacPoly stay and are fitted to the new body: with longer arms, the hands reach further and nothing snaps back. Moves you never touched follow the file, and new ones are added. A sword in a hand stays there. If you changed the body here as well, MacPoly asks which version stays. Clothes and hair from MacPoly are made again for the new body, with the settings and colors you chose. A piece that you shaped by hand keeps its shape and only moves along with the bones, and the window names it, so look how it sits.

**Shape keys** take their new form from the file. Their sliders, keyframes, face controls and blinking keep working, and shapes you made in MacPoly are fitted to the new mesh.

MacPoly never silently drops scene features on export. Every export runs a preflight check and classifies unavoidable format omissions using five stable **Loss Codes**:

| Loss Code | Triggered When | Applies To |
| --- | --- | --- |
| `lighting` | Scene lights or studio environment lighting cannot be represented in the target format. | `.glb`, `.obj` |
| `optics` | Animated camera focal length, animated light intensity, or camera-only properties are omitted. | `.glb`, `.obj` |
| `materials` | PBR materials and embedded textures are omitted (OBJ exports geometry only). | `.obj` |
| `animation` | Animation clips are omitted (OBJ export or GLB **Current Pose** export). | `.obj`, `.glb` (Current Pose) |
| `hierarchy` | Parent-child transform hierarchy is flattened into baked world geometry. | `.obj` |

- **Informational Conversions** (modifier evaluation, stripping UV pins/edit cages) do not require loss approval.
- **Smoothed characters.** If Subdivide comes first on a skinned body, GLB and FBX can save a single short clip as animated shapes. This keeps the finished movement and replaces the editable rig in the exported file. Keep the original MacPoly project. Use up to 121 frames with stable topology and two million point samples across the poses. For longer takes try USD. MacPoly remembers the subdivision level when it reopens its smoothed USD characters.
- **Game engines:** add detail levels and collision under **Game Asset** in the Object inspector (**Keep Openings Free** suits arches, huts and chairs), then export GLB or FBX from File → Exchange Profiles. **Join plain colors into one material** in the export window gives the game less to draw. A face from another app can have points that follow up to eight bones. Files keep the four strongest, unless you turn on **Keep up to eight bones for each point** for an engine that reads eight. See [Game assets](PARITY_GAME_ASSETS.md).
- **Draco mesh compression** is optional in File → Exchange Profiles for glTF and GLB. Review [precision and supported streams](PARITY_EXCHANGE.md#draco-mesh-compression) before delivery.
- **Unsupported imports** such as Draco Edgebreaker streams, unauthorized external references, cubic quaternion tracks and malformed OBJ indices produce diagnostics and leave your active document unchanged.
- See [COMPATIBILITY.md](COMPATIBILITY.md) for the complete `.glb` and `.obj` feature tables.

---

## 7. Recovery, Conflicts & Repair Mode

### Crash & Abnormal Exit Recovery

MacPoly writes independent local recovery checkpoints within 30 seconds of your first unsaved commit (and on app backgrounding), retaining the **two most recent verified** checkpoints for every open or untitled document.

- After an abnormal exit, MacPoly opens the **Document Recovery** sheet showing document name, revision, and timestamp.
- Preview the recovered state and click **Open Recovered Copy**. Recovery never silently overwrites a newer saved file on disk.
- If a persistent warning banner reports that checkpoint storage is unavailable (low disk space or permissions), save a copy immediately.

If the recovery folder is temporarily unreadable, restore access and choose **Retry**. When a verified older checkpoint is available, **Show Verified Copies** lets you open it while keeping the unreadable newer one. A lower revision can be the most recent checkpoint after Undo.

Each open document has its own recovery history, even when two packages share a document ID. **Save As** and **Save Copy** keep relative libraries and sequence media pointed at the original files when you choose another folder. Keep those external files available. An untitled recovery copy uses their absolute paths.

### Save Conflicts

If another process modifies a `.macpoly` package while you have it open, MacPoly detects the changed `generation` before replacing the file and offers:
- **Reload from Disk** — Discard local changes and open the newer on-disk version.
- **Save Copy** — Write your changes to a new `.macpoly` file with a fresh document UUID.
- **Cancel** — Keep your edits open without touching disk.

### Repair Mode for Corrupt or Missing Images

If an embedded image inside a `.macpoly` package is missing or fails SHA-256 verification:
1. MacPoly opens the document in **Repair Mode**, displaying a fallback checker and preserving original material references.
2. Normal **Save** and final **Render** are paused for affected materials so broken assets are never published accidentally.
3. Click the status-bar diagnostic to open each broken texture and choose **Relink…** or **Replace…**. Once all references verify, normal saving and rendering resume automatically.

### Structural Corruption or Metal Device Failure

- **Structural Corruption** (damaged `manifest.json`, `scene.json`, or `.mpmesh`): Editable open is blocked to protect your data. Use the recovery sheet to restore the latest verified checkpoint, or open readable non-manifold geometry in **Read-Only Preview** to inspect element IDs.
- **Metal Initialization Failure**: Menus, Recovery, and **File → Save Copy…** remain active even if no GPU is available so you can always rescue your work.

---

## 8. Bundled `macpoly` Command-Line Tool

The bundled `macpoly` CLI lives at `MacPoly.app/Contents/Helpers/macpoly` and shares the exact evaluation, storage, export, and Metal render engines as the GUI:

```sh
macpoly validate Windmill.macpoly --json
macpoly inspect Windmill.macpoly --json
macpoly export Windmill.macpoly --format glb --output Windmill.glb --allow-loss lighting
macpoly export Windmill.macpoly --format usdz --output Windmill.usdz --allow-loss lighting
macpoly render Windmill.macpoly --clip Turn --frame 12 --engine pathtracer --spp 64 --output Turn-0012.png
macpoly render Windmill.macpoly --clip Turn --range 0:47 --output Frames --resume
macpoly render Windmill.macpoly --clip Turn --range 0:47 --output Turn.mp4
macpoly mcp --live
```

- Use `--json` for machine-readable UTF-8 stdout (`Schemas/cli-result.schema.json`); progress streams to stderr.
- The file name decides the format: `.png`, `.mp4` (H.264) or `.mov` (ProRes 422), and a folder gets one PNG per frame. `--format` picks another one, such as `hevc` or `prores4444`, and has to fit the ending.
- To finish an interrupted sequence, keep the original frames and `manifest.render.json` together. Use `--resume` with the same settings and renderer build. If you switch between raster and path tracing or the renderer build changes, start in a new output folder. This keeps the previous frames available for comparison.
- After a material, lighting or camera change, choose a fresh output directory if Resume refuses the old manifest. Older manifests and tile checkpoints from before the appearance and clipping fixes need a fresh render.

- Use `--overwrite` only to replace existing outputs. You cannot combine it with `--resume`.
- Exit codes: `0` success, `2` usage, `3` invalid input, `4` unsupported / unapproved loss, `5` I/O or collision, `6` Metal/render failure, `130` interrupted.

## Mesh and UV editing shortcuts

In Edit mode, see [Weld by Distance and Bridge Edge Loops](MESH_EDITING.md) for adjustable mesh joins. Under **Edit → Mesh Selection**, [Select Similar](SELECT_SIMILAR.md) finds matching vertices, edges or faces. [Region to Boundary Loop and Loop to Region](SELECT_REGION.md) switch between a patch of faces and its perimeter.

In the UV editor, use the **Point**, **Face** and **Island** picker and [UV Tools](UV_ISLANDS.md) to select, align or flip UVs. The face picker remains the default.

See [Editing meshes with multiple UV maps and colors](LAYER_EDITING.md) for how cuts, bevels, extrusion, Separate and Join handle seams, pins and texture assignments.
