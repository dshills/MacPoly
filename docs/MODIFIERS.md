# Modifiers and groups

A modifier changes how an object looks and leaves the original as it is. **Add** in the Modifiers section of the inspector shows every modifier as a picture of what it does. The search understands everyday words such as *cable*, *snow* or *decal*. The stack reads from top to bottom.

## Limit a modifier to part of a mesh

On a modifier that supports **Where**, choose which points it affects.

| Choice | What it does |
| --- | --- |
| Whole Object | The usual case |
| Only the Selection | Makes a group from the points selected in Edit mode |
| Paint an Area | Makes an empty group and picks up the brush |
| A group | Uses a group that the mesh has |
| Above a Height | Fades in between two heights, for example a snow line |
| Near an Object | Fades out with the distance to another object |
| By a Picture | Bright parts are inside |
| Sculpt Mask, a bone's area | Uses what sculpting or rigging already made |

The bulb lights the area up on the mesh. **Everywhere else** turns it around. Heights, distances and pictures are measured again whenever the mesh changes.

Bevel, Thickness, Bumps, Smooth, Shrinkwrap, Cage, Curve, the bends, and the modifiers below can be limited. The others work on the whole mesh and have no Where menu.

**Shown in** leaves a modifier out of the canvas, Edit mode or final pictures. Heavy subdivision can wait for the final picture that way.

When you add a modifier across several objects in a shared edit, each copy keeps the **Shown in** settings. Choose **Where** on each object to target its own points. If you [separate selected faces](MESH_EDITING.md#separate-a-painted-part) from one mesh, the new part keeps both settings.

## Groups

A group is a named part of a mesh with a strength for each point. The Groups section makes, renames, paints, fills and removes groups. The brush is the one that paints bone weights: Add, Subtract, Set, Smooth and Gradient. Groups stay with their points through edits, cuts and saving, and are separate from bones.

## The newer modifiers

| Modifier | Use | Good to know |
| --- | --- | --- |
| Picture Relief | Raises the surface by a picture | Follows a UV map. Pictures with 16 bits stay smooth |
| Waves, Ripples | Water, flags | Travel as time runs |
| Bend Between | A cable or hose between two objects | Empty objects make good handles |
| Build Up | Brings the object in piece by piece | Plays with the timeline or is keyed |
| Follow | Clothing on a posed body, or a cage around a shape | Fit Again takes the present places as the start |
| Body from Edges | A round body around a skeleton of edges | A group makes limbs thinner |
| Project Picture | A decal from a camera or an object | Move that object to place it |
| Hide Part, Triangles | Leave out an area, split faces | |

Waves, relief and bends need points to move. When an object has too few, its card offers **Add Detail**.

Every number of these modifiers can be keyed under **Animate a Value**. **Copy to Selected** puts a modifier on the other selected objects, and says what could not come along. **Apply Through Here** keeps the shape on screen.

## For agents and scripts

`modifier_shape` adds or changes the newer modifiers, `modifier_limit` sets Where and Shown in, `modifier_copy` copies, and `group_edit` lists, assigns, fills, renames and removes groups. Each is one undo step and refuses settings that it does not know.

## Files

Projects that use any of this need reader 1.17 with `vertex-groups.v1`. Other projects are written as before. GLB, FBX, OBJ, STL and USD carry the finished shape. Saving as `.blend` asks for the newer modifiers to be applied first and names groups and visibility as left behind.

## Not there yet

- A followed object with a node graph, or with a modifier that cuts it differently in every pose, is followed as it is before its modifiers.
- An object that a simulation moves can be followed, but Follow cannot be applied while the solved motion is there.
- Turning a mesh into a volume and back waits for the volumes work.
