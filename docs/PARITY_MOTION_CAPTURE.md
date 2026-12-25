# Motion capture · BioVision Hierarchy

The File menu's **Motion Capture (BVH)…** sheet imports a take into the current document or exports joint samples from an existing armature and clip. This dedicated [Q30](../specs/BLENDER_PARITY_ACCEPTANCE.md) profile uses native Swift and the existing skeleton, animation and package APIs. Blender is needed only for the independent test.

## Bring in a take

1. Choose **Import a take**. Set the file's up axis, units and position channel convention. The format lacks standard metadata for these choices. The initial settings suit a Y-up, centimetre capture with absolute local positions.
2. Choose a local `.bvh`. Review the joint count, frame count, clock and any endpoint or timing changes before choosing **Add to Document**.
3. The new armature and active clip arrive together at frame 1. Scrub the take and edit it using the rig and timeline tools. Existing armatures and skins stay unchanged. Undo removes the entire import. Save the native package to retain editable keys and bindings.

Both spaces are right handed with +X fixed. A Y-up file has −Z forward. A Z-up file has +Y forward and maps to native (x, z, −y). Supported lengths are metres, centimetres, millimetres and inches.

**Absolute local (Blender)** uses each animated position directly in its parent's frame. **Relative to OFFSET** adds the rest offset to the position channels. A joint with only rotation channels keeps its offset in both modes. Using the wrong convention can double a bone offset or displace the entire capture.

The reader maps the rotation channels in their declared intrinsic order. Native rest axes point local +Y along the first child, or the terminal End Site for a leaf. Every sampled translation and rotation is transformed into that rest basis. The inverse transformation is applied on export. The native minimum display length is 1 cm. Shorter End Sites are disclosed in the review. Keys preserve sampled orientations, including identical adjacent samples. Quaternion interpolation between samples cannot recover revolutions between two captures.

## Export a take

Choose **Export joint motion**, select an armature and clip and choose **Review Take**. Save the approved result as a BVH file. In Blender, match the sample rate, start at frame 1 and import as an armature with native Euler order. Use −Z forward, Y up and scale 0.01 for the centimetre profile. Use Y forward, Z up and scale 1 for the metre profile. Blender's own export from this setup has Z up, metre units and absolute local position channels.

The writer samples the inclusive frame range through any terminal key, starting at sample one. A 2–4 clip with a terminal key at 5 exports four samples. Sparse curves are evaluated at each frame. Euler output uses intrinsic Z, Y, X order with branch unwrapping. A take transfers the joint hierarchy and sampled motion. Preserve the native file for animation curves and tangents, skin, joint roll, named pose libraries, custom rig controls and scene context.

The profile rejects unsupported data before publication. This includes duplicate targets, missing joints, empty tracks, keys outside the take, subframe keys, mixed scene or other-armature tracks, scale, IK, joint constraints, layered channels, action markers and property curves on the selected clip. The writer also rejects documents with drivers. Prepare an isolated baked joint clip if necessary. The file API refuses replacement unless requested. The editor uses the system save panel for destination selection.

## Bounds and limitations

- One root, up to 256 joints, 128 levels, 32 MiB of UTF-8, 100,000 frames and 500,000 joint/frame pairs. Joint names are unique tokens of at most 63 UTF-8 bytes.
- Each joint has three distinct rotation axes and optionally three preceding position axes. Each frame occupies one row. Incomplete and extra fields, duplicate axes, nonfinite values and absolute numeric magnitudes above 10⁹ are rejected. Every leaf needs a terminal End Site.
- Sample rates are 1–120 fps. The reader derives a rational rate from the declared decimal frame period. It reports adjustments exceeding 10⁻¹² s and rejects errors exceeding 0.5 µs per frame. A declared period of 0.033333 s is a rate of 1,000,000/33,333 fps.
- BVH does not transfer rig authoring semantics, skin weights or meshes. This profile adds the take with an armature of its own. **Bring a Move** plays it on a figure you already have, see below. It does not establish interoperability with every capture vendor.

## Independent verification

The [observation record](milestones/P16-MotionCapture.json) covers a generated four-joint branching rig at 25 fps. The 17 samples include nonzero rest offsets, translating root and child channels, different Euler orders, two off-axis End Sites and a heading crossing 180°. Each route checks all 68 joint heads, 34 terminal endpoints, 204 transformed basis axes, hierarchy and sample counts against a separate Python matrix calculation. The Swift probe commits the import, undoes and redoes it, saves and reopens the package and measures the evaluated skeleton. The Blender probe reads the original plus both native exports. It writes its own BVH for a reverse native import.

Blender 5.3.0 build `02f0899d78e3` and 5.3.1 build `6dba84d904e6` gave the same results. The largest endpoint error was 0.0313 mm and the largest basis-axis error was 0.00265°, inside the 0.1 mm and 0.01° checks. The largest head or endpoint error on the reverse Blender-to-MacPoly route was 0.00543 mm. The record comes from the integrated Release libraries. The Debug build returned the same measurements. It does not cover interactive sheet operation or performance.

Use matching Release products and a fresh output directory. Both Blender builds run in background mode with factory settings and automatic script execution disabled.

```sh
python3 Scripts/Parity/mocap.py \
  --products .build/DerivedData/Build/Products/Release \
  --blender /Applications/Blender.app/Contents/MacOS/Blender \
  --stable-blender .build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender \
  --output .build/parity/mocap-check
```

## Package compatibility

The test identified a signed-zero mismatch in inverse bind matrices. A computed −0 could serialize as `-0`, then decode as positive zero. The joint and clip still compared equal, but the encoded skeleton used by the semantic hash differed after reopening. Joint encoding now canonicalizes both signs to `0` in the existing matrix array. The schema, required features and nonzero values are unchanged. Existing packages remain readable. A digest previously computed from a negative-zero encoding can change once, so a linked-library hash or cache derived from that representation may need to be refreshed. Existing positive-zero encodings keep their representation.

## Bring a move to another figure

**File › Bring a Move…** plays a move on a figure with other proportions, bone names or rest pose. The Moves panel of a rig and the motion capture sheet open it too.

1. Choose the move. It can belong to another figure of the project or come from a BVH, FBX, GLB or USD file. For BVH, the up axis, the unit and the position convention are found from the figure itself.
2. Choose the figure. Both play side by side at once. The line below says how many bones found their match.
3. If a limb moves wrongly, open **Check Bones** and choose another bone. Pointing at a row lights up both.
4. **Bring Move** adds one new clip in one undo step.

Standing feet stay at their spot, two hands on one weapon keep their hold, and hands and head keep their direction. **Suits the Legs** gives short legs quicker steps and long ones slower. **As Recorded** keeps every moment at its time. The line above the name gives the speed at which a game has to move the figure.

Agents use `move_transfer`, scripts use `motion.transfer` (clips of the project only). Files that hold bones but no person, such as an animal, are matched by name as far as the names agree.

### Copy a move from a video

This part is new and marked **Try It**. Drop an MP4, MOV or M4V of up to 60 seconds on the panel, or choose **Copy from a Video…** in its menu.

- It works with one person, the whole body in view and a camera that stands still. Light clothes on a light wall, or an arm behind the body, are hard to see.
- The body is found with what macOS brings. The video is read on this Mac and sent nowhere. Neither the video nor its pictures are saved in the project.
- The joints that were found lie over the picture. The strip below shows the whole video, with a line where the person was found. Drag its ends to choose the move.
- When somebody else walks past, the move stays with the person who is seen longest and largest. A person who is away for up to half a second is bridged. After a longer time away, the longest part is chosen, and the strip shows the gap.
- Somebody far away is cut out and looked at larger. In tests with our own figures, a person who fills a tenth of the picture's height could still be followed. Below that MacPoly asks to step closer.
- Videos from a phone can be upright or turned. Of 60 pictures a second every second one is read, which is enough for a move and takes half the time.
- One camera does not see depth, so it is estimated. Limbs that point at the camera are the least exact, and fingers, toes and the face are not seen at all. In 36 test videos of two of our own characters the bones were 15° off on average, and 28° in the worst tenth. A jump on the spot landed at most 17 cm away from where it left. With **On the Spot**, uneven steps slide a little, since a game moves the figure evenly. No video of a real person has been measured yet.

Agents give `move_transfer` the video as `path`, and `startFrame` and `endFrame` choose a part. Scripts in the sandbox cannot, because it reads a file.
