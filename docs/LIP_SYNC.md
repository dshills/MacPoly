# Lip Sync

Select the body mesh of a generated character with expressions. Open **File → Lip Sync…**. Choose a new 24 fps Dialogue clip or add the mouth motion to the current clip. A new clip leaves any existing mouth animation alone.

**Read recording…** analyzes one local voice recording up to 60 seconds long. It measures the volume of each short interval across all channels and turns that into editable jaw opening, starting at the first frame of the chosen clip. The recording stays on disk. Import the sound separately when assembling the final movie. Loud background sounds can open the jaw too. Use a clean recording.

For precise speech, paste timed sounds in place of the example. Each line gives an absolute frame, an English ARPAbet sound and an optional strength from 0 to 1. These are the moments when the mouth reaches each shape. In long gaps the previous shape holds until about 80 ms before the next one. Use REST or SIL to keep the mouth closed during a pause.

```text
0 M
3 AA
7 IY 0.8
12 OW
16 REST
```

AA opens the jaw. IY spreads the lips. OW rounds them. M, B and P close them. OPEN with an amount controls just the jaw. The chart shows jaw, spread and rounding at the specified cues. The recording analysis supplies OPEN and REST. Replace individual rows with phonemes to add articulation. It does not transcribe the recording or identify words.

Choose **Add Mouth Keys**. MacPoly jumps to the largest opening. Play or scrub the clip, then adjust the individual curves in the animation editor. All changes undo together. The jaw and smile tracks use the character’s existing shape keys. On the first rounded sound, MacPoly uses an existing mouthPucker key or makes one from the lip corners of the generated smile shapes. These are approximate lip shapes. The system does not animate a tongue or model teeth contacts.

Choose a plain clip with no competing keys on the requested shapes. The tool refuses muted or solo shapes, duplicate names, occupied speech tracks, conflicting shape drivers, locked meshes, physics clips and layered clips. New dialogue accepts up to 2,000 rows. For a longer recording, split it and adjust the cue frames as needed before pasting.

## Deliver a character

Select a skinned part and choose **File → Export Character for Blender or Games…**. The preset includes the other meshes that share that rig, its children, and props attached to bones. The save panel names the current clip. If there is no active clip, the preset exports all clips. Review the format warnings before writing. A second rig inside the first character’s hierarchy needs the full GLB export dialog.

For the Rowan comparison we added REST, AA, IY, OW and REST at frames 0, 3, 7, 12 and 16 on the 30 fps walk. Before adding speech, the jaw and both smile shapes were at rest, and no rounding shape was present. Blender 5.3.0 reopened the new GLB with 97 bones, 27 non-basis shapes, one action and three meshes. The exported jaw, both smiles and rounding agreed with the 20 expected weights to within 0.000001. This checks these five frames. The separate foot test covers marker transfer after video detection.

From the repository root, run Blender with `-b --factory-startup --disable-autoexec --python-exit-code 1 -P Scripts/Parity/character_speech_blender.py -- <final-folder>`. The folder should contain Rowan.glb. Use `-- --baseline <style2-folder>` for the silent comparison. Both runs write blender.json next to the GLB.
