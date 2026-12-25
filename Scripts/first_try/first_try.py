#!/usr/bin/env python3
"""How often does an agent build a usable asset on its first try? Ten briefs, measured on the finished file.

    first_try.py briefs                    the words for each asset, as JSON
    first_try.py score folder [--json]     scores folder/crate.glb, folder/mug.glb and so on
    first_try.py prove path/to/macpoly     builds good and broken versions of all ten and checks that the scorer tells them apart

Nothing here needs an account or graphics. An asset counts only when every check passes.
"""
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import briefs
import measure


def score(path):
    try:
        results = briefs.score(path.stem, measure.Asset(path))
    except Exception as problem:  # Whatever an agent leaves behind, a file that cannot be read is not usable.
        results = [{"check": "can be read", "passed": False, "found": str(problem) or type(problem).__name__}]
    return {"asset": path.stem, "passed": all(r["passed"] for r in results), "checks": results}


class Helper:
    """One new project in a macpoly of its own, without the app."""
    def __init__(self, program):
        self.process = subprocess.Popen([program, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.count = 0
        self.ask("initialize", protocolVersion="2025-06-18", capabilities={}, clientInfo={"name": "first-try", "version": "1"})

    def ask(self, method, **settings):
        self.count += 1
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.count, "method": method, "params": settings}) + "\n")
        self.process.stdin.flush()
        while line := self.process.stdout.readline():
            reply = json.loads(line)
            if reply.get("id") == self.count:
                return reply
        raise RuntimeError("macpoly ended.")

    def call(self, tool, **settings):
        reply = self.ask("tools/call", name=tool, arguments=settings)
        text = reply.get("result", {}).get("content", [{}])[0].get("text", json.dumps(reply))
        if "error" in reply or reply["result"].get("isError"):
            raise RuntimeError(f"{tool}: {text[:600]}")
        return text

    def __enter__(self): return self

    def __exit__(self, *_):
        self.process.stdin.close()
        self.process.wait()


def build(program, steps, path):
    with Helper(program) as helper:
        # A new project starts with a cube, a light and a camera.
        objects = json.loads(helper.call("build_steps", label="Look", steps=[{"op": "objects.list"}]))["results"][0]["objects"]
        if objects:
            helper.call("build_steps", label="Clear", steps=[{"op": "object.remove", "ids": [o["id"] for o in objects]}])
        helper.call("build_steps", label="Build", steps=steps)
        helper.call("export_glb", outputPath=str(path), allowLoss=["all"])


def prove(program):
    import references
    wrong, waiting, tried, started = [], [], 0, time.time()
    with tempfile.TemporaryDirectory() as folder:
        for name in briefs.BRIEFS:
            good = references.GOOD[name]
            for i, (steps, notices) in enumerate([*((steps, None) for steps in good), *references.BROKEN[name]]):
                path = Path(folder) / str(i) / f"{name}.glb"
                path.parent.mkdir(exist_ok=True)
                known = references.WAITING.get((name, i))
                try:
                    build(program, steps, path)
                except RuntimeError as problem:
                    if known:
                        waiting.append(f"{name} {i} waits: {known}")
                        continue
                    tried += 1
                    wrong.append(f"{name} {i} was not built: {problem}")
                    continue
                tried += 1
                if known: waiting.append(f"{name} {i} is built now. Take it out of WAITING.")
                result = score(path)
                failed = [f"{c['check']} ({c['found']})" for c in result["checks"] if not c["passed"]]
                if (i < len(good)) != result["passed"] or (notices and not any(f.startswith(notices + " (") for f in failed)):
                    wrong.append(f"{name} {i}, should fail on {notices or 'nothing'}: {'; '.join(failed) or 'passed'}")
            print(name, "done", flush=True)
    print(*wrong, *waiting, sep="\n")
    print(f"{tried - len(wrong)} of {tried} told apart, {time.time() - started:.0f} s")
    return not wrong


def main():
    kind, *rest = sys.argv[1:] or ["help"]
    if kind == "briefs":
        print(json.dumps({name: briefs.words(name) for name in briefs.BRIEFS}, indent=1))
    elif kind == "score" and rest:
        results = [score(Path(rest[0]) / f"{name}.glb") for name in briefs.BRIEFS]
        if "--json" in rest:
            print(json.dumps(results, indent=1))
        else:
            for r in results:
                print(f"{'usable ' if r['passed'] else 'not yet'}  {r['asset']}")
                for c in r["checks"]:
                    if not c["passed"]:
                        print(f"           {c['check']}: {c['found']}")
            print(f"{sum(r['passed'] for r in results)} of {len(results)} usable")
    elif kind == "prove" and rest:
        sys.exit(not prove(rest[0]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
