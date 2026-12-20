# Q19 · Extruding a bone

In the inspector choose a rig, open **Edit Rig, Poses & Weights…**, switch to **Edit**, and select a bone. Under **Extrude bone**, choose **Tail** to add an attached child. **Head** creates a sibling that inherits the source head’s attachment, or a new root if the source is a root.

Drag the preview tip in XY, XZ or YZ. Edit **Delta (m)** for precise offsets in armature rest coordinates. **Continue** copies the current bone’s direction and length. The new bone inherits roll from the parent frame, with optional extra twist around its local Y axis. Leave the name blank to auto-number. **Extrude** selects the result for the next edit. Each extrusion is a single undoable transaction.

A connected head follows the parent tail through rest edits and playback. **Disconnect** releases that head at its current rest offset before reparenting or translating it. Location channels on connected heads remain in the document and are inactive while attached. GLB and BVH export the fixed parent-local offset and omit inactive location keys. Keep the native package to retain editable connections.

## Automation

The MCP tool `rig_extrude_bone` accepts an armature and joint by name or UUID. For example, with an armature named Arm and a bone named Lower, use the following arguments.

```json
{"skeleton":"Arm","joint":"Lower","endpoint":"tail","delta":[0.15,0.32,-0.04],"name":"Wrist","rollDegrees":15}
```

The response includes the new joint UUID, parent UUID, connectivity, endpoints, local orientation and local length. The UI and tool both submit the revision-checked command from `DocumentSnapshot.extrudeBone`. Offsets must be finite and at least 1 cm long in both armature and parent coordinates. The new joint joins the source’s bone collections. Existing indices, inverse binds, weights, saved poses and clips stay in place. Paint weights or explicitly recompute the binding to let the new bone influence a mesh.

The package requires `connected-bones.v1` and reader 1.12.0 while any explicit connection exists. Readers validate referenced joints and exact rest offsets. Older rigs retain their independent offsets, including joints already coincident with a parent tail. An empty groom can coexist with attached bones at the same reader version.

## Independent reference and limits

The fixture uses Blender 5.3.1 build `6dba84d904e6` in factory state. Reproduce it with the same Blender executable on the search path.

```sh
blender --background --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/armature_extrude.py -- /tmp/macpoly-extrude.json
cmp /tmp/macpoly-extrude.json Fixtures/Parity/ArmatureExtrude/reference.json
```

Two runs produced identical bytes. The script performs Blender’s armature extrusion and translation on rolled, angled bones. The nine samples cover heads and tails, connected and offset children, a vertical root, a straight extension and a 35° roll adjustment. `BoneExtrusionTests` checks name, parent, connectivity, endpoints and orientation against the captured edit bones. The largest endpoint error measured was 0.000841 mm rounded up and the largest rotation error was 0.0000191° rounded up. The test limits are 0.01 mm and 0.001°.

Additional checks compare all existing joint world matrices and skinned cube hashes over 13 samples with both linear and dual-quaternion skinning. `BoneExtrusionExchangeTests` reads back 13 samples each from GLB and BVH, including the GLB terminal key, against a quarter-circle trajectory. `BoneExtrusionStorageTests` checks reopen, mixed features, missing declarations and disconnect. `BoneExtrusionToolTests` covers name and UUID targeting, duplicate rejection, undo and redo.

The comparison covers a single selected endpoint at a time on rigid rest frames. Multi-bone extrusion, simultaneous mirrored editing and scaled or reflected parent frames remain outside this comparison. These samples do not qualify all of Q19 or change the historical catalogue.

## Nocturne

[Editable scene](milestones/Nocturne.macpoly) · [Still](milestones/Nocturne.png) · [Animation](milestones/Nocturne.mp4)

Nocturne binds four wings to separate extrusions from a central pin. The 26,470-vertex skinned mesh includes raised gold ribs, polished inlays and pearl studs. Each forewing leads its hindwing. Reopening the rig and sampling all 73 poses including the terminal key produced zero measured displacement at all four hinge heads. The [geometry graph](PARITY_GEOMETRY_SOCKETS.md) scatters 330 stars with 0.235 m minimum spacing, retaining shared placements at depth zero. The closest pair measured 0.23501266 m.

The Release still used 48 tiles with zero retries. FFmpeg independently decoded all 72 frames of the three-second H.264 clip with 72 unique frame digests. The clip uses fewer samples than the still. The authoring probe requires the embedded display configuration from Transit.

```sh
bash Scripts/Parity/nocturne.sh "$out" Release
cli=.build/DerivedData/Build/Products/Release/macpoly
"$cli" render-tiles "$out/Nocturne.macpoly" --width 1440 --height 1080 --frame 0 --spp 192 --bounces 6 --tile-size 192 --output "$out/Nocturne.png"
"$cli" render "$out/Nocturne.macpoly" --clip Nocturne --range 0:71 --width 800 --height 600 --format mp4 --engine pathtracer --spp 64 --bounces 5 --output "$out/Nocturne.mp4"
```
