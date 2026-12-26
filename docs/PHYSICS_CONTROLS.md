# Physics controls

Physics makes objects fall, bump, hang, drape and squash. You choose what each object does, press **Simulate**, and MacPoly works out the motion and plays it.

## Use

1. Select a shape. In the inspector's Object tab, open **Physics** and choose what it does.
2. Set the things it should hit to **Obstacle**. A floor without end is there already, at height 0.
3. Press **Simulate**. You can cancel at any time, and one Undo takes the motion out again.
4. Change a setting and press **Update** to see the difference.

| Choice | What the object does |
| --- | --- |
| Falls | Drops, tumbles and bumps into things |
| Obstacle | Stays put, or follows its keys, and others hit it |
| Cloth | Folds and drapes like fabric |
| Soft | Squashes and springs back like jelly. Needs a closed shape |

When several objects are selected, a change applies to all of them. A setting on which they differ shows "Mixed". The switch in the section's title turns physics off for an object and keeps its settings. **Remove Physics** takes them away.

Numbers are checked while you type, and a wrong one says why. Return applies it and Escape puts the old one back. Lengths use the unit at the top of the inspector and also accept m, cm and mm. Mass also accepts g and t.

## The state of the motion

| State | Meaning |
| --- | --- |
| Ready to simulate | Nothing has been worked out yet |
| Simulating | It can be cancelled. An edit to the scene meanwhile stops the result from being used. Looking around and selecting do not |
| Up to date | **Play** starts it from its first frame |
| Out of date | Something that matters to the motion has changed. **Update** makes it again |
| Physics could not run | The reason, and a button that selects the object it is about |

**Remove Result** takes out the solved motion and brings your own animation back. The settings stay. The same state and buttons are above the keys in the Animate workspace.

## Cloth that can fold

A cloth folds where its faces meet, so a plane with one face stays flat. When a cloth or soft shape has fewer than 64 faces, the panel says so and offers **Make It Finer**. It splits the faces, keeps the outline and the pinned points, and is one undo step.

To try wind, start with a subdivided sheet and set **Wind** in **Physics Scene**. Point it straight up to lift a horizontal sheet, or pin one edge to make a flag. MacPoly now distributes air drag across the four corners of each quad. A free sheet in uniform wind stays flat. Pinning an edge or changing the wind across the surface gives it a reason to bend. Simulate again to see the change in a scene with a saved result.

## Joints

Select one object to hang it on a point in the world, or two to join them, then choose **Add Joint**. The kinds are Fixed, Hinge, Ball, Slider, Spring and Distance. Objects without physics get it: the first one falls and the other becomes an obstacle.

A new joint sits between the two objects, or at the top of a single one. Open its row to rename it, move it, turn its axis, limit it, give it a motor or let it break. Only settings that its kind uses are shown. A spring or distance joint also asks where it is attached at the other end: the center of the other object, or a point you choose. The switch turns it off without losing it.

## Pinned points

Cloth and soft bodies can hang by some of their points. **Choose Points…** opens Edit mode. Select points, edges or faces and choose **Pin Selected Points**. With **Pinned To**, the points follow another object, such as a flagpole.

## The scene

**Physics Scene**, on the Scene tab, holds gravity, wind, the floor, the first and last frame, the speed of time and the quality. It also lists every joint. Draft is quick. Fine takes about four times as long as Normal, and Finest about sixteen times.

All of this is in the command palette too, under Physics.

The older **Simulation** window is still there for water, smoke, particles and hair. The Bake Rigid Drop and Drape Cloth buttons have gone, because Falls and Cloth do the same with settings you can change later.
