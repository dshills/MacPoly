# Everyday commands

Hide things, select with a lasso, copy between projects, correct what you just did, and put things exactly where they belong.

## Hide, reveal and isolate

| Key | Command | In Object mode | In Edit mode |
| --- | --- | --- | --- |
| `H` | Hide Selected | Selected objects | Selected points, edges or faces |
| `⇧H` | Hide Unselected | Everything else | Everything else |
| `⌥H` | Reveal Hidden | Brings hidden objects back, selected | Brings hidden parts back, selected |
| `/` | Isolate Selected | Shows only the selection, up close. Press it again to go back to what was visible before, and to the view you had | The same, for the edited objects |

A note on the canvas counts what is hidden, with lights and cameras named apart. Hidden parts cannot be picked or edited, they are saved with the project, and they still render. The commands are also in the View menu.

## Select with a box, a lasso or a brush

`V` selects with a box, `L` with a lasso and `B` with a brush. `[` and `]` change the brush size. Hold Shift to add and Command to take away. Covered parts stay out unless you see through objects (`⌥Z`). The same tools pick bones on a rig.

## Copy and paste

`⌘C`, `⌘X` and `⌘V` work on objects, within a project or between two open projects. Materials, meshes, modifiers, children and rigs come along. Paste in Place keeps the exact position. When the pasted objects are not fully in view, the view goes to them.

A character comes with everything it wears and holds: hair, clothes, and what is attached to its bones or hangs from it. That goes for **Duplicate** too. The copy has bones and moves of its own. To copy only a sword or a jacket, select just that. **Delete** still leaves a sword where it is.

## Adjust, repeat and go back

After you add something, move objects or use a mesh tool, a small card shows its values. Type a new value and the last step changes. It stays one undo step.

| Key | Command |
| --- | --- |
| `,` | Close the card, or bring it back |
| `.` | Repeat the last action on what is selected now |
| `⌥⌘Z` | Show the history. Click any step to go there |

Going back keeps the later steps until you change something.

The card works for every tool in the Mesh menu that has values, the modeling tools with a preview too. In a low window it shows the first values, and **More** shows the rest.

All keys on this page can be changed in Settings.

## Change many objects at once

Select several objects and change a value in the inspector. Every selected object that has this value gets it, as one undo step. This works for position, rotation and size, for lights and cameras, for materials, and for modifiers of the same kind.

- The line below the name says how many objects change. Turn its switch off to change only the active object.
- **Mixed** marks a value that differs. Click it to give all the value of the active object, or set a new one.
- Values you leave alone stay different.
- Locked objects stay as they are.
- The eye, camera and lock of a selected row in the scene list also count for the whole selection.

## Tidy the scene list

Drag a row to a new place. A selected row takes the whole selection along. A line at the bottom of the list says what letting go does.

| Let go | What happens |
| --- | --- |
| Between two rows | The rows go there |
| On an object | It becomes the parent |
| On a collection | The rows go into it. A closed one opens after a moment |
| On the New Collection button | The rows go into a new collection, and you can type its name |

Nothing moves in the scene itself. **Arrange** in the menu of a row does the same without dragging.

## Snapping

Click **Snap** in the tools, or press `⇧Tab` to turn snapping on or off.

- **Snap to** the grid, points, edges, edge middles, surfaces, face centers, or the place where a line from the start meets an edge at a right angle. Exact points win over edges, and edges win over surfaces.
- In Edit mode, parts also snap to the rest of their own mesh.
- **Steps** sets how far Move, Rotate and Scale jump. "Count from where it started" moves by whole steps. Otherwise things land on the lines of the grid.

## Directions, turning point and anchor

**Follow** chooses the directions of Move, Rotate and Scale: the world, the object, its parent, the selected surface, the view or the anchor. **Keep These Directions** remembers the ones of the selection.

**Turn around** chooses the point that Rotate and Scale work around: the middle of the selection, the middle of its box, each object's own center, the last selected one, or the anchor.

The **anchor** is a point that you place. Press `P` to put it under the pointer. It lands on exact points and takes the direction of the surface. You can also put it on the selection, or move the selection to it. These commands are under Edit > Snapping and Directions.

## For agents

`visibility_change`, `selection_region`, `clipboard_use`, `action_adjust`, `history_go` and `selection_transform` do the same through MCP.

## Limits

- Objects cannot be skewed. Stretching a tilted object along the world changes its own sides by their share of the stretch.
- An action that followed a path you drew, such as a cut, cannot be repeated.
- A move that also tilted objects to a surface can be undone, but its values cannot be changed afterwards.
- While Record is on, a move becomes a key in the animation. Undo it instead of changing its values.
- The anchor, the directions and the turning point belong to the window. They are not saved in the project.
