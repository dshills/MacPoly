# Running Physics

A physics run works out how the rigid objects, cloth and soft bodies of the open scene move, and stores the result as a new clip. The clip you had stays as it was.

## What a run does

- It starts from the active clip, or from the clip that the last run started from. That clip gives the frame rate. Without a clip the rate is 24 frames per second.
- Objects with physics start where they are at the first physics frame. Parents, constraints and keys all count.
- Obstacles follow their keys, parents and constraints during the run, and push what they meet.
- A rigid object, cloth or soft body with a release frame follows its keys until that frame. It then keeps the speed that its keys gave it, plus the velocity in its physics settings.
- Rigid objects are solved first, then cloth and soft bodies. Cloth meets the rigid objects but does not push them.
- Time scale slows or speeds up the physics. The keys of obstacles keep their own timing.

The new clip holds the solved motion and a copy of everything else the source clip does. Rigid objects get location and rotation keys, which you can edit. Stretches where an object rests or moves evenly get few keys. Cloth and soft bodies get a position for each point at each frame, and their modifiers still apply on top.

Running again replaces the last result. It uses the same source clip, so motion never builds up from run to run.

## When a result is out of date

MacPoly marks a result as out of date after a change to something that the run reads, such as a mesh, a transform, a joint, a key or a physics setting. New names, materials, UV maps and visibility do not count.

If you add or remove points on simulated cloth, it shows the mesh as you modelled it, with a note, until you run physics again.

## Before you run

These stop a run, and MacPoly names the object:

| Problem | What to do |
| --- | --- |
| The object is locked | Unlock it, or turn its physics off |
| It has no faces or no size | Add geometry, or scale it up |
| A rigid object is parented to another rigid object | Clear the parent, or turn physics off for one of them |
| A rigid object has constraints, or a driver on its location | Turn them off, or make it an obstacle |
| The parent of a rigid object has uneven scale | Apply the scale of the parent |
| Cloth shares its mesh with another object | Give it a mesh of its own |
| Cloth has a skin, shape keys or sculpt levels | Remove or apply them, or make it an obstacle |
| A joint holds an object without physics, or cloth | Make the object rigid or an obstacle, or pin the cloth instead |

## Limits

- An obstacle that bends or changes shape keeps the collision shape it has at the first physics frame. So does an object whose scale is animated.
- An object that rides on a rigid object follows it one small step late during the run.
- Drivers that read the location of a rigid object read its place in the source clip.
- Cloth moves when the result clip itself is active, and not when an animation layer plays that clip.
