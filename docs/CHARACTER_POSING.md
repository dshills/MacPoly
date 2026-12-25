# Character Rigging and Posing

Pose bones, paint weights and add a human rig directly in the canvas. Every change is one undo step.
The buttons are in the inspector under **Skeleton and Skin**, in the part **On the Canvas**. The command palette has them too.

## Add a human rig

1. Select the mesh of a standing body that faces +Z. It can stand anywhere in the scene.
2. Choose **Add Human Rig…**. Dots appear at the hips, spine, neck, shoulders, elbows, wrists, knees and ankles.
3. Drag each dot into its joint. The dot goes to the middle of the limb. The other side moves with it.
4. Choose **Add Rig**. MacPoly creates the bones, IK for hands and feet, and the weights in one step.

The button stays off while a marker is out of place, and the panel says which one.

## Pose bones

Choose **Pose Bones** and click a bone. Hold Shift for several, or drag a box around them. Then use Move, Rotate or Scale.

- Every selected bone turns about its own head, so a set of finger bones curls.
- Drag the end of an IK chain with Move to place a hand or foot. The arm or leg follows.
- A connected bone cannot be moved away from its parent. Turn on **Follow Chain** to turn the bones above it instead.
- A bone that IK or a constraint fully holds says so when you try to turn it.
- With **Auto Key** on, each drag stores keys at the playhead. An IK goal without an object gets one, so that it can hold keys.
- A key belongs to the current clip. The pose in other clips stays as it was.
- **Add Key** (K) keys the selected bones as they stand.
- Escape cancels a drag. Escape again leaves the tool.

**Copy**, **Paste** and **Paste Mirrored** work on the selected bones, or on all bones. Poses paste between characters with the same bone names.
They also carry where hands and feet with IK are.
**Reset** puts bones back to rest, and their IK goals with them. **Poses** saves poses and blends toward them. **In-Between** sets a pose between the keys on both sides of the playhead.

## Weights

**Bind by Shape** makes weights that follow the surface, so that one leg does not pull the other. It works on open meshes and on meshes with several parts.
A part without a bone inside uses the nearest bone. Points without a solution are listed, and a button selects them. **Bind Automatic Weights** still uses plain distance.

**Paint Weights** shows the weights as colors: red follows the bone fully, blue not at all.

- Drag on the skin to paint. Hold Command and click to choose another bone.
- **Add**, **Subtract**, **Set** and **Smooth** use Size and Strength. `[` and `]` change the size.
- **Gradient** goes from full weight at the start of the drag to none at its end.
- **Mirror** also paints the bone on the other side. **Lock** protects the weights of a bone.
- **Weight Tools** smooths, sharpens, mirrors, limits or cleans the whole mesh. Points a tool had to leave alone are listed, and a button selects them.

Sides are matched by name, such as `Hand.L` and `Hand.R`, and by place. Bones on the center line mirror onto themselves.

## Bone constraints

Click a bone while posing and choose **Constraints**.

| Constraint | What it does |
| --- | --- |
| Aim At | Points an axis of the bone at an object, bone or point |
| Limit Rotation | Keeps the turn from rest within limits on each axis |
| Match Rotation | Turns the bone like another bone |
| Stretch To | Points at a target and changes length to reach it |
| Follow a Curve | Lays a chain of bones along a curve object, with twist and optional stretch |

These constraints had other names before: Damped Track, Copy Rotation and Spline IK. Projects made with them keep working.

## Objects that follow a bone

An object can follow a bone in almost every rule under **Follow and Limit**: aim at it, match it, keep a distance from it, orbit around it, follow a mix of bones or move in step with it.

1. Select the object and choose the rule from **Add**.
2. Click the bone in the canvas, or use **Choose by Name**.

To change the bone later, press the target button on the card (**Click in Canvas**) and click another one.
In **Move in Step With**, a bone counts from its rest and around its own axes, so an elbow can swell a muscle or push a piston.
**Attach to Bone** is still the way to put something into a hand, because it also lets go and picks up on cue.

## Feet on uneven ground

1. Select the object that the foot’s IK goal follows.
2. Choose **Follow and Limit**, **Add**, **Stay on a Surface** and click the ground.
3. For a walk that already has keys, choose **Ride over it**, so that the foot still lifts.

**Gap** starts at the height of the ankle above the sole, so the sole touches the ground at once.
You can switch between **Rest on it** and **Ride over it** at any time: a foot that stands stays where it is. A foot that the walk holds in the air at that moment lifts, because riding brings its steps back.
The foot tilts with the slope, and heel and toes both stay down. A heel that rolls up in the walk still does.
**Tilt with the goal** on the card of the leg turns the tilt on or off. Characters you posed earlier stay as they are until you turn it on.

## Bone groups

New characters come with colored groups: body, arms, legs and fingers. Choose **Groups** while posing to see them.

- Click a name to select its bones. Click the dot to change the color.
- Click the eye to hide a group. Hidden bones keep working, but nobody can select them by accident. The button then says how many groups are hidden, and **Show All** in the list brings them back.
- Select some bones and choose **New Group** to make your own. The **…** menu renames a group, changes its bones or deletes it. Deleting a group keeps its bones.
- **Make Groups** adds the ready groups to an imported armature. Groups that are already there stay as they are. **Add Colors** appears while no group has a color.

**Helpers** holds bones that move by themselves, such as the one that turns the forearm with the hand. It starts hidden. Goals and controls stay in sight, in the group of the arm or leg they move.

A bone in two groups takes the color of the first one, and is hidden as soon as one of them is.

## Motion trails and ghosts

**Trails** shows the path of the selected bones or objects. Yellow dots are keys. Red is before the playhead, green after it.
Ghosts show nearby poses. Long ranges are drawn with fewer points. Renders and exports never show trails or ghosts.

## Fewer bones for a game

A game has to move every bone of every figure in every frame. **Fewer Bones for a Game…** in the Character card, or in Rigging, takes bones away and keeps the look:

1. Say how many bones the whole figure may keep, or set the number for one part, such as the skirt. MacPoly picks the bones that show the least. Or click bones in the drawing: those go, whatever it looks like.
2. MacPoly works out new weights for every point that followed them, from the bones that move most alike in your clips.
3. It then plays every frame of every clip and says how far the surface moves at most, in millimeters, with the clip and the frame. Look at that frame before you decide.

**Use Fewer Bones** is one undo step. The bones that stay move exactly as before. Where a bone lost the one above it, its keys are written anew.

Drawn hair stays as light as you made it. A new color or another swing leaves its bones and weights alone, and after a change of its form the bones that are left follow the new form. Only braids and locks that are new bring bones of their own, and MacPoly tells you how many. To get all bones back, set the swing of the hair to 0 and then up again.

Some bones always stay, and MacPoly says why: those that hold an object, belong to a goal or a bone constraint, drive something, have locked weights, or make up the body that ready moves and weapon grips look for. Without a clip there is nothing to compare, so add the moves first.

## Files

- GLB, FBX and USD store the finished motion as keys. Held feet, goals and bones that follow others arrive as plain motion of the bones. See [Characters in USD](OPEN_MORE_FILES.md#characters-in-usd).
- `.blend` files name each bone constraint they cannot store.
- `.blend` files keep bone groups and which of them are hidden, but not their colors. In Blender a bone shows as soon as one of its groups does. GLB, FBX and USD have no bone groups. All bones are written, hidden or not.
- Projects with colored or hidden bone groups need MacPoly 1.17 or newer.
- Projects with the new constraints, keyed bone scale or saved poses with IK goals need MacPoly 1.14 or newer. Other projects do not change.

## Connected tools

`rig_shape_weights`, `rig_weight_tool`, `rig_weight_stroke`, `rig_pose_edit`, `rig_reduce_bones`, `rig_bone_relation`, `rig_add_human` and `motion_trails` do the same work. See [MCP.md](MCP.md).
