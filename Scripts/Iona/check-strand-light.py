"""Compare first-light, sunlight and side-light Iona preview checks at frame 48."""
from pathlib import Path
import statistics
import subprocess
import sys


def pixels(path):
    values = subprocess.check_output(["ffmpeg", "-loglevel", "error", "-i", path, "-f", "rawvideo",
                                      "-pix_fmt", "rgb24", "-"])
    assert len(values) == 3 * 512 * 640
    return values


def patch(data, rect):
    x0, y0, x1, y1 = rect
    return b"".join(data[(y*512+x0)*3:(y*512+x1)*3] for y in range(y0, y1))


def local(data, rect):
    def y(i):
        return .2126*data[3*i] + .7152*data[3*i+1] + .0722*data[3*i+2]
    x0, y0, x1, y1 = rect
    indices = [row*512+x for row in range(y0,y1) for x in range(x0,x1)]
    return statistics.mean(y(i) for i in indices), statistics.mean(
        abs(y(i) - (y(i-1)+y(i+1)+y(i-512)+y(i+512))*.25) for i in indices)


def check(before, after, original_bare):
    # The head without its groom must still give the normal Studio lighting.
    assert pixels(after / "Bare-render.png") == pixels(original_bare)
    print("Hair-hidden control matched")
    for i, light in enumerate(("Studio", "Sun", "Side")):
        name = f"Light-{i}-render.png"
        a, b = (pixels(root / name) for root in (before, after))
        for label, box in [("part", (158,69,329,143)), ("left", (34,265,80,514)), ("right", (418,240,476,480))]:
            old, noisy = local(a, box)
            new, changed = local(b, box)
            if label == "part":
                # The parting has little silhouette in this particular frame.
                # Smoothing by darkening the entire head would fail the mean check.
                assert abs(old-new) < 15 and changed < .70*noisy
            print(f"{light} {label} mean {old:.2f} to {new:.2f} residual {noisy:.2f} to {changed:.2f}")
        for label, box in [("eyes", (153,285,355,341)), ("mouth", (188,430,323,504))]:
            x, y = (patch(data, box) for data in (a, b))
            delta = [abs(u-v) for u,v in zip(x,y)]
            assert max(delta) <= 4 and statistics.mean(delta) < .05
            print(f"{label} max {max(delta)} changed {sum(d>0 for d in delta)}/{len(delta)}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("Pass the old and new lighting folders and the original bare frame 48 PNG.")
    check(*(Path(d) for d in sys.argv[1:]))
