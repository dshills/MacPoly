# Shape Keys and Faces

A shape key is one change of a mesh, such as a smile. The base shape stays as it is, and a slider mixes each key in.
Everything is in the inspector under **Shape Keys** while a mesh is selected. The command palette has the main steps too. Every change is one undo step.

## Make a smile

1. Select the face and choose **New Shape**. A bar above the canvas says **Editing** and the name of the shape.
2. Move points, or switch to Sculpt and use a brush. Only this shape changes.
3. Choose **Done**. The shape has a picture with a slider below it.

Click the name to choose a shape, or double-click it to rename it. Double-click the picture to edit the shape again. Click the **Base** picture to edit the base shape. The bar above the canvas always says which of the two you are changing.

A key can only move points. To add or remove points, choose **Done** and change the base shape.

### Shapes on a sculpted face

A mesh with sculpt levels can have shape keys too, and you can add either one first. A shape moves the points of the simple base, and all sculpted detail goes along smoothly. While you edit a shape you see the simple base. Choose **Done** to see the shape with all detail. GLB and FBX get the finest level with its shapes.

## Make the other side

Choose **Mirror to the Other Side** from the menu of a shape. “Smile Left” gives “Smile Right”. The mesh has to be alike on both sides of its X axis.

## Arrange and combine

The menu of each picture, and the settings below the pictures, hold the rest:

- **Turn Off** hides a shape without losing its strength or keyframes. **Show Alone** shows only that shape, in full.
- The range sets how far the slider goes, from -10 to 10. A smile that also goes below 0 becomes a frown.
- A key can **build on** another key. Then it adds only its own difference, as a grin on top of a smile.
- Blend a share of a key into another key or into the base shape.
- Copy keys to selected objects that have the same points.
- A key can work on one part of the mesh only. See [Limit a shape to an area](#limit-a-shape-to-an-area).
- **Start From** makes a new shape from the shapes that are mixed in now.

## Limit a shape to an area

Sometimes a shape should move only part of the mesh, such as one corner of the mouth. Choose the shape and open **Works on** in the settings below the pictures:

- **Only the Selection** takes the points that you selected in Edit mode. The edge fades out just around them.
- **Paint an Area…** opens the brush. Paint where the shape should work.
- A group that the mesh already has works too, and several shapes and modifiers can share one.

**Softer Edge** lets the shape fade out further, and once more each time you press it. **Everywhere else** turns the area around. Command search has **Limit Shape Key to an Area** for the chosen shape.

The shape keeps all of its points, so you can change the area later or choose **Whole Shape** again. While you edit the shape itself, it shows whole. Mirroring a shape, or copying it to another object, takes the shape as it looks and leaves the area behind.

Agents use `shape_key_edit` with the action `limit`, and `group_edit` to fill and soften groups.

## Animate with face sliders

Choose **Add Sliders for All Shapes**. Sliders appear beside the face on the canvas. A left and a right shape share one pad: up moves both, and sideways moves one side.

Drag a knob to pose the face. The diamond beside a slider writes a keyframe at the playhead, and with **Auto Key** on every drag does. So a talking face can be animated without the inspector. Each slider has its own row in the timeline, where you drag, copy, ease and delete its keys like any others. The Curves tab shows how fast it moves.

A slider adds to the strength that a shape already has, and the sum stays inside the range of the shape.

## Characters that are ready to smile

New characters have a face that already moves. Select one, and four sliders appear beside its head: **Brows**, **Blink**, **Smile** and **Open Mouth**. Pull Blink or Smile sideways to move one side only.

The shapes have the names that ARKit uses, so game engines and face trackers can find them: `eyeBlinkLeft`, `eyeBlinkRight`, `jawOpen`, `mouthSmileLeft`, `mouthSmileRight`, `browInnerUp`, `browOuterUpLeft`, `browOuterUpRight`, `browDownLeft` and `browDownRight`. Left and right are those of the character. You can edit them like any shape of your own.

Brows, lips and the inside of the mouth have materials of their own. Brows follow the color of the hair, a little darker, until you choose a color for them. Characters that you made before stay as they are.

### Blinking by itself

New characters blink by themselves, about every four seconds and each in a rhythm of its own. The same frame always shows the same eyes, whether you play, scrub or render it. Your own work with the Blink slider still counts: the blink comes on top.

- Turn **Blinks by Itself** on or off in the Shape Keys panel, under Face Sliders. It works for every face with a shape that has “blink” in its name. Scripts use `character.blink`.
- In clips shorter than two seconds, such as a quick walk, the eyes stay open. In every clip they are open at the start and at the end, so loops join up.
- GLB, glTF and FBX get the blinks as keyframes. Turn off **Include automatic blinking** when you export for a game that blinks the eyes itself.

## Files

- GLB and FBX keep names, order and strength. Shapes that are turned off or shown alone arrive as they look, and slider motion becomes keyframes of the shapes. The sliders themselves stay in the MacPoly project.
- `.blend` files keep ranges as well. A key that builds on another is written as its own difference.
- Shapes that are limited to an area arrive in all of these files as they look, soft edge included.
- A project with a face that blinks by itself also needs MacPoly 1.17 or later, and older versions say so when they open it.
- A project that uses ranges, turned-off shapes, keys on other keys, areas or face sliders needs MacPoly 1.17 or later. Other projects are saved as before.
