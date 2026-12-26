# Redirect a marble

**20 minutes · Intermediate · Physics**

Open [Marble Run](../../../Examples/MarbleRun.macpoly). Follow *Marble 24 Cobalt* from the funnel onto *Ramp 1*. Change its path by moving the ramp. Leave the marble’s keys alone.

![Wooden tracks, brass funnel and hanging bells](../../assets/MarbleRun.webp)

## In the studio

1. In **Animate**, choose *Physics*. Select *Marble 24 Cobalt* by name. Scrub from the funnel at frame **0** to frame **45**. Look for the ball near the exit of *Ramp 1*. Save a reference PNG.
2. Use **File → Save As…** to make *Ramp test*. Keep the original as your control. A new run can replace the previous simulation result.
3. Return to frame **0**. Turn **Auto Key** off. In **Model**, select *Ramp 1*. Check **Object → Physics**. Leave it an **Obstacle**.
4. In **Object → Transform**, set **Position Z** from **0** to **0.11 m**, one marble radius. Press **Return**. Leave X, Y and the gate pins alone. In **Physics**, click **Update**.
5. Play the new result. Save a second picture at frame **45** with the same camera. Follow the ball for another second to see where it lands.

## Check your work

At frame 45, compare how far the marble has rolled. In the original, it is near the exit. In a test with the shifted ramp, it was still halfway along the groove. Its Z position changed from about 0 to 0.12 m. Small differences between runs are normal.

**If you get stuck.** If only the pins move, you are watching *Gate*. Select the solved clip. If the ball passes through the ramp, inspect the collision shape from the side.

**Try another take.** Try half the offset. Compare the ball’s position at frame 45 in all three runs. Which change keeps it closest to the groove?

[Academy](README.md) · [Preview the run](../motion/MarbleRun.mp4) · [Run physics](../../PHYSICS_RUN.md) · [Collisions](../../PHYSICS_CANVAS.md)
