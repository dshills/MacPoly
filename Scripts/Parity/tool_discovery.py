"""Measure first choices and warm end-to-end tools_find latency over MacPoly's local MCP transport.

Run the same file against each build. Optional --render follows the discovered
scene_open and render_frame routes through tools_run, using a bundled example.
"""
import argparse
import json
import statistics
import subprocess
import time
from pathlib import Path


# Each expected name is an existing tool in the original catalog. Keep this list
# fixed when comparing versions, even if later versions add more tools.
CASES = {
    "Lighting and pictures": [
        ("make the shadows softer", "light_edit"),
        ("please turn the lamp down a bit", "light_edit"),
        ("set up three point lighting", "scene_auto_light"),
        ("can you take a high quality picture of this", "render_frame"),
        ("please get everything in the shot", "camera_frame_subject"),
        ("blur the background", "camera_edit"),
        ("give me a film noir look", "composite_graph"),
        ("light my linked assembly for a product photo", "cad_link_studio"),
    ],
    "Modeling": [
        ("round off the sharp corners", "mesh_bevel"),
        ("cut a hole through it", "mesh_boolean"),
        ("join these objects into one mesh", "objects_join"),
        ("build a spiral staircase", "object_add_spiral_staircase"),
        ("make a copy of the chair", "object_duplicate"),
        ("make the table taller", "object_transform"),
        ("I want a sword", "object_add_katana"),
        ("write some letters in 3D", "object_add_3d_text"),
    ],
    "Surfaces and atmosphere": [
        ("give the tabletop a walnut finish", "asset_library"),
        ("make the floor marble", "asset_library"),
        ("can you paint this red", "material_create"),
        ("put some fog in the valley", "configure_atmosphere"),
        ("fill the room with smoke", "scene_volume"),
        ("list the materials used in my scene", "scene_inspect_material_usage"),
        ("make the sky full of stars", "sky_edit"),
        ("scatter some trees on the hills", "scene_scatter_objects"),
    ],
    "Characters and games": [
        ("give her long curly hair", "character_hair"),
        ("give him a jacket", "character_dress"),
        ("make her look surprised", "character_face"),
        ("can you make him walk", "character_moves"),
        ("copy my motion from a video", "move_transfer"),
        ("check for sliding feet", "motion_check"),
        ("can I use this in Unreal yet", "game_asset_check"),
        ("export the model for Unity", "game_asset_export"),
    ],
    "Projects and delivery": [
        ("open the blacksmith's forge", "scene_open"),
        ("can you open Chess by Candlelight", "scene_open"),
        ("how many triangles are there", "scene_summary_stats"),
        ("start over from scratch", "scene_new"),
        ("take back my last change", "scene_undo"),
        ("save my project", "scene_save"),
        ("send this to Blender", "export_glb"),
        ("let me see this on my iPhone", "export_usdz"),
    ],
}


def measure(process, repeats, render):
    sequence = 0

    def request(method, **params):
        nonlocal sequence
        sequence += 1
        process.stdin.write(json.dumps(dict(jsonrpc="2.0", id=sequence, method=method, params=params)) + "\n")
        process.stdin.flush()
        result = json.loads(process.stdout.readline())
        if result.get("id") != sequence or "result" not in result:
            raise RuntimeError(str(result)[:500])
        return result["result"]

    def call(name, **settings):
        result = request("tools/call", name=name, arguments=settings)
        text = result["content"][0]["text"]
        if result.get("isError"):
            raise RuntimeError(f"{name} failed: {text[:500]}")
        return json.loads(text)

    request("initialize", protocolVersion="2025-03-26", capabilities={},
            clientInfo=dict(name="discovery-probe", version="1"))
    started = time.perf_counter()
    first = call("tools_find", query="spiral staircase", limit=3)
    cold_ms = (time.perf_counter() - started) * 1000
    times, routes = [], {}
    for _ in range(repeats):
        for group, pairs in CASES.items():
            for query, expected in pairs:
                started = time.perf_counter()
                response = call("tools_find", query=query, limit=3)
                times.append((time.perf_counter() - started) * 1000)
                choices = [item["name"] for item in response["tools"]]
                if query in routes and routes[query]["choices"] != choices:
                    raise RuntimeError(f"Unstable results for {query!r}")
                routes[query] = dict(group=group, expected=expected, choices=choices)
    if render:
        opening = call("tools_find", query="can you open Chess by Candlelight", limit=1)
        picture = call("tools_find", query="can you take a high quality picture of this", limit=1)
        opener = opening["tools"][0]["name"]
        renderer = picture["tools"][0]["name"]
        # Never execute a wrong recommendation.
        if opener != "scene_open" or renderer != "render_frame" or opening.get("examples") != ["Chess by Candlelight"]:
            raise RuntimeError("The example and both tools must be discovered first")
        call("tools_run", tool=opener, settings=dict(path=opening["examples"][0]))
        call("tools_run", tool=renderer, settings=dict(engine="pathtracer", width=1600, height=1000, spp=24,
             bounces=5, denoise=True, shadingMode="pathTraced", outputPath=str(render.resolve()), includeBase64Image=False))
        if not render.is_file():
            raise RuntimeError("The discovered renderer did not save its result")
    return dict(requests=len(times), cases=len(routes), first=sum(v["choices"][:1] == [v["expected"]] for v in routes.values()),
                top_three=sum(v["expected"] in v["choices"] for v in routes.values()),
                median_ms=round(statistics.median(times), 3), p95_ms=round(statistics.quantiles(times, n=20)[18], 3),
                first_search_ms=round(cold_ms, 3), map_areas=len(first.get("map", [])), routes=routes)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--render", type=Path)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("Use at least one round.")
    if args.render and args.render.exists():
        parser.error("Choose a new image path.")
    with subprocess.Popen([args.cli.resolve(), "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as server:
        print(json.dumps(measure(server, args.rounds, args.render), indent=2))
