# Open FBX and USD files

Bring in a character with its animation, a prop with its textures, or a whole USD scene.

1. Choose **File → Import FBX…** or **File → Import USD / USDZ…**.
2. Choose the file. The sheet reads it and lists what comes in and what changes.
3. If images or layers are separate files, choose their folder under **Linked files**. MacPoly reads linked files from that folder only.
4. Open the scene in a new window, or turn on **Add to the scene that is open**. Adding is one undo step.

Nothing in your scene changes if the file cannot be read or you cancel.

## FBX

MacPoly reads binary FBX, versions 7.3 to 7.7. Most programs from 2013 on write these. If a file is text or older, save it again as binary FBX 2013 or later.

| Comes in | Notes |
| --- | --- |
| Hierarchy and placement | Pivots, rotation orders, units and axis settings are applied. |
| Meshes | Normals, every UV map and vertex colors. |
| Materials | Base color, normal and glow images, stored in the file or in the folder you choose. PNG or JPEG. |
| Skeletons | Each vertex keeps its four strongest bones. |
| Shape keys | Strength from 0 to 100 percent. |
| Animation | Each take becomes a clip. |

Turn on **Leave out skeletons, shape keys and animation** for the plain shapes.

Cameras and lights come in as empty objects. Untrimmed NURBS surfaces stay editable, see [Smooth surfaces](SMOOTH_SURFACES.md). Curves, trimmed surfaces and constraints are left out. Where a take blends several animation layers, the first layer that moves each value is read. Lower detail levels and collision meshes are recognized by name and skipped.

## USD

MacPoly reads USDZ, USDC, USDA and USD files, in text or binary form. The scene comes in as it stands at the start: meshes, normals, texture maps, preview materials with their images, cameras and lights. Copies share one mesh.

Motion, skeletons, shape keys, subdivision and built-in USD shapes such as Sphere are left out. Selected variants come in, other variants do not.

Binary files and files with several layers are read with `/usr/bin/usdcat`, which is part of macOS. If it is missing, update or reinstall macOS, or save the file as USD text (`.usda`) without other layers.

## Command line and automation

```sh
macpoly exchange import Hero.fbx --output Hero.macpoly --root Textures
macpoly exchange import Hero.fbx --output Hero.macpoly --static
macpoly exchange import Set.usdz --output Set.macpoly
```

The MCP tools are `import_fbx`, which adds to the scene, and `import_usdz`, which replaces it unless `replaceScene` is false. Both return the list of what was left out.

## Limits

An FBX file can be up to 512 MB. A USD scene can be up to 512 MB with everything it links to, counted as text, which is often several times the size of the binary file. Either can have up to 100,000 objects. Images can be up to 8,192 pixels wide.

## How it is checked

Files written by Blender 5.3 come back with matching vertex positions, also at several frames of a skinned and animated rig. FBX files written by MacPoly come back with the same names, hierarchy, materials, skeletons and clips. Every USDZ in `Examples` is compared with the mesh count and size that the USD library in Blender reports. The scripts are `Scripts/Parity/fbx_blender.py` and `Scripts/Parity/usd_blender.py`.
