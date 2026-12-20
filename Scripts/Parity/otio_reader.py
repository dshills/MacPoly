"""Independent C++ JSON reader, with no plug-in adapter or media linker."""
from pathlib import Path
import sys
import urllib.parse
import opentimelineio as otio

base = Path(sys.argv[-1])
for name in ("portable", "local"):
    cut = otio.core.deserialize_json_from_string((base / f"{name}.otio").read_text())
    assert cut.name == "River"
    assert cut.global_start_time.rate == 24000/1001 and cut.global_start_time.value == 48
    assert cut.duration().value == 21
    assert [(m.name, m.marked_range.start_time.value) for m in cut.tracks.markers] == [("Beat", 8)]
    assert [t.kind for t in cut.tracks] == ["Video", "Audio"]
    rows = []
    for track in cut.tracks:
        for clip in track:
            if isinstance(clip, otio.schema.Gap):
                continue
            location = urllib.parse.urlsplit(clip.media_reference.target_url)
            assert location.scheme == ("file" if name == "local" else "")
            path = base / urllib.parse.unquote(location.path)
            assert path.is_file() and path.parent == base / "Media"
            assert clip.source_range.start_time.rate == 24000/1001
            rows.append((clip.name, path.name, clip.range_in_parent().start_time.value,
                         clip.source_range.start_time.value, clip.duration().value))
    assert rows == [("A", "Angle 1.mov", 2, 5, 7), ("B", "Angle 1.mov", 9, 12, 12),
                    ("Music", "Warm.wav", 3, 1, 18)], rows

# Build a fresh edit with the reference API, different media origin, no native metadata.
schema = otio.schema
def frame(n):
    return otio.opentime.RationalTime(n, 24000/1001)

def interval(start, duration):
    return otio.opentime.TimeRange(frame(start), frame(duration))

cut = schema.Timeline(name="External", global_start_time=frame(48))
for kind, gap, path, clips in [
    ("Video", 2, "Angle%201.mov", [("A", 5, 7), ("B", 12, 12)]),
    ("Audio", 3, "Warm.wav", [("Music", 1, 18)])
]:
    track = schema.Track(name=kind, kind=kind)
    track.append(schema.Gap(source_range=interval(0, gap)))
    for name, first, length in clips:
        source = schema.ExternalReference(target_url="Media/" + path, available_range=interval(320, 32))
        track.append(schema.Clip(name=name, media_reference=source, source_range=interval(first + 320, length)))
    cut.tracks.append(track)
cut.tracks.markers.append(schema.Marker(name="Beat", marked_range=interval(8, 0)))
(base / "independent.otio").write_text(otio.core.serialize_json_to_string(cut))
print("C++ OpenTimelineIO reader verified both path profiles and authored the independent edit.")
