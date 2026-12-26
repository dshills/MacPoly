# Redirect a marble

**20 minutes · Intermediate · Physics**

Open [Marble Run](../../../Examples/MarbleRun.macpoly). Follow *Marble 02 Cobalt* from the track to the funnel, then change the exit path without editing a single marble key.

![Wooden tracks, brass funnel and hanging bells](../../assets/MarbleRun.webp)

## In the studio

1. Play *Physics* in **Animate**. Pause where the first cobalt marble reaches *Ramp 1*. Write down the frame number and which side of the ramp it touches. Save a reference PNG.
2. Use **File → Save As…** to make *Ramp test*. Keep the original as your control. A new run can replace the previous simulation result.
3. Go to frame **0**. In **Model**, select *Ramp 1*. Under **Object → Physics**, check its collision outline. Leave it an **Obstacle**.
4. Write down its horizontal position. Move it sideways by about one marble radius. Leave the gate pins alone. Choose **Update** for an existing run or **Simulate** for a new run.
5. After the calculation finishes, play the result clip. Compare the recorded frame, then follow the ball for another second. Save a second image at the same frame.

## Check your work

The incoming path should agree until the marble touches the changed obstacle. If it misses, halve the displacement and update again. The test is useful even when the ball leaves the track.

**If you get stuck.** If only the pins move, you are watching *Gate*. Select the solved clip. If the ball passes through the ramp, inspect the collision shape from the side.

**Try another take.** Find the smallest offset that makes the first cobalt marble miss the next ramp. Record two positions on either side of that threshold.

[Academy](README.md) · [Preview the run](../motion/MarbleRun.mp4) · [Run physics](../../PHYSICS_RUN.md) · [Collisions](../../PHYSICS_CANVAS.md)
