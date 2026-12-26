# Simulate contact and cloth

Start with one moving object and one obstacle. A short test makes it easier to tell whether a problem comes from the starting pose, collision shape or timing.

## Make the first drop

![Two solids in Animate with the physics section open on the right](../shots/physics-animate.webp)

Add a cube above a larger, flat box. Leave a gap. In **Object → Physics**, choose **Falls** for the cube and **Obstacle** for the box. Click **Simulate** and inspect the first contact in **Animate**. The default floor is at height zero.

The source clip supplies the keys and frame rate. MacPoly records the result in a clip. If you change the box, choose **Update** and inspect the result again. Save a copy before rerunning if you want to retain both simulations.

## Diagnose a floating prop

Select the prop and compare the colored collision outline with the mesh. A hull closes over a deep opening. Use the actual surface of a static obstacle for a bowl or chute. A sphere suits a marble. To keep a rigid part moving along a keyed path, use it as an obstacle.

For cloth, start with a divided sheet above a simple solid. Choose **Cloth** and pin an edge for a curtain. Use a closed mesh for **Soft**. Check for an intersection at the first frame before raising simulation quality.

## Add small moving details

Under **Particles**, choose an emitting mesh. Use a burst for an impact and a steady rate for rain. A short lifetime clears particles quickly. For visible smoke or fog, use **Add** and adjust the volume. Check the light through the effect in a short Realistic render.

[Illustrated reference](README.md) · [Physics controls](../../PHYSICS_CONTROLS.md) · [Collision shapes](../../COLLISION_SHAPES.md) · [Cloth](../../CLOTH.md) · [Particles](../../PARTICLES.md) · [Volumes](../../VOLUMES.md)
