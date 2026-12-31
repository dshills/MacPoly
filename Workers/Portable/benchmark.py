"""Time cold-process replays on a warm CUDA driver, checking every raw film."""
import argparse
import ctypes
import hashlib
import json
from pathlib import Path
import statistics
import subprocess
import tempfile
import time


def checksum(path):
    with path.open("rb") as source:
        digest = hashlib.sha256()
        for block in iter(lambda: source.read(1 << 20), b""):
            digest.update(block)
        return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", type=Path)
    parser.add_argument("reference", type=Path, help="qualified revision 2 renderer")
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--original", type=Path, help="optional pre-parity timing control, may differ in RGB")
    parser.add_argument("--runs", type=int, default=6)
    args = parser.parse_args()
    if args.runs < 2:
        parser.error("Choose at least two timed runs")
    scene = args.scene / "scene.json"
    manifest = json.loads(scene.read_bytes())
    scene_hash = checksum(scene)
    programs = {"reference": args.reference, "candidate": args.candidate}
    if args.original:
        programs["original"] = args.original
    results = {name: dict(executable=checksum(path), seconds=[]) for name, path in programs.items()}

    # Keep the driver loaded across standalone CLI invocations. The timed
    # interval includes normal startup, rendering, film write and receipt.
    driver = ctypes.CDLL("libcuda.so.1")
    if driver.cuInit(0):
        raise RuntimeError("CUDA initialization failed")
    with tempfile.TemporaryDirectory() as scratch:
        film = Path(scratch) / "proof.rgba"
        for trial in range(args.runs + 1):
            order = list(programs)
            if trial:
                shift = (trial - 1) % len(order)
                order = order[shift:] + order[:shift]
                if (trial - 1) // len(order) % 2:
                    order.reverse()
            for name in order:
                command = [programs[name].resolve(), "distributed", "replay", args.scene, film]
                start = time.perf_counter()
                result = subprocess.run(command, check=True, stdout=subprocess.PIPE)
                elapsed = time.perf_counter() - start
                receipt = json.loads(result.stdout)
                sha = checksum(film)
                record = results[name]
                if (receipt["scene"] != scene_hash or receipt["encoding"] != "linear-premultiplied-rgba32f-le"
                        or receipt["bytes"] != manifest["width"] * manifest["height"] * 16
                        or film.stat().st_size != receipt["bytes"] or receipt["sha256"] != sha
                        or record.setdefault("film", sha) != sha):
                    raise RuntimeError(f"{name} returned an invalid or nonrepeatable film")
                film.unlink()
                if trial:
                    record["seconds"].append(elapsed)
            if results["reference"]["film"] != results["candidate"]["film"]:
                raise RuntimeError("Candidate film differs from revision 2")
    for record in results.values():
        record["medianSeconds"] = statistics.median(record["seconds"])
    print(json.dumps(dict(scene=scene_hash, width=manifest["width"], height=manifest["height"],
                          samples=manifest["samples"], bounces=manifest["bounces"], results=results), indent=2))


if __name__ == "__main__":
    main()
