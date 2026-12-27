# Studio portrait motion review

Use an isolated checkout with Debug PolyStorage and PolyEvaluation built. Point
`MACPOLY_DERIVED_DATA` to its DerivedData directory if it differs from
`.build/DerivedData`. Run from the repository root.

```sh
bash Scripts/StudioPortrait/replay.sh Scripts/StudioPortrait/Theo.mpcharacter
```

The review reopens a copy of the recipe and calls Character Studio's animated
preview. Use a natural character with a shirt, body motion helpers and an
active motion. The supplied Jump includes keyed gaze, a left wink and a raised
arm. Compare the eyes at frame 21 and the fitted shirt across takeoff and
landing. All frames are native software captures. If ffmpeg is available the
script also makes a silent H.264 movie with a plain background at the clip rate.

For a matched review, build Debug PolyExchange and PolyMetal in the same
private products directory. Pass a second argument to the command above.

* `--portrait` renders the same software movie with the portrait materials.
  The software renderer cannot reproduce all of the skin and coat lighting in Metal.
* `--paired` places the full performance beside a head-tracked close-up at
  the same frame and rate. Both views use the portrait option.
* `--check` compares joint tracks, skinning, face keys and fitted vertices.
  It checks strand anchors on the moving locks and reopens a native scratch
  package with its guides intact. It exports the reopened portrait directly
  through Studio delivery and verifies the textures and motion on GLB reimport.
  The export copy uses tinted skinned locks in place of attached fibers.
* `--metal` renders a front view and a three-quarter view with the shared
  portrait stage. The two views use frames 8 and 21 for Jump, or 16 and 38
  for the upper-body Contact fixture. Each original and portrait pair uses
  the same lights, posed head framing and 85 mm lens at f/5.6 focused on
  the closer iris. Run serially on a free GPU.
* `--stage-check` verifies these camera and focus settings on the CPU
  without rendering images. The head crop and iris targets are temporary.
  Neither command changes the saved character.

Use Morgan.mpcharacter to exercise the asymmetric support mask on Jump.
Its 40 frames have no keyed wink. Theo.mpcharacter has 42 frames. Both
fixtures use the original character mesh, rig and clothing. The preview
samples the existing eye surface, without adding another eyeball or lid.

Robin.mpcharacter is the M7 free Jump control with four lower-body helpers.
Run the same --check to compare the face and shirt against the original
performance at frames 0, 7.5, 8, 8.5, 9, 21, 37 and the last frame.
Portrait skin uses a separate rest-pose UV layer for complexion and pore
normals. The recipe skin color remains the underlying tint.

Contact.mpcharacter is the clothed M8 reach and torso turn with lower- and
upper-body dynamics. Use --check for frames 0, 16, 34, 38, 48 and 71.

For short, swept and curly single-material locks, the portrait preview uses
the fitted mesh as an invisible emitter. It carries up to 3,600 guides with
one child per guide. The paths follow Studio's strand cut. The MetaHuman
study's strand lighting applies in the Metal path tracer. Other renderers can
show simpler highlights and report MATERIAL_APPROXIMATION. Version 7 saves this choice in the Studio recipe. Native project files retain
the guides, materials and animation. The GLB copy retains the fitted lock geometry. Existing grooms and layered
hairstyles stay intact.
The wet lower edge moves with the original eyelid. Portrait lashes extend
the body mesh and follow its skin weights and expression keys. The replay
compares every original point and checks the new lash triangles separately.
GLB keeps these lashes as part of the animated face. Export stops if an
attached custom groom has no supported fitted haircut.
