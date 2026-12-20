#!/usr/bin/env python3
"""Q32 two-folder relative-remap comparison. CPU-only. No project scripts."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def main():
    scripts = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser()
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--cli", type=Path, default=scripts.parents[1]/".build/DerivedData/Build/Products/Release/macpoly")
    parser.add_argument("--output", type=Path, required=True)
    options = parser.parse_args()
    options.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="blend-remap-", dir=options.output.parent) as temp:
        base = Path(temp).resolve()
        root = base / "Project"
        source = root / "Author"
        publish = root / "Publish" / "Proofs"
        home = base / "Home"
        for folder in (source, publish, home):
            folder.mkdir(parents=True)
        canary = source / "unexpected-autoexec"
        native = dict(HOME=str(home), TMPDIR=str(base), PATH="/nonexistent")

        def run(*cmd, env, fail=False):
            proc = subprocess.run(cmd, env=env, text=True, capture_output=True, timeout=120)
            assert not canary.exists(), "Project script executed"
            if (proc.returncode == 0) == fail or (fail and proc.returncode not in (3, 4, 5)):
                raise RuntimeError(f"{cmd} returned {proc.returncode}\n{proc.stdout[-600:]}\n{proc.stderr[-600:]}")
            return proc.stderr if fail else proc.stdout

        def blender(mode):
            original = mode == "produce"
            script = "migration_blender.py" if original else "blend_remap_blender.py"
            run(options.blender, "-b", "--factory-startup", "--disable-autoexec", "-t", "1",
                "--python-exit-code", "1", "--python", scripts / script, "--", mode, source if original else root,
                env=dict(os.environ, HOME=str(home), OMP_NUM_THREADS="1"))

        def cli(*args, fail=False):
            message = run(options.cli.resolve(), "blend", *args, env=native, fail=fail)
            return message if fail else json.loads(message)

        blender("produce")
        blender("author")
        project = source / "links.blend"
        packed = source / "links-zstd.blend"
        image = next((source / "assets").glob("*.png"))
        originals = {p: p.read_bytes() for p in [project, packed, image, source / "library.blend"]}
        original = originals[project]
        inventory = cli("inspect", project)
        digest = inventory["sourceSHA256"]
        assert digest == hashlib.sha256(original).hexdigest()
        plan = base / "edits.json"
        copy = publish / "copy.blend"
        refused = []

        def edit(src, dest, values=None, directory=root, pin=None, reject=None):
            changes = dict(sourceSHA256=pin or cli("inspect", src)["sourceSHA256"], values=values or {})
            plan.write_text(json.dumps(changes))
            args = [] if directory is None else ["--relative-remap", directory]
            before = dest.read_bytes() if dest.exists() else None
            result = cli("edit", src, plan, dest, *args, fail=bool(reject))
            if reject:
                assert before == (dest.read_bytes() if dest.exists() else None) and result.strip()
                refused.append(reject)
                return
            assert result["sourceSHA256"] == hashlib.sha256(dest.read_bytes()).hexdigest()
            assert result["controls"] == cli("inspect", dest)["controls"]
            assert result["resources"] == inventory["resources"]
            return result["remappedPaths"]

        edit(project, copy, {"SCAlternate/frameEnd": 55}, directory=None, reject="no opt-in")
        edit(project, copy, pin="stale", reject="stale pin")
        edit(project, copy, directory=source, reject="narrow root")
        edit(project, base / "outside.blend", reject="outside destination")
        edit(source / "packed.blend", copy, reject="packed image")
        edit(source / "unsupported.blend", copy, reject="unsupported output reference")
        alias = root / "alias"
        alias.symlink_to(publish, target_is_directory=True)
        edit(project, alias / "redirect.blend", reject="symlink output")
        off = root / "missing"
        for asset in [image, source / "library.blend"]:
            asset.rename(off)
            edit(project, copy, reject="missing " + asset.suffix)
            asset.symlink_to(off)
            edit(project, copy, reject="symlink " + asset.suffix)
            asset.unlink()
            off.rename(asset)
        tag = ("//assets/" + image.name).encode()
        assert original.count(tag) == 1
        start = original.index(tag)
        (base / "other.png").write_bytes(image.read_bytes())
        for label, value in [("escape", "//../../other.png"), ("absolute", str(image)),
                             ("mid-path traversal", "//assets/../assets/" + image.name),
                             ("network", "///server/texture.png")]:
            changed = source / "unsafe.blend"
            changed.write_bytes(original[:start] + value.encode().ljust(1024, b"\0") + original[start+1024:])
            edit(changed, copy, reject=label)
        deep = root
        for index in range(105):
            deep = deep / "d"
        deep.mkdir(parents=True)
        long_root = root
        for index in range(4):
            long_root = long_root / (str(index) + "a" * 179)
        long_root.mkdir(parents=True)
        long_asset = long_root / "other.png"
        long_asset.write_bytes(image.read_bytes())
        long_path = ("//" + os.path.relpath(long_asset, source)).encode()
        assert len(long_path) < 1024 < len(os.path.relpath(long_asset, deep))
        changed.write_bytes(original[:start] + long_path.ljust(1024, b"\0") + original[start+1024:])
        edit(changed, deep / "copy.blend", reject="overlong field")

        paths = edit(project, copy)
        assert len(paths) == 2
        expected = bytearray(original)
        for path in paths:
            old, new = path["before"].encode(), path["after"].encode()
            assert original.count(old) == 1
            slot = original.index(old)
            expected[slot:slot+1024] = new.ljust(1024, b"\0")
        assert copy.read_bytes() == expected, "Unexpected write outside the two SDNA path fields"
        edit(project, copy, reject="overwrite")
        assert paths == edit(packed, publish / "edited.blend", {"SCAlternate/frameEnd": 55})
        edit(copy, source / "returned.blend")
        blender("check")
        result = json.loads((root / "reopened.json").read_text())
        assert result["copy"] == result["blender"]
        assert result["edited"] == dict(result["copy"], end=55)
        assert result["before"] == result["returned"]
        assert result["before"]["bones"] == 1 and result["before"]["action"] == "Travel"
        assert result["before"] == dict(result["copy"], paths=result["before"]["paths"])
        assert result["copy"]["paths"] == sorted(item["after"] for item in paths)
        assert all(p.read_bytes() == data for p, data in originals.items()) and not canary.exists()
        # The canary includes the temporary directory. Its digest has already
        # been checked across every reopen, so omit it from repeatable output.
        for key in ["before", "blender", "copy", "edited", "returned"]:
            result[key].pop("script")
        result.update(changes=paths, refused=refused, originalsIntact=True, scriptExecuted=False, scriptPreserved=True)
        options.output.write_text(json.dumps(result, sort_keys=True, indent=2)+"\n")


if __name__ == "__main__":
    main()
