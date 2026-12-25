# Physics on the canvas

Select an object that has physics and its collision shape appears as a fine outline. This is the shape that takes part in
collisions, which is often simpler than the object. Green outlines are bodies and cloth. Violet outlines are obstacles, and collision for game engines on objects without physics.

## Joints

Every joint has a symbol for its kind. It keeps its size on screen when you zoom.

| Joint | Symbol | Limits |
| --- | --- | --- |
| Hinge | A pin with two leaves, along the axis it turns on | An arc from the lowest to the highest angle |
| Ball | A ball in a socket | A cone for the largest swing |
| Slider | A block on two rails, along the axis it slides on | Stops at both ends |
| Fixed | A padlock | None |
| Spring | A coil between its two ends | None |
| Distance | A rod between its two ends | Bars at the shortest and longest distance |

Lines lead from the symbol to both objects. A joint with only one object is attached to the world and has a sign for solid
ground. Joints of the selected objects are clear, and the others are faint.

- **Select** a joint by clicking its symbol. It turns orange, and its settings open in the inspector. Opening a joint
  there selects it here too.
- **Move** it with the Move tool (W), and **turn** its axis with the Rotate tool (E). Snapping works as it does for objects. The
  objects stay where they are. Each drag is one undo step, and Escape cancels it.
- **Springs and distance joints** have two ends. Click the end you want and move it with the Move tool. The larger dot shows
  which end you hold. They have no direction of their own, so the Rotate tool leaves them alone.
- **Remove** it with Delete. The objects stay.
- **Let go** of it with Escape, or select something else.

## Pinned cloth points

Pins mark the points that hold a cloth in place, while the cloth is selected and in Edit mode. A cloth with more than 2,000
pins shows a part of them.

## Good to know

- Outlines, symbols and pins follow the objects during playback.
- Turn all of them off with **Show physics shapes, joints and pins** in View Options.
- They are never part of a render, an export, a thumbnail or the Render stage.
- The outline of a detailed object can take a moment to appear the first time.
