"""Try every registered writer with a portable linked shot, withholding library approval."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile


def probe(binary, scene):
    def run(*args):
        child = subprocess.run([binary, "exchange", *args, "--json"], capture_output=True, timeout=90)
        if child.returncode < 0:
            raise RuntimeError(child.stderr.decode(errors="replace"))
        result = json.loads(child.stdout)
        assert child.returncode == result["exitCode"]
        return result

    profiles = run("profiles")["result"]["profiles"]
    output = {}
    marker = b"Preserve the old export"
    with tempfile.TemporaryDirectory() as temp:
        for profile in profiles:
            if profile["direction"] != "write":
                continue
            suffix = profile["format"]
            preview = run("preflight", scene, "--format", suffix)
            report = preview["result"]["report"]
            losses = sorted(set(item["code"] for item in report["losses"]))
            if preview["exitCode"] == 0:
                assert "hierarchy" in losses and any(
                    "Library links and local overrides" in loss["affectedEntities"]
                    for loss in report["losses"] if loss["code"] == "hierarchy"
                ), (suffix, losses)
            else:
                assert report["errors"], (suffix, preview)
            path = Path(temp) / ("Shot." + suffix)
            path.write_bytes(marker)
            approved = [code for code in losses if code != "hierarchy"]
            flags = ["--allow-loss", ",".join(approved)] if approved else []
            result = run("export", scene, "--format", suffix, "--overwrite", "--output", path, *flags)
            assert result["exitCode"] != 0 and result["outputs"] == [], (suffix, result)
            assert result["documentHash"] == preview["documentHash"]
            assert sorted(Path(temp).iterdir()) == [path] and path.read_bytes() == marker, suffix
            output[suffix] = dict(losses=losses, blocked=bool(preview["exitCode"]),
                                  errors=report["errors"], preserved=True)
            path.unlink()
    assert len(output) == len(profiles) // 2 and len(output) >= 13
    return output


if __name__ == "__main__":
    print(json.dumps(probe(*sys.argv[1:]), indent=2))
