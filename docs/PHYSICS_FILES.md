# Physics in files

## Saving

A project keeps everything you set in Physics: the settings of each object, joints, gravity, wind, the floor and the frame range. It also keeps the last result. Falling and joined bodies are ordinary keys in an action of their own. Cloth and soft bodies keep the solved position of every point.

Solved cloth can make a project large. One point takes 6 bytes per frame, so a sheet of 10,000 points over 250 frames takes about 15 MB. Clear the result before you send a project if the other person can run physics again.

Projects with physics need MacPoly's package reader 1.15 or newer. Projects without physics are saved exactly as before and still open in older versions.

If the solved motion in a project is damaged or missing, MacPoly does not open the project and names the object. Your file is left as it is. Restore it from a backup or from Recovery.

## Libraries

Linking or appending a project brings its physics along. Joints and pinned points refer to the new copies.

- The first library you add sets the gravity, wind, floor and frames of a shot that has no physics. Otherwise the shot keeps its own.
- A shot plays one physics result. If it already has one, bodies from the library still bring their keys as an ordinary action. Cloth and soft bodies do not bring their motion. Run physics again to include them.
- A joint is removed when one of its objects is missing. Pinned points stay in place when the object they follow is missing.

The review lists each of these before you apply it. Resync asks you to choose when you and the library both changed the same physics.

Because the copies are new objects, a result that came from a library may be shown as out of date.

## Export

| Format | Falling and joined bodies | Cloth and soft bodies |
| --- | --- | --- |
| USD, USDZ | Animated | Animated points, with modifiers applied |
| GLB, glTF, FBX | Animated | Authored shape. Export one frame for a solved pose |
| Blender | Animated | Authored shape |
| Alembic | Animated | Animated points, with modifiers applied |
| OBJ, STL, PLY, SVG | One frame | One frame |

USD writes up to 12 million animated points, counted as face corners times frames. Larger motion is frozen at its first frame, and the export names the object. Shorten the action, or use a lighter mesh.

Physics settings, joints, gravity and wind stay in MacPoly. Keep the project if you want to change them later.
