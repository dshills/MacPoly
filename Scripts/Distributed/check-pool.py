"""End-to-end smoke test against a disposable job. Uses one real Metal GPU."""
from pathlib import Path
import json
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "Workers" / "Metal"))
from proof import worker, check

cli = Path(sys.argv[1]).resolve(strict=True)
src = Path(sys.argv[2]).resolve(strict=True)
driver = root / "Scripts" / "Distributed" / "transfer.py"
with tempfile.TemporaryDirectory(dir=root / ".build") as directory, worker(cli) as pair:
    d = Path(directory)
    plan = json.loads(src.read_bytes())
    check(plan["package"] == "Source.macpoly" and plan["generation"] == "Proof", "Use ProofScene's job.json")
    target = d / "job.json"
    shutil.copyfile(src, target)
    shutil.copytree(src.parent / "Source.macpoly", d / "Source.macpoly")

    def invoke(action, *args, ok=True):
        r = subprocess.run([cli, "distributed", action, target, sys.executable, driver, *args, pair],
                           capture_output=True, text=True, timeout=180)
        check((r.returncode == 0) == ok, r.stderr)
        if ok:
            return json.loads(r.stdout)

    review = invoke("check")
    invoke("run", "unapproved", ok=False)
    check(not list(d.glob(".Proof*")), "Invalid review wrote a journal")
    result = invoke("run", review["reviewID"])
    check(result["frames"] == review["frames"] and result["movies"] == 2, "Delivery incomplete")
    invoke("run", review["reviewID"], ok=False)
    resumed = invoke("resume", review["reviewID"])
    check(resumed["reused"] >= result["frames"], "Did not reuse receipts")
    print(json.dumps(resumed))
