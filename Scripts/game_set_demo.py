#!/usr/bin/env python3
"""One sentence in, a matching game set in a saved project out, with pictures and the game check's result.

    game_set_demo.py path/to/macpoly folder "a cozy pirate island" [--look storybook|clean|tale] [--width 1600]

Runs a macpoly of its own, without the app, an account or a network. The pictures need graphics.
Writes look-storybook.png, look-clean.png, look-tale.png, set.macpoly, set.png and result.json.
Ends with 0 only when the set fits its look, passes the game check and is the same after opening it again.
"""
import argparse
import base64
import json
import subprocess
from pathlib import Path


class Helper:
    def __init__(self, program):
        self.process = subprocess.Popen([program, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.count = 0
        self.ask("initialize", protocolVersion="2025-06-18", capabilities={}, clientInfo={"name": "game-set-demo", "version": "1"})

    def ask(self, method, **settings):
        self.count += 1
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.count, "method": method, "params": settings}) + "\n")
        self.process.stdin.flush()
        while line := self.process.stdout.readline():
            reply = json.loads(line)
            if reply.get("id") == self.count:
                return reply
        raise SystemExit("macpoly ended.")

    def call(self, tool, **settings):
        reply = self.ask("tools/call", name=tool, arguments=settings)
        content = reply.get("result", {}).get("content", [])
        if "error" in reply or reply["result"].get("isError"):
            raise SystemExit(f"{tool}: {(content[0].get('text') if content else json.dumps(reply))[:1500]}")
        return content

    def read(self, tool, **settings):
        return json.loads(self.call(tool, **settings)[0]["text"])

    def close(self):
        self.process.stdin.close()
        self.process.wait()


def main():
    options = argparse.ArgumentParser()
    options.add_argument("macpoly"), options.add_argument("folder", type=Path), options.add_argument("game")
    options.add_argument("--look", choices=["storybook", "clean", "tale"], default="storybook"), options.add_argument("--width", type=int, default=1600)
    given = options.parse_args()
    folder = given.folder.resolve()
    project = folder / "set.macpoly"
    if project.exists():
        raise SystemExit(f"{project} is there already. Choose another folder.")
    folder.mkdir(parents=True, exist_ok=True)

    helper = Helper(given.macpoly)
    helper.call("scene_new", template="empty")
    name = None
    for part in helper.call("game_set_looks", game=given.game, width=960):
        if part["type"] == "image":
            (folder / f"look-{name}.png").write_bytes(base64.b64decode(part["data"]))
        elif "(look: " in part["text"][-20:]:
            name = part["text"].split("(look: ")[1].rstrip(")")
    print("three looks drawn", flush=True)

    made = helper.read("game_set_build", game=given.game, look=given.look, island=True)
    pieces = [o["id"] for o in made["objects"]]
    helper.call("scene_save", path=str(project))
    print("project saved", flush=True)
    helper.call("render_frame", outputPath=str(folder / "set.png"), width=given.width, height=given.width * 9 // 16, viewLight="goldenHour", includeBase64Image=False)
    helper.close()

    helper = Helper(given.macpoly)
    helper.call("scene_open", path=str(project))
    again = helper.read("game_set_check", objects=pieces)
    helper.close()

    same = [(f["id"], f["triangles"], f["fits"]) for f in again["fit"]] == [(f["id"], f["triangles"], f["fits"]) for f in made["fit"]] and again["look"] == made["look"]
    check = made["gameCheck"]
    (folder / "result.json").write_text(json.dumps(made, indent=1, ensure_ascii=False))
    print(f"\"{given.game}\" in {made['look']['name']}:")
    for piece in made["fit"]:
        print(f"  {piece['name']}: {piece['triangles']} of {piece['budget']} triangles, {'fits' if piece['fits'] else '; '.join(piece['problems'])}")
    print("fits the look:", made["allFit"], "| game check:", "ready" if check.get("ready") else json.dumps(check.get("problems"))[:1500], "| after opening again:", "the same" if same else "DIFFERENT")
    raise SystemExit(0 if made["allFit"] and check.get("ready") and same else 1)


main()
