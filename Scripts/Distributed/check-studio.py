"""Exercise native service, MCP stdio and a generated script with a disposable Metal worker or an explicit GPU test pair."""
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import uuid

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "Workers" / "Metal"))
from proof import worker, check

cli, operator, src = (Path(arg).resolve(strict=True) for arg in sys.argv[1:4])
uhd = "--uhd" in sys.argv
if uhd:
    check("--rtx" in sys.argv and "--mixed" not in sys.argv, "Use --uhd with a single RTX worker")
check(cli.parent.name == "Debug", "Use Debug products with isolated test support")
check(src.name == "job.json" and json.loads(src.read_bytes())["package"] == "Source.macpoly", "Use ProofScene")


def run(argv, stdin="", **kwargs):
    return subprocess.run(argv, text=True, input=stdin, timeout=90, capture_output=True, env=env, **kwargs)


def native(tool, args, reject=None):
    r = run([operator, tool], json.dumps(args))
    if reject:
        check(r.returncode and reject in r.stderr, str(r))
        return
    check(not r.returncode, r.stderr)
    return json.loads(r.stdout)


def mcp(tool, args, reject=None):
    requests = [("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                    clientInfo=dict(name="Distributed QA", version="1"))),
                ("tools/call", dict(name=tool, arguments=args))]
    wire = "".join(json.dumps(dict(jsonrpc="2.0", id=i, method=m, params=p)) + "\n"
                   for i, (m, p) in enumerate(requests, 1))
    r = run([cli, "mcp", "--all-tools"], wire)
    replies = [json.loads(line) for line in r.stdout.splitlines()]
    check(not r.returncode and len(replies) >= 2, str(r))
    reply = next(item["result"] for item in replies if item.get("id") == 2)
    text = reply["content"][0]["text"]
    if reject:
        check(reply.get("isError") and reject in text, text)
        return
    check(not reply.get("isError"), text)
    return json.loads(text)


def script(tool, args, reject=None, preview=False, dirty=False):
    names = dict(workerIDs="worker_ids", reviewID="review_id", submissionID="submission_id", jobID="job_id", includeLocal="include_local")
    settings = {names.get(k, k): v for k, v in args.items()}
    sample = directory / "client.py"
    result = directory / "result.json"
    edit = 'scene.add("Staged", "cube")' if dirty else "pass"
    sample.write_text(f'''import json, macpoly
with macpoly.script("Network QA", needs=["tools.run","document.edit"]) as scene:
    {edit}
    result = scene.tools.{tool}(**{settings!r}).result
    with open({str(result)!r}, "w") as output:
        json.dump(result, output)
''')
    mode = ["--preview"] if preview else ["--output", directory / (uuid.uuid4().hex + ".macpoly")]
    r = run([cli, "script", "run", sample, "--libraries", root / "Scripts", "--allow", "tools.run,document.edit",
             "--json", "--files", directory, *mode])
    if reject:
        check(r.returncode and reject in (r.stderr + r.stdout), str(r))
        return
    check(not r.returncode, str(r))
    return json.loads(result.read_text())


def snapshots(parent):
    return {str(f.relative_to(parent)): hashlib.sha256(f.read_bytes()).hexdigest()
            for f in parent.rglob("*") if f.is_file()}


with tempfile.TemporaryDirectory(dir=root / ".build") as temp, ExitStack() as stack:
    directory = Path(temp)
    env = dict(os.environ, MACPOLY_DISTRIBUTED_TEST_ROOT=str(directory / "host"),
               MACPOLY_DISTRIBUTED_TEST_CLI=str(cli))
    # Only supply a private pairing for the disposable test scene.
    pairs = []
    if "--rtx" in sys.argv:
        pairs.append(Path(sys.argv[sys.argv.index("--rtx") + 1]).resolve(strict=True))
        check(json.loads(pairs[0].read_bytes()).get("backend") == "cudaOptix", "Use an RTX pairing")
    if not pairs or "--mixed" in sys.argv:
        pairs.append(stack.enter_context(worker(cli)))
    peers = []
    for pair in pairs:
        trust = dict(action="previewPair", path=str(pair))
        peer = native("render_workers", trust)
        trust.update(action="pair", fingerprint="incorrect")
        native("render_workers", trust, "REVIEW_CHANGED")
        trust.update(fingerprint=peer["fingerprint"])
        native("render_workers", trust)
        peers.append(peer)
    peers.sort(key=lambda value: value["id"])
    ids = [p["id"] for p in peers]
    backend = "mixed" if len(peers) > 1 else peers[0]["backend"]
    print("Testing", backend, ids, flush=True)
    reference = None
    if "--panel" in sys.argv:
        folder = directory / "panel"
        folder.mkdir()
        shutil.copyfile(src, folder / "job.json")
        shutil.copytree(src.parent / "Source.macpoly", folder / "Source.macpoly")
        subprocess.run([operator.with_name("panel"), folder / "job.json", *ids], check=True,
                       timeout=260 if uhd else 100, env=env)
        reference = {k: v for k, v in snapshots(folder / "Proof").items() if k.endswith(".png")}
        check(reference, "The panel did not publish the fixture")
    if "--ui" in sys.argv:
        folder = directory / "ui"
        folder.mkdir()
        shutil.copyfile(src, folder / "job.json")
        shutil.copytree(src.parent / "Source.macpoly", folder / "Source.macpoly")
        subprocess.run(["xcodebuild", "test-without-building", "-project", "MacPoly.xcodeproj",
                        "-scheme", "MacPoly-UI", "-configuration", "Debug", "-derivedDataPath", ".build/DistributedUI",
                        "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "MACPOLY_BUNDLE_SUFFIX=.uitests",
                        "-destination", "platform=macOS,arch=arm64",
                        "-only-testing:MacPolyUITests/MacPolyUITests/testRenderNetworkRequiresSelectedWorker"],
                       env=dict(os.environ, TEST_RUNNER_MACPOLY_RENDER_FIXTURE=str(directory)),
                       cwd=root, check=True, timeout=240)
        reference = {k: v for k, v in snapshots(folder / "Proof").items() if k.endswith(".png")}
        check(reference, "The UI did not publish the fixture")
    for call in (native, mcp, script):
        folder = directory / call.__name__
        folder.mkdir()
        job = folder / "job.json"
        shutil.copyfile(src, job)
        package = folder / "Source.macpoly"
        shutil.copytree(src.parent / package.name, package)
        original = snapshots(package)
        check(call("render_workers", dict(action="list"))["workers"] == peers, "Worker mismatch")
        args = dict(action="check", path=str(job), workerIDs=ids, backend=backend, mode="single" if len(ids) == 1 else "pool")
        if uhd:
            below = json.loads(job.read_bytes())
            check((below["width"], below["height"], below["tracing"]["samplesPerPixel"]) == (3840, 2160, 4),
                  "Expected the four-sample UHD fixture")
            below["tracing"]["samplesPerPixel"] = 3
            refused = folder / "below-minimum.json"
            refused.write_text(json.dumps(below))
            call("render_dispatch", dict(args, path=str(refused)), "UNSUPPORTED_FEATURE")
        call("render_dispatch", dict(args, backend="cudaOptix" if backend == "metal" else "metal"), "UNSUPPORTED_FEATURE")
        call("render_dispatch", dict(args, includeLocal=True), "INVALID_REQUEST")
        if call == script:
            script("render_dispatch", args, "regular script", preview=True)
            script("render_dispatch", args, "clean script", dirty=True)
        review = call("render_dispatch", args)
        for index, shot in enumerate(["Hold", "Slide"]):
            device = peers[index % len(peers)]
            check(review["assignment"][shot] == device["id"] and
                  review["backends"][shot] == device["backend"], "Unreviewed backend assignment")
        args.update(action="submit", reviewID="stale")
        call("render_dispatch", args, "REVIEW_CHANGED")
        args.update(reviewID=review["reviewID"])
        if call != native:
            call("render_dispatch", args, "NOT_PERMITTED")
            native("render_dispatch", dict(args, action="grant", audience=call.__name__))
        check(not list(folder.glob(".Proof*")), "Transfer started without authorization")
        queued = call("render_dispatch", args)
        status = dict(action="status", jobID=queued["jobID"], path=str(job))
        call("render_jobs", dict(status, action="pause"))
        for _ in range(100):
            paused = call("render_jobs", status)
            if paused["state"] == "paused":
                break
            time.sleep(0.1)
        check(paused["state"] == "paused", str(paused))
        cancelled = call("render_jobs", dict(status, action="cancel"))
        check(cancelled["state"] == "cancelled", str(cancelled))
        call("render_jobs", dict(status, action="resume"))
        for _ in range(960 if uhd else 180):
            current = call("render_jobs", status)
            if current["state"] not in ("queued", "running"):
                break
            time.sleep(0.25)
        check(current["state"] == "complete" and current["committed"] == review["frames"], str(current))
        check(call("render_dispatch", args)["jobID"] == queued["jobID"], "Duplicate submission")
        if call != native:
            call("render_dispatch", dict(args, submissionID="different"), "NOT_PERMITTED")
        check(snapshots(package) == original, "Source was changed")
        receipts = [json.loads(f.read_bytes()) for f in (folder / ".Proof.distributed").glob("*.receipt")]
        check(len(receipts) == review["frames"], "Missing frame receipts")
        for receipt in receipts:
            lease = receipt["lease"]
            check(review["assignment"][lease["frame"]["shot"]] == lease["workerID"], "Wrong worker")
        images = {k: v for k, v in snapshots(folder / "Proof").items() if k.endswith(".png")}
        check(len(images) == review["frames"] and (reference is None or images == reference), str(images))
        reference = images
        print(call.__name__, current, flush=True)
    native("render_workers", dict(action="revoke", workerID=peer["id"]))
    native("render_dispatch", args, "NOT_PAIRED")
