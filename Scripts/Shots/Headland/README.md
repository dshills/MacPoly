# Saltwind

An eight-second, 24 fps Character Studio shot. The 40 mm camera arcs out from Iona's shoulder to a wide profile. The active Saltwind clip runs from frame 0 through 191. Frame 179 is the wide still.

## Edit the shot

Open Saltwind.macpoly and use the active camera and clip. The character rig and camera have native keys. The lights, embedded HDR sky, coastline, sea stacks, birds and cloth have separate resources. Open Iona.mpcharacter in Character Studio for the underlying character before the extra wind meshes and shot timing.

The wind is art-directed. The cape, cowl, long hair, grass, ocean and three birds carry eight point caches. Each has its own timing and playback switch. The cowl and cape sample the chest while the locks sample the head. Regenerate those caches after changing the performance or proportions to keep the roots attached. The raster movie approximates the Studio groom's strand shading.

## Rebuild locally

On Apple silicon with Xcode, pass an absolute path to the matching MacPoly Release products directory containing the Swift modules and static libraries. Rendering uses the installed MacPoly CLI and ffmpeg.

```sh
bash Scripts/Shots/Headland/build.sh "/path/to/DerivedData/Build/Products/Release"
bash Scripts/Shots/Headland/render.sh
```

The default work area is `.build/cliff`. Set `MACPOLY_SHOT_DIR` to a separate absolute directory for an alternate take. The build checks package readback, active clip and camera, timing, and every cache digest. It moves prior scene outputs into a review folder before writing. Render in short batches to keep GPU residency bounded. Each flight folder holds the 2880 × 1224 source frames and a silent 1920 × 816 H.264 movie.
