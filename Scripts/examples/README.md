# Example scenes

The scripts here build the detailed versions of the scenes in `Examples`. They need Python 3.10 or later and macOS's own USD tools.

```sh
python3 Scripts/examples/build.py KyotoAutumnTemple           # draft picture in .build/examples
python3 Scripts/examples/build.py --look 8,2,8,0,2,0,35 Name   # draft from another place
python3 Scripts/examples/build.py --check KyotoAutumnTemple   # save and export only, to find problems that drafts miss
python3 Scripts/examples/build.py --final KyotoAutumnTemple   # replace Examples/Name.{macpoly,usdz,png}
```

Set `MACPOLY_BIN` to use a different `macpoly` tool. The default is the one inside `/Applications/MacPoly.app`.

- `kit.py` makes geometry: trees with leaves, rock, mountains, stonework, roofs, columns, ropes and turned or bevelled solids.
- `core.py` runs the scene in MacPoly, takes the picture and checks the package.
- `scenes/<Name>.py` has one `build(scene)` for each example. `scene.base()` replays the first version from `Scripts/generate_examples.py`, or opens it from git when no script made it. The rest of the file replaces and adds parts.

`Windmill`, `StarterProp` and `Tower.obj` are test fixtures and are made by `WindmillBuilder.swift` instead.

The USDZ files hold a binary USD layer, which is about six times smaller than text. Quick Look, Blender and other USD apps read it.
Repeated objects share one mesh through `scene.instance()`, which keeps a package small.
