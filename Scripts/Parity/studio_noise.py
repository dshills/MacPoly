"""Study sampling variance on the opaque Solstice frame without changing film display."""
import argparse
import json
from pathlib import Path

import numpy as np
import OpenEXR

from studio_batches import check_image
from verify import file_hash, require


def breakdown(reference, batches, mask):
    require(batches.shape == (8, *reference.shape) and mask.shape == reference.shape[:2] and
            mask.dtype == np.bool_, "Expected eight matched batches and a pixel mask")
    truth = reference[mask]
    require(truth.size > 0, "Empty diagnostic region")
    energy = float(np.sum(truth**2))
    require(energy > 0, "No reference energy")
    values = batches[:,mask,:]
    def rms(diff):
        return float(np.sqrt(np.sum(diff**2) / energy))
    results = {}
    for count in (1,2,4,8):
        results[str(256*count)] = rms(values[:count].mean(axis=0) - truth)
    return dict(pixels=len(truth), referenceEnergy=energy,
                errorEnergy=float(np.sum((values.mean(axis=0)-truth)**2)),
                relativeRMSE=results, halves=rms(values[:4].mean(axis=0)-values[4:].mean(axis=0)),
                meanReferenceRGB=truth.mean(axis=0).tolist(),meanCandidateRGB=values.mean(axis=(0,1)).tolist())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory",type=Path)
    parser.add_argument("studio",type=Path)
    parser.add_argument("passes",type=Path)
    parser.add_argument("--engine",choices=["metal","cpu"],default="metal")
    args = parser.parse_args()
    baseline = json.loads((Path(__file__).resolve().parents[2]/"docs/milestones/Convergence.json").read_bytes())
    target = args.studio/"reference-32768-mean.exr"
    scene = args.studio/"Solstice.json"
    expected = baseline["reference"]
    require(file_hash(target) == expected["images"][target.name] and
            file_hash(scene) == expected["inputs"]["studio"], "Expected pinned reference inputs")
    require(file_hash(args.passes) == baseline["results"][args.passes.name]["sha256"], "Pass file changed")
    reference = check_image(target).astype(np.float64)
    frames, records = [], []
    for start in range(0,2048,256):
        file = args.directory/f"{args.engine}-{start}.exr"
        receipt = json.loads(file.with_suffix(".json").read_bytes())
        result = receipt["result"]
        require(receipt["status"] == "ok" and receipt["documentHash"] == baseline["documentHash"] and
                (result["width"], result["height"]) == (800, 560) and
                receipt["outputs"][0]["frame"] == 0 and result["engine"] == args.engine and result["samplesPerPixel"] == 256 and
                result["sampleStart"] == start and Path(receipt["outputs"][0]["path"]).name == file.name and
                file.stat().st_size == receipt["outputs"][0]["bytes"], "Mismatched CLI samples")
        frames.append(check_image(file))
        records.append(dict(start=start, image=file_hash(file), retries=result["metrics"]["retriedTiles"]))
    images = np.stack(frames).astype(np.float64)
    # Pixel labels are approximate near silhouettes. Retain mixed pixels separately.
    channels = OpenEXR.File(str(args.passes),separate_channels=True).channels()
    albedo = np.stack([channels["ViewLayer.Albedo."+c].pixels for c in "RGB"],axis=-1)
    labels = {item["material"]:item["color"] for item in json.loads(scene.read_bytes())["objects"]}
    masks = {k: (np.max(abs(albedo-v),axis=-1)<1e-4) for k,v in labels.items()}
    masks["Mixed or unmatched"] = ~np.any(list(masks.values()),axis=0)
    require(np.all(np.sum(list(masks.values()),axis=0)==1),"Overlapping materials")
    regions = {key:breakdown(reference,images,mask) for key,mask in masks.items() if mask.any()}
    overall = breakdown(reference,images,np.ones(albedo.shape[:2],bool))
    print(json.dumps(dict(scope="Diagnostic only, labels from a separate albedo pass",engine=args.engine,
                          reference=expected["images"][target.name],source=baseline["documentHash"],
                          samples=records,labels=args.passes.name,overall=overall,regions=regions),
                     indent=2,allow_nan=False))


if __name__=="__main__":
    main()
