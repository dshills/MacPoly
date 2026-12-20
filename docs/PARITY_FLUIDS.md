# Fluid simulation and volume exchange

## Bake and resume

Run these commands from a clean output directory with the built CLI on PATH.

```sh
macpoly fluid tank --resolution 18 --frame 240 --output Tank
macpoly fluid Tank/settings.json --frame 180 --cache Tank/cache --output Earlier
macpoly fluid plume --frame 24 --output Smoke
python=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$python" Scripts/Parity/volume.py Smoke/fluid.mpvolume Smoke.vdb
"$python" Scripts/Parity/volume.py Smoke.vdb Reopened.mpvolume
macpoly fluid Reopened.mpvolume --output Reopened
```

Each run creates a new directory with a scene-linear premultiplied EXR, sparse grid JSON and metrics. Simulation runs include editable settings and default to a private cache inside the output. Use an explicit `--cache` directory to preserve work across interrupted CLI runs. A revised collider invalidates the first changed sample and its successors. The solver uses metres, seconds and a positive Y up axis. The JSON domain origin is its lower boundary. The exported grid origin is the first voxel center. Motion and port coordinates are fractions of the domain side.

A 24 fps frame uses adaptive substeps. Velocities live on positive cell faces. The solver transports velocity by backward tracing, applies viscosity, gravity or thermal buoyancy, then relaxes velocity divergence with fixed wall conditions. A bounded face flux transfers liquid between cells. The moving sphere distributes displaced volume across nearby unoccupied cells from the lowest layer upward, then across the domain if local space is exhausted. An overfilled domain stops the step. Liquid solver version 2 requires a fresh bake. Spray particles are visual tracers with no added mass. Gas density, relative fuel, temperature above ambient and flame use a simplified advection, cooling and burning model. The plume starts with a hot pulse. Raise its source rate for continuous injection. A positive outflow rate drains the scalar field.

The OpenVDB adapter reads and writes named, aligned, zero-background Float and Vec3S grids on a uniform axis-aligned lattice. It requires the separate Python OpenVDB module. Unsupported transforms, sparse data outside the declared domain and incompatible types fail explicitly. The interchange profile accepts up to 96³, the solver 8³ through 64³. The solver uses dense working storage. Export uses sparse active indices. The mesh is an isosurface of the sampled density. The orthographic preview integrates emission and extinction for compositing. It omits multiple scattering and refraction.

## Q26 verification

```sh
"$python" Scripts/Parity/fluid.py --out .build/parity/fluid-q26 --products .build/DerivedData/Build/Products/Release
```

The probe advances 240 frames at each resolution, then compares the complete baked and reopened states and rendered pixels. It checks extracted mesh bounds to one voxel, inspects EXR opacity, reimports all five OpenVDB grids, and opens the files in Blender to verify component counts and world transforms.

A clean Release build with the version 2 liquid solver on an M4 Pro gave these results. Times are seconds, cache sizes are payload bytes, and peak resident bytes are cumulative process high-water marks. These observations are local and exclude a paired Blender performance comparison.

| Domain | Solve | Bake | Peak resident bytes | Cache bytes | Peak divergence per second |
| --- | ---: | ---: | ---: | ---: | ---: |
| Tank 12³ | 0.041 | 0.230 | 22,085,632 | 15,939,201 | 0.01087 |
| Plume 12³ | 0.073 | 0.251 | 23,248,896 | 15,718,817 | 0.000116 |
| Tank 18³ | 0.239 | 0.813 | 33,783,808 | 53,096,144 | 0.26244 |
| Plume 18³ | 0.267 | 0.569 | 43,548,672 | 52,644,304 | 0.003243 |

Maximum relative liquid mass drift was 9.01 × 10⁻⁹ at 12³ and 2.99 × 10⁻⁹ at 18³. The smoke centroid rose from 0.250 to 1.714 m and from 0.286 to 1.727 m respectively. Blender 5.3.0 found a maximum absolute matrix error of 2.65 × 10⁻⁸. The two final tank previews show the liquid occupying the lower part of the domain with a diffuse interface. The plume reaches the lid and spreads horizontally. Low resolution smooths fine structure. Liquid volume comparisons use the transported fraction field. Mesh volumes depend on the surface threshold and resolution.
