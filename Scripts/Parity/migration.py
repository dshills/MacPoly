#!/usr/bin/env python3
"""Q32 independently inspect, edit, re-open, and verify native Blender copies."""
import argparse
import gzip
import hashlib
import json
import os
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory


def main():
    here = Path(__file__).resolve()
    repo = here.parents[2]
    args = argparse.ArgumentParser()
    args.add_argument("--products", type=Path, default=repo / ".build/DerivedData/Build/Products/Release")
    args.add_argument("--cli", type=Path)
    args.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args.add_argument("--output", type=Path, required=True)
    args.add_argument("--verify", type=Path, help="Prebuilt migration_verify.swift runner")
    options = args.parse_args()
    products = options.products.resolve()
    cli = options.cli.resolve() if options.cli else products / "macpoly"
    options.output.parent.mkdir(parents=True,exist_ok=True)

    with TemporaryDirectory(prefix="migration-",dir=options.output.parent) as tmp:
        root = Path(tmp).resolve()
        home = root / "home"
        home.mkdir()
        native_env = dict(HOME=str(home), TMPDIR=str(root), PATH="/nonexistent")
        canary = root / "unexpected-autoexec"

        def run(*command,env=None,fail=False):
            p = subprocess.run(command,capture_output=True,timeout=180,text=True,env=env)
            assert not canary.exists(), "Project code was executed!"
            if (p.returncode == 0) == fail:
                raise RuntimeError(f"{command} returned {p.returncode}\n{p.stdout[-1500:]}\n{p.stderr[-1500:]}")
            return p.stderr if fail else p.stdout

        def blender(mode):
            run(options.blender,"-b","--factory-startup","--disable-autoexec","-t","1",
                "--python-exit-code","1","--python",here.with_name("migration_blender.py"),
                "--",mode,root,env=dict(os.environ,HOME=str(home)))

        def native(*command,fail=False):
            msg = run(cli,"blend",*command,env=native_env,fail=fail)
            return msg if fail else json.loads(msg)

        verify = options.verify.resolve() if options.verify else root / "verify"
        if not options.verify:
            run("xcrun","swiftc","-parse-as-library","-target","arm64-apple-macos15.0",
                "-swift-version","6","-module-cache-path",root / "cache","-I",products,
                "-I",repo / "Sources/PolyGeometry/include","-L",products,"-lPolyStorage",
                "-lPolyEvaluation","-lPolyCore","-lPolyGeometry","-lc++","-lz",
                here.with_name("migration_verify.swift"),"-o",verify)
        blender("produce")
        source = root / "source.blend"
        original = source.read_bytes()
        inventory = native("inspect",source)
        digest = hashlib.sha256(original).hexdigest()
        assert inventory["sourceSHA256"] == digest and inventory["conversionLosses"]
        assert all(any(r["id"] == key for r in inventory["resources"])
                   for key in ["SCStage","SCAlternate","OBLinkedRig","NTSignal","ACTravel","TXinert.py"])
        packed = root / "gzip.blend"
        packed.write_bytes(gzip.compress(original))
        assert native("inspect",packed)["controls"] == inventory["controls"]
        compressed = root / "compressed.blend"
        zstd = native("inspect",compressed)
        assert zstd["compression"] == "zstd" and zstd["controls"] == inventory["controls"]
        packed_digest = hashlib.sha256(compressed.read_bytes()).hexdigest()
        assert zstd["sourceSHA256"] == packed_digest

        invalid = root / "future.blend"
        invalid.write_bytes(original.replace(b"v0503",b"v0600",1))
        assert "Unsupported Blender version" in native("inspect",invalid,fail=True)
        invalid.write_bytes(original[:-8])
        native("inspect",invalid,fail=True)
        native("convert",source,root / "loss.macpoly",fail=True)
        assert not (root / "loss.macpoly").exists()
        native("convert",root / "editable.blend",root / "editable.macpoly")
        change = root / "edits.json"
        target = root / "edited.blend"
        values = {"OBController/modifier/Refine/levels":2, "OBController/modifier/Refine/renderLevels":2,
                  "SCAlternate/frameEnd":55, "NTSignal/node/Drive/value":0.75,
                  "ACTravel/location[0]@11.0":5}
        for invalid_hash, bad_values in [("stale",values),(digest,{"unexpected":0}),
                                         (digest,{"OBController/modifier/Refine/levels":1000})]:
            change.write_text(json.dumps(dict(sourceSHA256=invalid_hash,values=bad_values)))
            native("edit",source,change,target,fail=True)
            assert not target.exists()
        change.write_text(json.dumps(dict(sourceSHA256=digest,values=values)))
        native("edit",source,change,target)
        edited = target.read_bytes()
        assert len(edited) == len(original)
        changed = [i for i,(a,b) in enumerate(zip(original,edited)) if a!=b]
        assert 0 < len(changed) <= 24
        native("edit",source,change,target,fail=True)
        native("edit",source,change,source,fail=True)
        assert target.read_bytes() == edited and source.read_bytes() == original

        compressed_target = root / "compressed-edited.blend"
        change.write_text(json.dumps(dict(sourceSHA256=packed_digest,values=values)))
        native("edit",compressed,change,compressed_target)
        assert hashlib.sha256(compressed.read_bytes()).hexdigest() == packed_digest
        reopened = native("inspect",compressed_target)
        assert reopened["controls"] == native("inspect",target)["controls"]
        assert compressed_target.read_bytes().startswith(b"BLENDER")

        # A broken direct link cannot trigger a fallback path or modify output.
        library = root / "library.blend"
        off = root / "offline.blend"
        library.rename(off)
        assert native("inspect",target)["resources"]
        native("convert",target,root / "blocked.macpoly","--accept-losses","--library-root",root,fail=True)
        assert not (root / "blocked.macpoly").exists()
        library.symlink_to(off)
        native("convert",target,root / "blocked.macpoly","--accept-losses","--library-root",root,fail=True)
        library.unlink()
        off.rename(library)
        result = dict(schema=inventory["schemaSHA256"],blenderProfile=inventory["format"],
                      zstd="decoded and edited",changedBytes=len(changed),sourcePreserved=True,
                      scriptExecuted=False,resourceCount=len(inventory["resources"]),checks={})
        for name,expected in [("source",(26,0.25,2,40)),("edited",(98,0.75,5,55)),("returned",(386,0.375,5,55))]:
            blender(name)
            measured = json.loads((root/(name+".json")).read_text())
            expected_values = (measured["vertices"],measured["signal"],measured["location"][0],measured["end"])
            assert expected_values == expected and measured["shared"] and measured["linkedRig"]
            package = root / (name+".macpoly")
            project = root / (name+".blend")
            native("convert",project,package,"--accept-losses","--library-root",root)
            data = json.loads(run(verify,package,env=native_env))
            assert data["cageVertices"] == 8 and data["activeScene"] == "Stage"
            assert data["scenes"] == ["Alternate","Stage"] and data["linkedJoints"] == measured["bones"] == 1
            assert data["materialGroup"] == "Signal" and data["action"] == measured["action"]
            assert data["vertices"] == measured["vertices"] and data["signal"] == measured["signal"]
            error = max(abs(x-y) for x,y in zip(data["samples"],measured["samples"],strict=True))
            assert error < 1e-5,(data,measured)
            result["checks"][name] = dict(native=data,maxActionErrorMeters=error,alternateEnd=measured["end"])
        assert source.read_bytes() == original and not canary.exists()
        options.output.write_text(json.dumps(result,sort_keys=True,indent=2)+"\n")


if __name__ == "__main__":
    main()
