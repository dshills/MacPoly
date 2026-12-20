"""Verify P16 Contact using OpenEXR, NumPy and FFmpeg. Run in Blender's bundled Python."""
import argparse
from fractions import Fraction
import hashlib
import json
from pathlib import Path
import subprocess
import wave

import numpy as np
import OpenEXR

N, H, W, HERO = 96, 600, 960, 78


def read(path):
    return json.loads(path.read_bytes())


def decode(*args):
    return subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", *args, "-"])


def tracking(scene, poses):
    markers = scene["tracking"]["markers"]
    held = [m for m in markers if m["heldOut"]]
    assert len(markers) == 19 and len(held) == 4 and len(poses) == N
    points = np.array([m["position"] for m in held])
    errors = []
    for i, pose in enumerate(poses):
        assert pose["frame"] == i
        world = pose["transform"]
        x, y, z, s = world["rotation"]
        axis = np.array([-x, -y, -z])
        p = points - world["translation"]
        p += 2 * np.cross(axis, np.cross(axis, p) + s * p)
        pixels = [480, 300] + p[:, :2] * [-816, 816] / p[:, 2:3]
        observed = [m["samples"][i]["pixel"] for m in held]
        distance = np.linalg.norm(pixels - observed, axis=1)
        np.testing.assert_allclose(sorted(distance), sorted(pose["heldOutErrors"]), atol=1e-7)
        errors.extend(distance)
    errors.sort()
    p50, p95 = errors[len(errors)//2], errors[len(errors)*95//100]
    assert p50 <= 0.5 and p95 <= 1.5
    route, pulse = scene["drawing"]["layers"]
    assert route["mask"] == "inside" and len(scene["tracking"]["masks"]) == 1
    for layer in (route, pulse):
        assert [e["frame"] for e in layer["exposures"]] == list(range(N))
    for i, e in enumerate(route["exposures"]):
        stroke = e["strokes"][0]["points"]
        assert len(stroke) == 1 + min(6, 1 + i*8//N)
        for point, marker in zip(stroke, markers[:6] + [markers[2]]):
            np.testing.assert_allclose(point["position"][:2], marker["samples"][i]["pixel"], atol=1e-6)
    return dict(heldOut=len(errors), medianPixels=p50, p95Pixels=p95, layers=2, exposures=N*2)


def over(front, back):
    return front + (1 - front[:, :, 3:4]) * back


def compose(beauty, selected, plate, ink):
    accent = beauty.copy()
    accent[:, :, :3] = beauty[:, :, :3] * [1.4, .95, .85] + beauty[:, :, 3:4] * [.02, .04, 0]
    trim = over(accent * selected[:, :, None], beauty)
    padded = np.pad(trim, ((1, 1), (1, 1), (0, 0)), mode="edge")
    h, w = trim.shape[:2]
    softened = sum(padded[y:y+h, x:x+w] for x in range(3) for y in range(3)) / 9
    return over(ink, over(.48*trim + .52*softened, plate))


def linear(root, graph):
    with OpenEXR.File(str(root / "Reference.exr"), separate_channels=True) as file:
        header = file.header()
        assert header["macpoly/workingSpace"] == "Linear Rec.709" and header["macpoly/alpha"] == "premultiplied"
        c = {key: ch.pixels for key, ch in file.channels().items()}
    assert all(x.shape == (H, W) and np.isfinite(x).all() for x in c.values())

    def layers(name, components="RGBA"):
        return np.stack([c[f"{name}.{k}"] for k in components], axis=2)

    beauty = layers("ViewLayer.Combined")
    light = sum(layers("ViewLayer." + k, "RGB") for k in ("Direct", "Indirect", "Emission"))
    transport = np.max(np.abs(light - beauty[:, :, :3]))
    assert transport <= .0001 and beauty.max() > 1
    assert 0 < np.count_nonzero((beauty[:, :, 3] > 0) & (beauty[:, :, 3] < 1))
    ids = c["ViewLayer.MaterialID.ID"]
    trim, = [node["operation"]["matte"]["id"] for node in graph["nodes"] if "matte" in node["operation"]]
    selected = ids == trim
    assert ids.dtype == np.uint32 and 200 < selected.sum() < 3000
    mask = c["Mask.Combined.A"]
    assert mask.min() == 0 and mask.max() == 1 and np.any((mask > 0) & (mask < 1))
    ink = layers("Arc.Combined")
    assert ink.max() > .5 and np.max(ink[mask == 0]) == 0
    plate = layers("Plate.Combined")
    expected = compose(beauty, selected, plate, ink)
    actual = layers("Print.Combined")
    error = np.max(np.abs(actual - expected))
    assert error <= .0001 and np.all(actual[:, :, 3] == 1), error
    rgb = np.clip(actual[:, :, :3], 0, 1)
    srgb = np.where(rgb <= .0031308, 12.92*rgb, 1.055*rgb**(1/2.4)-.055)
    png = decode("-i", root / f"Frames/Print-{HERO:04d}.png", "-pix_fmt", "rgb24", "-f", "rawvideo")
    display_error = np.max(np.abs(np.frombuffer(png, np.uint8).reshape(H, W, 3) - np.rint(srgb * 255)))
    assert display_error <= 1
    return dict(frame=HERO, channels=len(c), trimPixels=int(selected.sum()), inkPixels=int((ink[:, :, 3] > 0).sum()),
                transportError=float(transport), compositeError=float(error), displayError=int(display_error))


def expected_sound(root):
    with wave.open(str(root / "Chimes.wav"), "rb") as f:
        assert (f.getframerate(), f.getnchannels(), f.getsampwidth(), f.getnframes()) == (48000, 1, 2, N*2000)
        mono = np.frombuffer(f.readframes(f.getnframes()), "<i2").astype(np.float32)/32768
    t = np.arange(mono.size) / 2000
    pan = np.interp(t, [0, 48, 72, 95], [-.55, .65, 0, 0])
    gain = np.interp(t, [0, 48, 72, 95], [.8, .67, 1, 1]) * np.minimum(1, (N - t)/8)
    return mono[:, None] * (gain[:, None] * np.minimum(1, 1 + np.stack([-pan, pan], axis=1))).astype(np.float32)


def sound(path):
    return np.frombuffer(decode("-i", path, "-map", "0:a:0", "-f", "f32le"), "<f4").reshape(-1, 2)


def audio_offsets(expected, decoded, limit):
    assert abs(len(expected) - len(decoded)) <= 1024
    worst = 1.0
    offsets = []
    for start in range(0, len(expected), 24000):
        ref = expected[start:start+12000]
        lo = max(0, start - 1001)
        segment = decoded[lo:start+len(ref)+1001]
        corr = sum(np.correlate(segment[:, i], ref[:, i], mode="valid") for i in range(2))
        energy = np.r_[0., np.cumsum(np.sum(segment.astype(np.float64)**2, axis=1))]
        norm = np.sqrt((energy[len(ref):] - energy[:-len(ref)]) * np.sum(ref**2))
        score = corr / np.maximum(norm, 1e-12)
        offset = int(np.argmax(score)) + lo - start
        assert np.max(score) > .99 and abs(offset) <= limit, (start, offset, float(score.max()))
        offsets.append(offset)
        worst = min(worst, float(score.max()))
    return dict(offsets=offsets, minimumCorrelation=worst)


def overlay_segments(frame, exposure):
    points = np.array([p["position"][:2] for p in exposure["strokes"][0]["points"]])
    for x, y in ((points[:-1] + points[1:]) / 2).astype(int):
        box = frame[y-3:y+4, x-3:x+4].astype(np.int16)
        assert np.any((box[:, :, 2] > 110) & (box[:, :, 1] > 90) &
                      (box[:, :, 1] > box[:, :, 0] + 30)), (exposure["frame"], x, y)
    return len(points)-1


def signatures(exposures, *args):
    rgb = decode(*args, "-map", "0:v:0", "-fps_mode", "passthrough", "-pix_fmt", "rgb24", "-f", "rawvideo")
    frames = np.frombuffer(rgb, np.uint8).reshape(-1, H, W, 3)
    assert len(frames) == N and len({hashlib.sha256(image).digest() for image in frames}) == N
    segments = sum(overlay_segments(frame, exposure) for frame, exposure in zip(frames, exposures, strict=True))
    # Preserve motion and shape while allowing the transfer and chroma changes of the movie encoders.
    blocks = frames.reshape(N, H//4, 4, W//4, 4, 3).mean(axis=(2, 4), dtype=np.float32)
    blocks -= blocks.mean(axis=(1, 2), keepdims=True)
    blocks /= np.maximum(blocks.std(axis=(1, 2), keepdims=True), .00001)
    return blocks.reshape(N, -1), segments


def order(decoded, source):
    scores = decoded @ source.T / source.shape[1]
    assert np.array_equal(scores.argmax(axis=1), np.arange(len(source))), "Picture order changed"
    assert np.min(scores.diagonal()) > .98
    return float(np.min(scores.diagonal()))


def movie(path, codec, expected, source, exposures):
    streams = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-of", "json",
                                                  "-show_streams", path]))["streams"]
    video, = [s for s in streams if s["codec_type"] == "video"]
    audio, = [s for s in streams if s["codec_type"] == "audio"]
    assert (video["codec_name"], video["width"], video["height"], video["r_frame_rate"]) == (codec, W, H, "24/1")
    assert (audio["codec_name"], audio["sample_rate"], audio["channels"]) == ("aac", "48000", 2)
    assert abs(float(video["duration"])-4) < .0001
    timecode = video.get("tags", {}).get("timecode")
    if codec == "prores":
        assert timecode == "01:00:00:00" and any(s["codec_tag_string"] == "tmcd" for s in streams)
    frames = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-of", "json", "-select_streams",
                         "v:0", "-show_entries", "frame=pts", path]))["frames"]
    assert [int(f["pts"])*Fraction(video["time_base"]) for f in frames] == [Fraction(i, 24) for i in range(N)]
    images, segments = signatures(exposures, "-i", path)
    return dict(frames=N, timecode=timecode, segments=segments, minimumPictureCorrelation=order(images, source),
                aac=audio_offsets(expected, sound(path), 1000))


def verify(root, pilot):
    scene = read(root / "Contact.macpoly/scene.json")
    graph = read(root / "Contact.json")
    assert graph == scene["compositeGraph"] and scene["sequenceTimeline"] == read(root / "Contact.mpsequence")
    result = dict(tracking=tracking(scene, read(root / "poses.json")), linear=linear(root, graph))
    if pilot:
        return result
    exposures = scene["drawing"]["layers"][0]["exposures"]
    original, _ = signatures(exposures, "-framerate", "24", "-i", root / "Frames/Print-%04d.png")
    target = expected_sound(root)
    pcm = sound(root / "Master/mix.wav")
    np.testing.assert_allclose(pcm, target, rtol=1e-6, atol=1e-7)
    np.testing.assert_array_equal(pcm, sound(root / "Review/mix.wav"))
    result["pcm"] = dict(samples=len(pcm), maximumError=float(np.max(np.abs(pcm - target))),
                         **audio_offsets(target, pcm, 1))
    for name, codec in (("Master/movie.mov", "prores"), ("Review/movie.mp4", "h264")):
        result[codec] = movie(root / name, codec, target, original, exposures)
    return result


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Re-enable assertions before verification.")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--pilot", action="store_true", help="inspect a single reference frame without movies")
    args = parser.parse_args()
    print(json.dumps(verify(args.directory, args.pilot), indent=2, allow_nan=False))
