# Sequencer and sound

The Sequence sheet can load a standalone `.mpsequence` file or edit the sequence saved with the current document. Add a movie, still, four-digit numbered image sequence, sound file, `.mpdraw` screen drawing or `.macpoly` scene. Higher channels composite over lower ones. Add titles, edit transforms, gain and pan, then set keys with the diamond buttons. Trims and splits keep the original speed phase. Ripple removes the selected duration from every track and moves later markers with the edit. Channel overlap and fade-in on the upper strip create a dissolve or wipe. Enable Scrub audio to audition the sound beneath the playhead.

Apply to document commits the edit and its media references through undo history. Save writes an external edit with rebased paths. Media remains external. Reconnect missing input files with Relink. Relative paths resolve beside a standalone edit. Proxies use a digest of source bytes, media type, rate, frame, transfer and scale. Final export always opens original media.

```sh
macpoly sequence Shot.mpsequence --output Delivery --format h264 --json
macpoly sequence Shot.mpsequence --output Master --format prores
```

For a recognized 5.1 recording, stereo preview and export send center dialogue to both speakers and each surround to its own side. Center and surround contributions are 3 dB below the fronts. The mixer reserves headroom before applying strip gain. The low-frequency effects channel remains in the six-channel master. For an unsupported channel reduction, supply a stereo mix or export the original channel count.

Choose a new output directory each time. Publication is atomic. The directory contains a movie, a 48 kHz stereo floating-point WAV and a rebased edit. ProRes includes non-drop timecode. The native mixer supports separate WAV output with up to eight channels. Movies use an explicit sound strip for audio. Pitch follows retiming. The first implementation uses linear resampling, channel balance, and a static strip speed ratio. It does not preserve pitch or extract a movie's soundtrack automatically. The movie encoder uses 8-bit display-referred frames. The editor supports one line per title. Screen drawings composite directly. Project world strokes to a calibrated plate before editing.

## Timing verification

Run on macOS with media services available. The output path should be new. Blender's Python supplies NumPy. FFmpeg and ffprobe must be on PATH.

```sh
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 \
    Scripts/Parity/sequence.py --out .build/parity/q28 --products .build/DerivedData/Build/Products/Release
```

The independent decoder reads every H.264 frame, applies normal AAC edit-list trimming, and checks ten one-minute impulses against the same positions in the WAV. A nested edit is retimed at 2×, trimmed, split, rippled, saved, reconnected and reopened. Sound is split and retimed to half speed. A high-frequency plate distinguishes the original from the reduced proxy.

| Rate | Encoded frames | Exact cut frames | WAV offset | AAC offset |
| --- | ---: | --- | ---: | ---: |
| 24000/1001 | 14,388 | 10, 25, 50 | 0 samples | 0 samples |
| 30000/1001 | 17,985 | 10, 25, 50 | 0 samples | 0 samples |

These isolated runs used a 32 × 32 diagnostic picture and 28,804,776 samples per channel. They verify timing and media choice. W08 4K throughput, long-form interactive playback and the cost of generating proxies for large movie sources need separate measurements.

## Revising part of a shot

Choose a numbered image strip and position the playhead at the first frame to replace. **New take from playhead** asks for the exact four-digit source frame, including any slip or retiming offset. Pick a frame in a separately rendered take with matching numbering. The earlier strip remains in place. The later strip uses the new take and keeps the original speed, fade and curve phase. To keep a later section untouched, split at its first frame before making the replacement. The same operation works on nested edits through `SequenceTimeline.replaceFrames(of:in:from:)`. A missing image is reported when the media is read.

For saved projects the sequence sheet resolves relative paths beside the document package. Keep that directory together with the document during transfer. The included [Signal edit](milestones/P13-Signal/Signal.mpsequence) needs its sibling plate images, Chimes.wav and the Take and Contact directories. The final revision changes the lights at frame 72. At 24 fps the playhead reaches this edit at 00:00:03:00.
