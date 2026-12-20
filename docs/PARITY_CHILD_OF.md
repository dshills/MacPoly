# Child Of object constraints

This addresses the switchable inverse workflow recorded under `constraint:CHILD_OF` (P01, Q03) in the P15 inventory. The historical finding stays intact. The evidence covers full object transforms in world space. Bone subtargets, per-axis masks, alternative constraint spaces and parity across all Blender constraints remain outside this check.

## Authoring

1. Select the object to carry. In **Object Constraints → Add → Child Of**, choose the object that will carry it. MacPoly stores the inverse of the evaluated target at the current frame. This keeps the existing pose at bind time.
2. Move the target or play its animation. **Influence** blends the result, and the checkbox mutes the constraint. **Target** changes the reference and keeps the prior inverse. **Set Inverse** binds again at the playhead. **Clear Inverse** replaces the saved matrix with the identity. Each edit uses document undo.
3. For a handoff, add one Child Of for each carrier. In **Properties and Drivers**, choose the numbered constraint’s `constraintInfluence` and key complementary values. Use step interpolation for an immediate switch. A gradual switch evaluates in stack order, so the two sides need not average linearly. Remove dependent keys and drivers before deleting a constraint.

The existing MCP `constraint_add` tool accepts `kind = childOf`, an `object` and a `targetObject`. Supplying the returned `constraintID` edits that constraint. Optional fields include `frame` (default 0), `inverse` (set, clear or keep), `enabled` and `influence`. Creation defaults to set. Edits default to keep. `constraint_list` reports the target UUID and 16 inverse values in column order.

## Semantics and interchange

After the ordinary parent and any preceding constraints, a full-weight result is `targetWorld × savedInverse × incomingWorld`. Partial influence interpolates translation and the polar factors of the two bases, including shear and reflections. A singular bind or failed interpolation produces a diagnostic. Active cycles block publication of partial transforms, including a cycle activated during playback. A scene using this feature declares `child-of.v1` and requires reader 1.12.0 even when muted. Scenes without it retain their previous reader requirements.

GLB and USD preflight identify constraints converted to local transforms. The native document keeps the controls. Frozen poses and sampled animation use evaluated dependencies, including targets omitted from a selection. A local transform requiring shear blocks these TRS exports. GLB action and driver baking samples at the clip frame rate and reports animation loss. A sharp keyed switch can therefore interpolate between frames in GLB. Check motion at the intended playback rate.

## Reproduction

The tracked reference contains the initial inverse and ten evaluated owner matrices captured using the actual Blender dependency graph and constraint operators. For the same reference build, run from the repository root with `BLENDER` pointing at Blender 5.3.1 build `6dba84d904e6`.

```sh
"$BLENDER" --background --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/child_of_blender.py -- "$PWD/.build/child-of.json"
cmp .build/child-of.json Fixtures/Parity/ChildOf/samples.json
```

`PolyEvaluationTests/ChildOfTests` compares all 160 owner matrix elements and the inverse at absolute tolerance 0.00001. The largest observed owner element difference was 0.000000643 rounded up. The sequence includes parent motion space, automatic bind, changed target scale and translation, partial influence, retarget, explicit set and clear, shear, reflection, zero and mute. Other tests exercise undo, two-target switching, keyed cycles, stack order and baked transforms. `ChildOfStorageTests` verifies package round trips and rejection of malformed or misdeclared data. `ChildOfExchangeTests` reimports GLB, checks USD sample authoring and rejects shear. `ChildOfToolTests` checks MCP creation and editing through the document host.
