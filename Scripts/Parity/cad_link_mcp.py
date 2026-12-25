"""Verify a disposable Argento II review through the stock MacPoly stdio transport."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time


def run(server, source, output, accepted, controls, finish_part, studio):
    sequence = 0

    def request(method, **params):
        nonlocal sequence
        sequence += 1
        server.stdin.write(json.dumps(dict(jsonrpc="2.0", id=sequence, method=method, params=params)) + "\n")
        server.stdin.flush()
        reply = json.loads(server.stdout.readline())
        if reply.get("id") != sequence or "result" not in reply:
            raise RuntimeError(str(reply)[:500])
        return reply["result"]

    def call(tool, **args):
        start = time.monotonic()
        result = request("tools/call", name=tool, arguments=args)
        text = result["content"][0]["text"]
        if result.get("isError"):
            raise RuntimeError(f"{tool} failed: {text[:500]}")
        print(tool, round(time.monotonic() - start, 3), "s", flush=True)
        return json.loads(text)

    request("initialize", protocolVersion="2025-03-26", capabilities={},
            clientInfo=dict(name="cad-link-probe", version="1"))
    tools = {t["name"] for t in request("tools/list")["tools"]}
    assert all("cad_link_" + t in tools for t in ("load", "refresh", "status", "finish", "sculpt", "return"))
    call("scene_new", template="empty")
    assembly = call("cad_link_load", path=str(source))
    print(len(assembly["parts"]), "parts,", assembly["frameCount"], "frames")
    assert not call("cad_link_refresh", path=str(source))["changed"]
    fixed = next(t for t in assembly["parts"] if not t["editable"] and (not finish_part or t["name"] == finish_part))
    pad = next(t for t in assembly["parts"] if t.get("limitMM", 0) >= 1.5)
    call("cad_link_finish", id=fixed["id"], metallic=0.67, color=[0.14, 0.51, 0.56])
    if controls:
        assert pad["controlsMM"] == [0] * 4
        call("cad_link_sculpt", id=pad["id"], controlsMM=controls)
        current = call("cad_link_status")
        assert next(p for p in current["parts"] if p["id"] == pad["id"])["controlsMM"] == controls
    else:
        call("cad_link_sculpt", id=pad["id"], amountMM=1.5)
    review = output / "Review.cadreturn"
    call("cad_link_return", path=str(review))
    edits = {e["id"]: e for e in json.loads(review.read_bytes())["edits"]}
    assert set(edits) == {fixed["id"], pad["id"]}
    assert "positions" not in edits[fixed["id"]] and "finish" not in edits[pad["id"]]
    original = next(t for t in json.loads(source.read_bytes())["parts"] if t["id"].lower() == pad["id"].lower())
    mask = original["sculpt"]
    def offset(vertex):
        if controls:
            return sum(mm * mask["basis"][4 * vertex + j] for j, mm in enumerate(controls))
        return 1.5 * mask["weights"][vertex]

    expected = [v + offset(i // 3) * mask["axis"][i % 3]
                for i, v in enumerate(original["positions"])]
    actual = edits[pad["id"]]["positions"]
    assert len(expected) == len(actual) and all(abs(a-b) < 1e-8 for a, b in zip(expected, actual))
    if studio:
        call("cad_link_studio", view=studio)
        staged = output / "Staged.cadreturn"
        call("cad_link_return", path=str(staged))
        assert review.read_bytes() == staged.read_bytes()
    project = output / "Argento.macpoly"
    call("scene_save", path=str(project))
    call("scene_open", path=str(project))
    second = output / "Reopened.cadreturn"
    call("cad_link_return", path=str(second))
    assert review.read_bytes() == second.read_bytes()
    print("Stable review", hashlib.sha256(review.read_bytes()).hexdigest())
    if accepted:
        call("cad_link_refresh", path=str(accepted))
        receipt = output / "After.cadreturn"
        call("cad_link_return", path=str(receipt))
        assert not json.loads(receipt.read_bytes())["edits"]
        print("No residual edits after acceptance")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path, help="New directory")
    parser.add_argument("--accepted", type=Path)
    parser.add_argument("--studio", choices=("hero", "square", "profile"),
                        help="Stage the product and check that the review is byte-identical")
    parser.add_argument("--finish-part", help="Name of a fixed part for the finish test")
    parser.add_argument("--controls-mm", type=float, nargs=4, metavar=("LL", "LR", "UL", "UR"))
    parser.add_argument("--cli", type=Path, default=Path(".build/DD/Build/Products/Debug/macpoly"))
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir()
    source = root / "Assembly.cadlink"
    shutil.copyfile(args.source, source)
    accepted = root / "Updated.cadlink" if args.accepted else None
    if accepted:
        shutil.copyfile(args.accepted, accepted)
    with subprocess.Popen([args.cli.resolve(), "mcp", "--all-tools"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as server:
        run(server, source, root, accepted, args.controls_mm, args.finish_part, args.studio)
