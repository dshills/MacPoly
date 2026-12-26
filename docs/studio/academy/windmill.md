# Change one blade

**10 minutes · Beginner · Modeling and motion**

Start with [Turning Windmill](../../../Examples/Windmill.macpoly). Choose **File → Save As…** and name your copy *Long blade*. The four blades share a mesh. Give one a different silhouette and keep the existing rotation.

![Four blades around the red hub of a white tower](../thumbs/Windmill.webp)

## In the studio

1. Open **Animate**, choose *Turn* and set frame **0**. In the Scene list, expand *Rotor* and select *Blade_1*. Press **F** to fill the view with it.
2. Choose **Mesh → Make Mesh Unique** in Object mode. This separates the blade’s shape while leaving it attached to the rotor.
3. Press **Tab**, then **3** for faces. Orbit until you can click the small end face farthest from the hub. Press **E**, pull out a short extension and press **Return**. Press **Tab** again.
4. Choose **Shot View** and play with **Space**. Compare frames **0**, **12**, **24** and **36**. Follow your extension through each quarter turn.
5. In **Render → Movie**, choose *Turn*, *ShotCamera*, frames **0–47**, **Small** and **MP4, plays anywhere**. Click **Render Movie…**. Save the project too.

## Check your work

Only one tip should extend farther. At 24 frames per second, this 48-frame movie lasts two seconds. The next rotation key closes the loop at 48, so including frame 48 would hold the first pose twice.

**If you get stuck.** If every blade changes, undo the extrusion, leave Edit mode and make the selected mesh unique. If the tower fills the frame, choose the blade by name before pressing F.

**Try another take.** Leave the mesh linked in a second copy. Repeat the extrusion once and compare all four blades.

[Academy](README.md) · [Watch the original](../motion/Windmill.mp4) · [Edit a mesh](../../MESH_EDITING.md)
