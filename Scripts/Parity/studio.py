"""P16 studio migration. Author upstream, resync, move the packed shot and render offline."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
from unittest.mock import patch
from uuid import UUID

from reel_edit import Client, Transaction, edit

ROOT = Path(__file__).resolve().parents[2]


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def prepare(out, products, config):
    folder = out / "Author"
    folder.mkdir(parents=True)
    cli = products / "macpoly"
    original = ROOT / "docs/milestones/P15-Projector.blend"
    source = folder / "Projector.blend"
    shutil.copyfile(original, source)
    run = out / "stage"
    subprocess.run(["xcrun", "swiftc", "-O", "-swift-version", "6", "-parse-as-library", "-target",
                    "arm64-apple-macos15.0", "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    "-lPolyJobs", "-lPolyMetal", "-lPolyStorage", "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry",
                    "-lc++", "-lz", ROOT / "Scripts/Parity/studio.swift", "-o", run], check=True)
    with patch.dict(os.environ, {"HOME":str(out), "TMPDIR":str(out), "PATH":"/nonexistent"}, clear=True):
        before = json.loads(subprocess.check_output([cli,"blend","inspect",source]))
        control = "OBPower/location.X"
        variation = folder / "Update.blend"
        plan = folder / "change.json"
        plan.write_text(json.dumps(dict(sourceSHA256=before["sourceSHA256"], values={control:-0.615})))
        after = json.loads(subprocess.check_output([cli,"blend","edit",source,plan,variation]))
        assert before["sourceSHA256"] == digest(original) == digest(source)
        assert after["sourceSHA256"] == digest(variation) != digest(source)
        changed = {item["path"]:item["value"] for item in after["controls"]}
        assert abs(changed[control] + 0.615) < 1e-6
        subprocess.check_output([cli,"blend","convert",variation,folder/"Camera.macpoly","--accept-losses"])
        imported = json.loads((folder / "Camera.macpoly/scene.json").read_text())
        power = next(item for item in imported["objects"] if item["name"] == "Power")
        assert abs(power["transform"]["translation"][0]+0.615) < 1e-6
        edit(cli,folder)
    subprocess.run(["bash",ROOT/"Scripts/Parity/reel.sh",folder,config,"96"],check=True,cwd=ROOT)
    with patch.dict(os.environ, {"HOME":str(out), "TMPDIR":str(out), "PATH":"/nonexistent"}, clear=True):
        source = folder / "Matinee.macpoly"
        client = Client(cli)
        objects = client.run(source,Transaction().call("objects.list"))
        switch = next(item for item in objects.results[0]["objects"] if item["name"] == "Power")
        tx = Transaction("Revise the switch",document_id=objects.document_id,revision=objects.revision)
        tx.transform(UUID(switch["id"]),translation=(-0.44,1.772,0.37),scale=(1.9,1.18,1))
        preview = client.run(source,tx,preview=True)
        final = client.run(source,tx,output=folder/"Revised.macpoly")
        assert preview.semantic_hash == final.semantic_hash
        subprocess.run([run,folder],check=True)
    (folder/"Batch").rename(out/"Offline")
    folder.rename(out/"Disconnected")
    return dict(sourceSHA256=before["sourceSHA256"],variantSHA256=after["sourceSHA256"],
                updateHash=final.semantic_hash,profile=before["format"],pathLookup=False)


def render(out,cli):
    work = out / "Offline"
    env = {"HOME":str(work), "TMPDIR":str(work), "PATH":"/nonexistent"}
    assert not (out/"Author").exists()
    def deliver(*flags):
        child = subprocess.run([cli,"deliver",work/"job.json",*flags,"--json"],capture_output=True,
                               cwd=work,env=env,timeout=900)
        if child.returncode:
            raise RuntimeError(child.stdout.decode()[-1800:] + child.stderr.decode()[-600:])
        return json.loads(child.stdout)["result"]
    first = deliver()
    again = deliver("--resume")
    assert first["frames"] == again["reused"] == 36 and first["movies"] == 2 and first["reused"] == 0
    assert first["sourceHash"] == again["sourceHash"]
    unique = {}
    for name, n in [("Close",12),("Wide",24)]:
        movie = work / "Screening" / (name+".mp4")
        lines = subprocess.check_output(["ffmpeg","-v","error","-i",movie,"-f","framemd5","-"],text=True)
        hashes = [s.split(",")[-1].strip() for s in lines.splitlines() if not s.startswith("#")]
        unique[name] = len(set(hashes))
        assert len(hashes) == unique[name] == n
    return dict(distinctFrames=unique,reused=again["reused"],packedHash=again["sourceHash"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path)
    parser.add_argument("--config", choices=["Release","Debug"],default="Release")
    parser.add_argument("--only",choices=["prepare","render"])
    args = parser.parse_args()
    products = (Path(os.getenv("MACPOLY_DERIVED_DATA", ROOT/".build/DerivedData")) / "Build/Products" / args.config).resolve()
    out = args.output.resolve()
    if args.only != "render":
        out.mkdir()
        report = prepare(out,products,args.config)
        (out/"migration.json").write_text(json.dumps(report,indent=2))
    if args.only != "prepare":
        report = render(out,products/"macpoly")
        (out/"delivery.json").write_text(json.dumps(report,indent=2))
        print(report)


if __name__ == "__main__":
    main()
