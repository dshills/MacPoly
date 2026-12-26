"""Discover ready characters and try one in a fresh local MacPoly process."""
import argparse
import json
import os
from pathlib import Path
import subprocess


def recipes(tools):
    """Derive the available starting points from this binary's tool schemas."""
    def choices(tool, key):
        return tools.get(tool, {}).get(key, {}).get("enum", [])

    for build in choices("character_add", "build"):
        yield f"make a {build} figure walk", [
            ("character_add", dict(name="Alex", build=build, moves=["walk"], style="natural"))]
    if "anime" in choices("character_add", "faceStyle"):
        for face in choices("character_face", "preset"):
            yield f"give Alex a {face} face", [
                ("character_add", dict(name="Alex", faceStyle="anime", detail="medium", moves=["idle"])),
                ("character_face", dict(character="Alex", preset=face))]
    for animal in choices("animal_add", "animal"):
        yield f"make a {animal} trot", [
            ("animal_add", dict(name="Pip", animal=animal, moves=["trot"]))]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("prompt", nargs="?", help="A phrase from the list, or a unique part of one")
    parser.add_argument("--cli", default=os.getenv("MACPOLY_BIN", "macpoly"))
    parser.add_argument("--save", type=Path, help="Build, check motion and save a new .macpoly file")
    args = parser.parse_args()
    if args.save and (args.save.suffix != ".macpoly" or args.save.exists() or args.save.is_symlink()):
        parser.error("Choose a new path ending in .macpoly.")
    with subprocess.Popen([args.cli, "mcp", "--all-tools"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as proc:
        number = 0

        def request(method, **params):
            nonlocal number
            number += 1
            data = dict(jsonrpc="2.0", id=number, method=method, params=params)
            print(json.dumps(data), file=proc.stdin, flush=True)
            response = json.loads(proc.stdout.readline())
            if response.get("id") != number or "error" in response:
                raise RuntimeError(str(response)[:500])
            return response["result"]

        def call(tool, **arguments):
            result = request("tools/call", name=tool, arguments=arguments)
            reply = result["content"][0]["text"]
            if result.get("isError"):
                raise RuntimeError(f"{tool} failed. {reply[:500]}")
            return json.loads(reply) if reply.startswith("{") else reply

        request("initialize", protocolVersion="2025-03-26", capabilities={},
                clientInfo=dict(name="presets", version="1"))
        tools = {t["name"]: t["inputSchema"]["properties"] for t in request("tools/list")["tools"]}
        options = dict(recipes(tools))
        matching = [q for q in options if (args.prompt or "").casefold() in q.casefold()]
        if not matching:
            parser.error("No matching preset in this build. Omit the prompt to see all choices.")
        if len(matching) != 1 or not args.prompt:
            print(*matching, sep="\n")
            if args.save:
                parser.error("Choose a single preset to save.")
            return
        steps = options[matching[0]]
        print(json.dumps(steps, indent=2))
        if args.save:
            call("scene_new", template="empty")
            for tool, settings in steps:
                result = call(tool, **settings)
                if tool.endswith("_add"):
                    clip = result["clips"][0]["clip"]
            call("animation_clip", clip=clip, activate=True)
            report = call("motion_check", skeleton=steps[0][1]["name"])
            print(json.dumps(report, indent=2))
            if not report["ok"]:
                raise SystemExit("Motion check failed. No file was saved.")
            call("scene_save", path=str(args.save.absolute()))


if __name__ == "__main__":
    main()
