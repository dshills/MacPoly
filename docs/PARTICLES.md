# Particles

Any mesh object can give off particles: sparks, rain, dust, leaves. The settings belong to the object, in the project file. The particles themselves are solved when they are needed and never saved, so a project stays small and always shows the same thing.

## Where they are born

| Setting | Meaning |
| --- | --- |
| Origin | Faces, spread evenly by area; points; or the volume inside a closed mesh |
| Rate and burst | Particles per second, and particles at once at the start of the first frame |
| First and last frame | Up to 10,000 frames |

Births follow the surface as it is at that moment, after modifiers, rigs, shape keys and animation, also between frames. A mesh with an open edge cannot fill its volume, and MacPoly says which object to close.

One emitter keeps up to 100,000 particles alive, and a scene shows up to 250,000. When more are due, the emitter leaves the extra births out and a warning names it. Particles that end during a frame still count until the next one, so a steady stream at the limit stays slightly below it.

## How they look

A particle is a small ball with the emitter's first material, or one of up to 64 mesh objects that you choose, or one of the mesh objects in a collection. Each keeps its own materials. Size is measured across the longest side. The source objects can be hidden in renders. An empty collection shows balls.

Speed, life, size and turning each have a value and a variation from 0 to 1: a variation of 0.2 gives values up to 20% above or below. Each trait has its own random numbers, taken from the seed and the number of the particle. Changing the size therefore leaves every path as it was, and adding particles leaves the earlier ones alone.

Size, color and opacity can change over life, with up to 32 points each. Color multiplies the color of the material. Particles that fade use a see-through copy of their material while drawing. The document keeps the original.

## How they move

Particles fly out along the surface normal, within the spread, and keep a share of the motion of the surface if you want. Gravity is a share of the scene's gravity. Drag carries them along with the wind of the scene. Slow motion of the scene's physics slows particles as well.

They hit physics obstacles, rigid bodies and the floor of the scene:

- **Ignore** flies through everything.
- **Bounce** keeps a share of the speed. With no bounce and little friction, particles slide.
- **Stick** stays on what it hit and rides along with it.
- **Die** ends the particle.

The larger bounce of particle and body counts, and the friction of the two is combined as in rigid physics. For collisions a particle is a ball, half its longest side in radius. The path of that ball is followed without gaps, also against moving bodies, so fast particles do not pass thin walls.

## Playing and rendering

Every frame has one result, whether you play up to it, jump to it, render it alone or use more processor cores. Fractional frames, as motion blur uses them, are part of that.

While you work, particles are solved in the background. The canvas shows the nearest frame it has and catches up by itself. Renders, exports and the command line wait for the exact frame. Cancel does not wait for a large obstacle that is still being prepared.

Solved frames stay in memory, up to 512 MB for all emitters. Beyond that MacPoly keeps fewer frames and solves the rest again when needed.

## Exporting

| Format | Particles |
| --- | --- |
| USD | With an active clip, a point instancer with samples for every frame, up to 10,000 particles at once and 4,000,000 samples in a file. Above that, or for one chosen frame, placements |
| glTF, FBX, OBJ and other mesh formats | The chosen frame. The report names the motion that is lost |
| glTF and FBX with animation, Blender files | Left out, and named in the report |

An object used as a particle in USD can have one material. Split it by material first, or export one frame as GLB.

## Limits

- Particles do not push bodies or each other, and do not bounce on cloth.
- Obstacles keep the shape and scale they have at the first frame. They can move and turn.
- Particle settings have no keys of their own. Animate the emitter instead.
- The older particle presets are separate and look as they always did.

## For developers

- `ParticleEmitter` in PolyCore holds the settings, and `DocumentCommand.setParticles` changes them.
- `ParticleStore.shared.frame` in PolyEvaluation returns a frame. It either waits for the exact one or returns the nearest and posts `ParticleStore.didChange` later.
- `SceneEvaluator(particles:)` takes `.waits`, `.nearest` for the canvas, or `.hidden` for work that only needs meshes.
- `ParticleStepper` solves one frame from the last. A checkpoint in full precision every 24 frames lets a frame far along start close by.
