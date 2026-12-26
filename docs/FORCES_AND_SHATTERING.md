# Forces and Shattering

Force fields blow, turn, pull and stir everything that physics moves. Shattering breaks a closed object into pieces that fall as rigid bodies, and can hold them together until something hits them.

Lengths are in meters, masses in kilograms and forces in newtons.

## Force fields

A force field belongs to an empty object. Its place and its turn aim the force. Its scale does not count.

| Kind | What it does | Strength |
|---|---|---|
| Wind | Air that blows along the object's -Z axis | Meters per second |
| Vortex | Air that turns about the object's Y axis, counterclockwise from above | Meters per second |
| Attraction | A pull toward the object. A negative strength pushes away. | Meters per second squared |
| Turbulence | Air that swirls irregularly and changes over time | Meters per second |

`radius` is where a force ends. Without one it reaches everywhere. `falloff` says how it fades on the way there: 0 is even, 1 fades in a straight line, and higher numbers keep it near the object. Particles, rigid bodies, cloth and soft bodies each have a switch.

Fields can have keys, constraints and parents. A field that rides on a body that physics moves pulls from where that body is.

### How bodies feel them

- Attraction gives everything the same acceleration, light or heavy.
- Moving air takes a body along through drag. A large light body follows it quickly, a small heavy one hardly at all, and none gets faster than the air. The size that counts is about that of the body's shadow. Air that a field moves pushes on the middle of a body and does not turn it.
- Cloth and soft bodies feel the air on each face, scaled by the fabric's air drag, and attraction at each point.
- The wind of the physics scene works as before: rigid bodies feel it only through their damping.
- A resting body wakes when the force on it changes.
- A body that starts asleep waits until something touches it or a force is strong enough to move it. The pieces of a shattered object are judged together, because their bonds hold them together. So a blast throws them, and a light breeze leaves them standing.

A force is strong enough when one of these is true:

- **It pushes harder than friction holds**, with at least 0.06 m/s² to spare. With a friction of 0.5 on Earth that is about 5 m/s². Something slower would fall asleep again at once: bodies rest when they stay below 0.03 m/s for half a second.
- **It tips the object over**, with the same to spare. Tall, narrow objects fall before they slide.
- **It lifts the object.**
- **It tears a bond**, for example when a blast reaches only one corner of a wall.

What a sleeping body stands on counts as just as rough as the body itself. An object that starts asleep in mid air follows the same rules.

Fields act in a run from the first physics frame. Particles are described on their own page.

## Shattering

A closed mesh of up to 200,000 triangles becomes 2 to 500 pieces. The original is hidden, its physics is turned off, and one undo brings it back.

| Setting | Meaning |
|---|---|
| Pieces | How many. Loose parts of one piece become pieces of their own, so there may be a few more. |
| Seed | Another number breaks the object along other lines. |
| Focus | A point where the pieces are smaller, and how much smaller |
| Inside material | For the broken faces. Without one, a new rough material takes the color of the outside. |
| Hold | Whether the pieces stay together until something hits them or a strong force breaks them apart |
| Strength | The pull that a broken face withstands, in newtons per square meter. 100,000 unless you change it, or more when the object needs more to stand. |

The object breaks as it looks at the first physics frame, with its modifiers, shape keys and sculpting. The pieces have no modifiers, keys or parent. The outside keeps its materials, maps, vertex colors and shading, so nothing shows until the pieces part. The broken faces are flat and mapped in meters.

The pieces share one mass, by volume. You can type it under Mass, before or after breaking. Otherwise it is the mass of the original. An object without physics, or with the usual 1 kg that Falls gives to everything, is weighed by its size instead: 2,400 kg per cubic meter, about like stone, from 0.05 kg to 100,000 kg. So a mass of exactly 1 kg has to be typed under Mass if you mean it.

### How many pieces

A ball of 4,000 triangles that drops 2 meters and breaks, over 120 frames, in an optimized build on an M-series Mac that was also busy with other work:

| Pieces | Cutting | Physics when it breaks | Physics when it holds |
|---|---|---|---|
| 50 | 0.1 s | 0.6 s | 0.2 s |
| 200 | 0.1 s | 3.8 s | 0.4 s |
| 500 | 0.2 s | 11 s | 1.4 s |

### What is refused

| Message | What to do |
|---|---|
| Only a closed mesh can shatter | Use Auto-Repair Mesh, or give a sheet a thickness with Solidify |
| Inside out | Recalculate Normals Outward |
| More than 200,000 triangles | Decimate |
| Passes through itself | Remesh |

Separate closed shells that overlap are fine. Only a shell that crosses its own surface can be refused, and only where a cut runs through the crossing.

### Holding together

Pieces that share a broken face are bonded. An object that was going to move, because its physics is on, still does: it falls as one solid and breaks when it lands hard enough. Anything else stays where it is, even in the air, until something touches one of its pieces. That goes for objects without physics, for obstacles, and for those set to wait for a touch.

A bond breaks when the force on it is above strength × size factor × shared area. The size factor is set when the object breaks: 6 × (mass / mass of the same volume of stone) × cube root of the volume in cubic meters. A brick has about 1 and a block of a cubic meter 6. With it, one strength feels the same on a cup and on a statue, and a heavier object pushes harder but does not break sooner. Setting the mass of the pieces later changes the factor along. The rules for the force:

- A pull and a sideways force count in full.
- Pressure counts as a tenth, because brittle things are far stronger that way. Otherwise a tall column would crumble under its own weight.
- Twisting and bending alone do not count, so a long overhang can hold better than it would in life.

**Standing on its own.** If you leave Strength at its automatic setting, MacPoly tests the pieces on a flat floor, then checks how they land from gaps of 0.1 mm and 1 mm. The test starts at 100,000 N/m² and can raise the strength to help the object stand. MacPoly keeps any strength you enter, even if you choose 100,000 yourself.

If the pieces separate during the test, choose **Make It Firm Enough** to apply a tested strength. The `object_shatter` tool and `shatter.break` command report a `warning` when the pieces separate and include `neededStrength` when the test finds a suitable value.

The test uses the object alone on level ground. A moving floor, support along just one edge or weight on top can still break it. If an object cracks when you start the simulation, check the gap above the floor. Even a few millimeters can matter.

| Strength | Holds like |
|---|---|
| 0 | Nothing. The first touch lets every piece go. |
| 10,000 | Dry sand. It breaks at a light bump, such as a drop of 5 centimeters. |
| 100,000 | It stays whole when it is set down gently, and breaks when it drops from its own height, or from a meter if it is smaller. |
| 1,000,000 | Weak mortar. It takes a much harder hit. |
| 100,000,000 | It hardly breaks at all |

The hulls that pieces collide with can reach into each other when the pieces are curved or hollow. Such pairs ignore each other until they are clear, so breaking never throws them apart.

## For developers

`pg_mesh_shatter` in `Sources/PolyGeometry/src/pg_shatter.cpp` cuts the mesh into Voronoi cells. Each cell starts from the whole mesh and loses what lies beyond one plane after another, nearest first. A point has one side for each plane, shared by all faces around it, so the border that a plane leaves is always made of closed loops and filling them closes the piece again. When a plane runs through an existing point, the cell is cut again with its planes moved by about a ten-millionth of the size. Every piece is checked to be closed, and all volumes must sum to that of the original within 0.01 %. The bisect operation is not used, because it can leave open edges.

The work happens on a background queue. The calling thread only asks whether to go on, so cancelling does not wait for a long step.

`ShatterGroup.before` keeps the physics settings the original had, or that it had none, so that it can be put back together. It also names the material that was made for the broken faces, which goes with the pieces unless something else uses it. `DocumentCommand.shatter` fills it in. Pieces that do not hold together have no group, so nothing is kept for them. `original` and `before` are cleared when the original is deleted. The pieces still hold, but they cannot be put back together.

`Shatter.result` prepares everything `DocumentCommand.shatter` needs. Cuts are made in world space, so areas and volumes are in meters whatever the scale of the object.

`EffectSettings.swift` reads the settings of particles, forces and shattering by name. The agent tools and the script commands in `AutomationEffects.swift` both use it.

`ForceSampler` tells the air speed and the push at a point. `RigidWorld.feel` takes them for each body before a step, and `ClothBody.step` takes them as a closure.

`RigidJoint.bond` marks a fixed joint as a bond. Pieces that unbroken bonds connect are solved as one rigid body, in `RigidLumps.swift`. Solving hundreds of bonds as joints instead made a lump spring back like rubber when it landed. After each step, the lump is treated as a network of springs, each as stiff as the shared area is large, and conjugate gradients find what each bond passed on. In a standing column, the bonds across a level carry the weight above it to within 0.1 %, whatever the step rate. The most loaded bond gets about 1.3 to 5 times the average. Bonds that got more than they can take break, and the step is solved again without them, up to four times. A blow can also reach pieces that still sleep at the very end of a step. They wake, and the step is solved again so that they get it. A lump with a held piece, or one that hangs on another joint, still solves its bonds as joints. It gives way a little under a hard blow.

Bodies are sorted by their identifiers, which are random, so two shattered copies of one object break slightly differently. The same project always gives the same result.

A run without fields and bonds takes the same path as before, and gives the same digest and the same result bit for bit. Fields and bonds go into the digest only when something in the run feels them. Timeline markers are left out of it.

### Smoke does not feel forces yet

The solver could take them. `accelerate` in `pg_gas.cpp` already adds an acceleration for each cell (`work`) and pulls the gas of an emitter toward a speed (`push`). Those are the two things `ForceSampler` answers for a point: a push and an air speed. What it would take:

- The cell centers in world space, and the answers turned back into the axes of the box. Asking `ForceSampler` for every cell in every step may be too slow. A coarser grid with values between its points would do, because fields are smooth, except for turbulence with small swirls.
- The places of the forces for each frame, and the forces in the digest of a bake. Otherwise an old bake would look current.
- The added speed in the choice of steps for each frame, as `VolumeSolver.swift` does for rising and turbulence.
- A new target beside particles, solids, cloth and soft bodies. Older versions do not know it, so projects that use it need a higher minimum version. Smoke should start switched off in projects that have forces already, so that their bakes stay as they are.
