"""Recompute the Solstice reference from all batches and compare untimed Release images."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

import numpy as np
import studio_batches as ref
from verify import file_hash, require


def verify_reference(folder, pairs):
    inputs = json.loads((folder/"reference-inputs.json").read_bytes())
    require(inputs == dict(blender=ref.REFERENCES[ref.PINNED][1],
                           driver=file_hash(Path(__file__).with_name("studio_reference.py")),
                           studio=file_hash(folder/"Solstice.json"), batch=ref.BATCH,
                           roots=list(ref.ROOTS), seedStep=2), "Studio input identity changed")
    count = pairs*ref.BATCH
    record = json.loads((folder/f"reference-{count}.json").read_bytes())
    sums = np.zeros((2, *ref.SHAPE), dtype=np.float64)
    hashes, repeated = [], []
    for pair in ref.seeds(pairs):
        for side, seed in enumerate(pair):
            stem = folder/f"cycles-{ref.BATCH}-{seed}"
            receipt = stem.with_suffix(".receipt")
            require(receipt.is_file(), "Incomplete batch")
            entry = json.loads(receipt.read_bytes())
            image = stem.with_suffix(".exr")
            require(entry == dict(inputs=inputs, image=file_hash(image),
                                  report=file_hash(stem.with_suffix(".json")), seed=seed),
                    f"Batch {seed} changed")
            hashes.append(entry)
            sums[side] += ref.check_image(image)
            if stem.with_suffix(".1.log").exists():
                repeated.append(seed)
    require(hashes == record["records"], "Batch sequence changed")
    error = float(np.sqrt(np.sum((sums[0]-sums[1])**2)/np.sum(sums[0]**2)))
    require(error == record["relativeRMSE"] and error <= 0.005 and record["converged"] is True
            and record["sppPerReference"] == count, "Convergence check failed")
    sums /= pairs
    for suffix, expected in zip(("A", "B", "mean"), (*sums, sums.mean(axis=0))):
        image = folder/f"reference-{count}-{suffix}.exr"
        require(file_hash(image) == record["images"][image.name] and
                np.array_equal(expected.astype(np.float32), ref.check_image(image)), "Invalid reference mean")
    return image, dict(inputs=inputs, images=record["images"], pairs=pairs, relativeRMSE=error,
                       sppPerReference=count, retriedSeeds=repeated,
                       batches=[{k: v for k,v in row.items() if k != "inputs"} for row in hashes])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("images", nargs="+", type=Path, help="EXR with a matching CLI JSON receipt")
    parser.add_argument("--pairs", type=int, default=32)
    args = parser.parse_args()
    target, reference = verify_reference(args.reference, args.pairs)
    results = {}
    source_hash = None
    for image in args.images:
        report = json.loads(image.with_suffix(".json").read_bytes())
        result = report["result"]
        if source_hash is None:
            source_hash = report["documentHash"]
        require(report["documentHash"] == source_hash and report["status"] == "ok" and
                report["outputs"][0]["bytes"] == image.stat().st_size and
                Path(report["outputs"][0]["path"]).name == image.name and image.name not in results,
                "Mismatched source or output")
        metrics = subprocess.check_output([sys.executable, Path(__file__).with_name("studio_compare.py"),
                                           target, image])
        results[image.name] = dict(sha256=file_hash(image), engine=result["engine"],
                                    samples=result["samplesPerPixel"], metrics=json.loads(metrics))
    print(json.dumps(dict(scope="Solstice engineering comparison only", documentHash=source_hash,
                          reference=reference, results=results), allow_nan=False, indent=2))


if __name__ == "__main__":
    main()
