# Bring in scenes from other programs

Bring in a character with its animation, a prop with its textures, or a whole set.

1. Choose **File → Import…**, drop files on the window, or search for “Import” in command search.
2. Choose one or more files. You see a picture of each, which moves when the file is animated, and two short lists: what comes in, and what changes or stays behind.
3. If the lists mention missing pictures or layers, choose their folder with **Choose the Folder…**. MacPoly reads linked files from that folder only.
4. Choose **This scene** or **A new window**, then press the button at the bottom right.

Several files join your scene in one step that you can undo. If your scene had no animation yet, the new one starts to play. Nothing changes if you cancel or if a file cannot be read. Your settings are remembered for next time.

The window opens FBX, USD, Alembic, glTF, OBJ, STL and PLY files. SVG drawings, volumes and splats open in **Exchange Profiles**.

## Options

| Option | What it is for |
| --- | --- |
| Leave out bones, shape keys and all motion | You want only the shapes. |
| Linked files | Pictures and layers in separate files. |
| Alembic: one unit is | Alembic files do not say how large they are. Change this if the size looks wrong. |
| OBJ: one unit is, up is, flip pictures | OBJ files do not say these things either. |
| glTF: frames a second | glTF counts in seconds. **As in the file** uses the rate that MacPoly noted in its own exports. In other files it finds the rate that fits the keys. If several fit, your open project's rate comes first, then 30, 24 and 60. |

If a USD file has parts in several versions, such as a car in three colors, a menu for each appears below the first list.

## FBX

MacPoly reads binary FBX, versions 7.3 to 7.7. Most programs from 2013 on write these. If a file is text or older, save it again as binary FBX 2013 or later.

| Comes in | Notes |
| --- | --- |
| Hierarchy and placement | Pivots, rotation orders, units and axis settings are applied. |
| Meshes | Normals, every UV map and vertex colors. |
| Materials | Base color, normal and glow images, stored in the file or in the folder you choose. PNG or JPEG. |
| Skeletons | Each vertex keeps up to eight bones. When it had more, the eight strongest stay and the import says so. |
| Shape keys | Names, order and strength. A key that goes below 0 or above 100 percent gets a wider range. |
| Cameras and lights | Sensor, squeeze, shift, lens and focus of cameras, also when they move. Clipping and brightness. FBX has no f-stop, so blur starts at f/2.8. |
| Animation | Each take becomes a clip. Its layers are blended. |

Untrimmed NURBS surfaces stay editable, see [Smooth surfaces](SMOOTH_SURFACES.md). Curves, trimmed surfaces and constraints are left out. Lower detail levels and collision meshes are recognized by name and skipped.

## USD

MacPoly reads USDZ, USDC, USDA and USD files, in text or binary form: meshes, normals, texture maps, preview materials with their images, cameras and lights. Copies share one mesh. It also brings in:

- moving objects, skeletons with skin weights, blend shapes and moving points
- the built-in shapes Sphere, Cube, Cylinder, Cone, Capsule and Plane
- curves, and smoothing settings as a Subdivision Surface modifier
- the version you choose of each variant

Steps between blend shapes, animated visibility and scaled bones are left out and named.

Binary files and files with several layers are read with `/usr/bin/usdcat`, which is part of macOS. If it is missing, update or reinstall macOS, or save the file as USD text (`.usda`) without other layers.

## Alembic

MacPoly reads and writes Alembic files of the Ogawa kind, which programs have written since 2013: moving objects, meshes with moving points, smoothed surfaces, curves and cameras. Moving points play straight from disk, so a long file does not fill the memory.

A mesh whose faces change during the animation keeps its first shape. Hair with more than 64 strands, particles, NURBS surfaces and lights are left out and named.

To write one, choose **File → Exchange Profiles…** and then Alembic. It holds every frame of the active clip.

## Recorded motion

Select a shape and open **Recorded Motion** in the inspector.

- **Record Motion** stores where every point goes, so the shape plays without its bones or physics.
- **Play a File…** plays a PC2 or MDD file on the shape it was made from. Both must have the same points in the same order.
- **Save as File…** writes the motion to a PC2 or MDD file.

Speed, start and repeating can be changed afterwards. Turn the switch off to let bones and shape keys move the shape again. Modifiers still run on top.

## Command line and automation

```sh
macpoly exchange import Hero.fbx --output Hero.macpoly --root Textures
macpoly exchange import Hero.fbx --output Hero.macpoly --static
macpoly exchange import Car.usdz --output Car.macpoly --choose "/Car{color}=red"
macpoly exchange import Flag.abc --output Flag.macpoly --unit centimeters
macpoly exchange motion-save Hero.macpoly --object Body --output Body.pc2
macpoly exchange motion-open Hero.macpoly --object Body --motion Body.pc2 --output Playing.macpoly
```

Agents use the MCP tools `import_scene`, which can look at files before it adds them, and `motion_cache`. `import_fbx` and `import_usdz` still work as before.

## Limits

An FBX file can be up to 512 MB. A USD scene can be up to 512 MB with everything it links to, counted as text, which is often several times the size of the binary file. Either can have up to 100,000 objects. Images can be up to 8,192 pixels wide. Recorded motion can be 1 GB and 10,000 frames for each shape.

## Characters in USD

A USD file holds the skeleton, the skin weights, the motion of the bones and the shape keys of a character, once per frame. Everything is in meters with Y up. Faces without an armature move as well. Without a clip, the character keeps its bones and stands in the pose that the app shows. If you export one frame, you get plain geometry.

If a skeleton cannot carry a character, for example because a modifier makes points that follow no bone, the file gets its finished shape for each frame instead. It moves correctly, but without its skeleton. If that is too large for the file (12 million points over all frames), the object is left out. The export check names the object, the reason and what to do in every case.

A character with a Subdivide modifier at the end of its stack keeps its bones. The file holds the coarse mesh, and the program that opens it smooths the mesh by the same rules (Catmull-Clark). Some programs show only the coarse mesh. The finished shape for each frame is written instead if edges have a part crease, because USD softens those with each level.

How USD and glTF differ:

| | USD | GLB and glTF |
| --- | --- | --- |
| Clips | One | All |
| No clip | Bones, in the pose that the app shows | Bones, in their rest pose |
| Subdivide at the end of the stack | Coarse mesh with bones, smoothed on opening | Export stops |
| Other points that follow no bone | Finished shape for each frame | Export stops |
| Skinning that keeps volume (dual quaternion) | Kept, if the other program supports it | Becomes linear |
| Sizes of bones | Half precision | Single precision |

Half precision matters only while bones change their size: a point far from the root can then be off by up to about a millimeter per meter.

## How it is checked

Files from another program come back with matching vertex positions, for FBX, USD and Alembic, also at several frames of skinned, animated and deforming meshes. Files written by MacPoly come back with the same names, hierarchy, materials, skeletons and clips. Every USDZ in `Examples` is compared with the mesh count and size that the USD library reports. The scripts are `fbx_blender.py`, `usd_blender.py` and `alembic_blender.py` in `Scripts/Parity`.
