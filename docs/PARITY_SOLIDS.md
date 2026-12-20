# Solid simulation

The simulation bake panel works in metres and seconds. Choose a fixed rate, substeps per frame, projection iterations, time scale, cache quota, and a target frame. Frame zero is the authored initial state. Apply a validated baked frame as a single undoable edit. The existing rigid-body command also creates a complete translation and rotation clip. The cloth command still returns the deformed mesh, now retaining source topology and attribute layers.

## Solver scope

- Rigid bodies use a sweep over world bounds and oriented-box separating axes, sphere tests and an optional ground plane. Material restitution, Coulomb friction and a body-space inertia tensor drive contact response. The solver uses one representative contact per pair. Rotation and velocity are integrated in fixed steps. Fast, thin shapes may require smaller steps. Joint options are a fixed-distance tether, a two-body distance or a zero-length point constraint on body centres.
- Cloth uses edge and diagonal constraints with a pinned strip or explicit vertex IDs. Point self-contact uses a spatial hash. Increase substeps and mesh resolution for tight folds. This model does not resolve every continuous edge-edge or point-triangle crossing.
- Soft bodies add a global signed volume constraint on closed, consistently wound meshes. A matching pair of oppositely oriented edges is required along the entire surface.
- Particle mode emits one point per vertex with seeded starting velocity, interparticle contact and optional radial or vortex acceleration. Applying a frame adds visible octahedra for up to 100,000 particles.
- Groom dynamics anchor each root, constrain neighbouring strand segments and transfer solved world positions back into the stable emitter tangent frames. Authored child counts, clump settings, guide IDs, radii and densities survive the bake.
- Simulate unparented meshes. Deformable modes use one active mesh and other visible meshes as rigid obstacles. Keyed colliders interpolate their translation from the previous boundary to the keyed frame. A static track holds between keys. Rotating or deforming animated colliders and mesh-accurate collision surfaces remain outside this model.

## Verification

`SolidSolverTests` covers analytic free fall, pendulum distance, ground settling, separating axes, sphere contact, sliding-to-rolling response, collision groups, pinned cloth, point self-contact, soft-body volume, deterministic particle ejection, guide transfer and invalid checkpoints. The 240-frame test bakes a supported box, edits its support at frame 120, verifies the prefix, resumes from frame 119, and compares the final state to a new direct solve and a reopened cache. It prints elapsed time and disk bytes for both bakes. The original drop and cloth regression remains part of the evaluation suite.
