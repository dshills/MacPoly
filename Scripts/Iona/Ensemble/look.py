"""Compare a standalone or fitted portrait's Traced and Film previews through MCP and the generated Python client."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

from hosts import LIBRARIES, STARTERS, connection


SHOT = dict(camera="Front", frame=23, width=512, height=640, samples=4, engine="raster",
            shadingMode="sceneLit", portraitYaw=35, portraitPitch=8, portraitZoom=1.25)


def signature(project):
    return {p.relative_to(project): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in project.rglob("*") if p.is_file()}


def rgb(path):
    data = subprocess.check_output(["ffmpeg", "-nostdin", "-loglevel", "error", "-hwaccel", "none",
                                    "-i", path, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    assert len(data) == SHOT["width"] * SHOT["height"] * 3
    return data


def generated_client(cli, project, folder, target_id, take, refuse, standalone):
    script = folder / ("refusal.py" if refuse else "film.py")
    target = script.with_suffix(".png") if refuse else folder / "script.png"
    orbit = "" if standalone else (
        f'portrait_yaw={SHOT["portraitYaw"]}, portrait_pitch={SHOT["portraitPitch"]}, '
        f'portrait_zoom={SHOT["portraitZoom"]}, ')
    script.write_text(f'''import macpoly
from pathlib import Path

with macpoly.script("Inspect portrait", needs=["tools.run"]) as scene:
    before = scene.tools.scene_inspect(limit=1)["semanticHash"]
    view = scene.tools.render_frame(camera={SHOT["camera"]!r}, clip={take!r}, frame={SHOT["frame"]},
                                    width={SHOT["width"]}, height={SHOT["height"]}, samples={SHOT["samples"]},
                                    engine="raster", shading_mode={"solid" if refuse else "sceneLit"!r},
                                    portrait_character={target_id!r}, portrait_mode="film",
                                    {orbit}include_base64_image=True)
    assert view["portraitMode"] == "film" and view["camera"] == "Front"
    assert view["frame"] == {SHOT["frame"]} and view["samplesRendered"] == 4
    assert scene.tools.scene_inspect(limit=1)["semanticHash"] == before
    Path({str(target)!r}).write_bytes(view.pictures[0].data)
    traced = scene.tools.render_frame(camera={SHOT["camera"]!r}, clip={take!r}, frame={SHOT["frame"]},
                                      portrait_character={target_id!r}, portrait_mode="traced",
                                      {orbit}include_base64_image=True)
    assert traced["portraitMode"] == "traced" and traced["engine"] == "pathtracer"
    assert (traced["width"], traced["height"], traced["samplesRendered"], traced["bounces"]) == (512, 640, 8, 4)
    assert scene.tools.scene_inspect(limit=1)["semanticHash"] == before
    Path({str(folder / "script-traced.png")!r}).write_bytes(traced.pictures[0].data)
''')
    run = subprocess.run([cli, "script", "run", script, "--project", project, "--preview",
                          "--libraries", LIBRARIES, "--allow", "tools.run", "--json"],
                         capture_output=True, text=True)
    if refuse:
        assert run.returncode and "sceneLit" in run.stdout + run.stderr and not target.exists(), run.stdout[:500]
    else:
        assert not run.returncode and target.is_file(), (run.stdout[:500], run.stderr[-500:])
        assert json.loads(run.stdout)["status"] == "ok"


def exercise(cli, project, folder, extra, standalone=False):
    folder.mkdir()
    hashes = signature(project)
    # Release the server's Metal caches before starting the independent script host.
    with connection(cli) as call:
        opened = call("scene_open", path=str(project))
        assert not opened["requiresRepair"]
        cast = call("character_studio_inspect")
        plain = dict(SHOT, includeBase64Image=False)
        if standalone:
            head, = cast["portraits"]
            target_id = head["portraitID"]
            take = call("scene_inspect", limit=1)["renderSettings"]["activeClipID"]
            for key in ("portraitYaw", "portraitPitch", "portraitZoom"):
                del plain[key]
        else:
            actor, = cast["characters"]
            target_id = actor["characterID"]
            take = call("character_studio_inspect", character=target_id)["state"]["performanceClipID"]
            plain["portraitCharacter"] = target_id
        plain["clip"] = take
        film = dict(plain, portraitMode="film", portraitCharacter=target_id)

        # Refuse conflicting looks before rendering or writing a file.
        refused = folder / "rejected.png"
        for change in ({"engine": "pathtracer"}, {"shadingMode": "solid"}, {"viewLight": "gallery"},
                       {"portraitLighting": "studio"}, {"portraitFinish": "agx"}, {"camera": "Missing camera" if standalone else "Profile"},
                       {"camera": ""}, {"clip": ""}, {"portraitZoom": 2.51}):
            call("render_frame", **dict(film, outputPath=str(refused), **change), refuse=True)
            assert not refused.exists()

        traced = {key: value for key, value in film.items()
                  if key not in {"width", "height", "samples", "engine", "shadingMode"}}
        traced["portraitMode"] = "traced"
        for change in ({"engine": "raster"}, {"height": 641}, {"spp": 1}, {"shutter": 0.5}, {"viewLight": "studio"}):
            call("render_frame", **dict(traced, outputPath=str(refused), **change), refuse=True)
            assert not refused.exists()
        meta = call("render_frame", outputPath=str(folder / "traced.png"), **traced)
        assert meta["portraitMode"] == "traced" and meta["engine"] == "pathtracer"
        assert (meta["width"], meta["height"], meta["samplesRendered"], meta["bounces"]) == (512, 640, 8, 4)
        for name, settings in (("plain", plain), ("mcp", film)):
            meta = call("render_frame", outputPath=str(folder / (name + ".png")), **settings)
            assert meta["camera"] == "Front" and meta["frame"] == SHOT["frame"]
            assert meta["engine"] == "raster" and meta["samplesRendered"] == SHOT["samples"]
            assert meta.get("portraitMode") == settings.get("portraitMode")
        assert call("scene_inspect", limit=1)["semanticHash"] == opened["semanticHash"]
    generated_client(cli, project, folder, target_id, take, refuse=False, standalone=standalone)
    if extra:
        generated_client(cli, project, folder, target_id, take, refuse=True, standalone=standalone)
    assert signature(project) == hashes

    control = rgb(folder / "plain.png")
    reviewed = rgb(folder / "mcp.png")
    scripted = rgb(folder / "script.png")
    traced_rgb = rgb(folder / "traced.png")
    assert traced_rgb == rgb(folder / "script-traced.png") and traced_rgb != reviewed
    assert reviewed == scripted, (folder.name, "MCP vs Python max RGB error",
                                  max(abs(a - b) for a, b in zip(reviewed, scripted)))
    changed = sum(control[i:i + 3] != reviewed[i:i + 3] for i in range(0, len(control), 3))
    assert changed > 0 and len(set(reviewed)) > 32, "Expected a visible Film adjustment"
    print("PASS", folder.name, "Traced and Film each match MCP and Python,", changed,
          "pixels changed vs plain, source untouched", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("input", type=Path, help="Studio-26 output or style.py output")
    parser.add_argument("output", type=Path, help="A fresh output directory")
    parser.add_argument("--standalone", action="store_true", help="Read Name.macpoly heads directly in input without a mounting stage")
    parser.add_argument("--native", type=Path, help="Optional LookCheck output for the first listed project")
    parser.add_argument("names", nargs="*", help="Optional subset of the four starters")
    args = parser.parse_args()
    names = [s.capitalize() for s in (args.names or STARTERS)]
    if len(set(names)) != len(names) or not all(n.lower() in STARTERS for n in names):
        parser.error("Expected distinct starter names")
    projects = []
    for name in names:
        if args.standalone:
            projects.append(args.input.resolve() / (name + ".macpoly"))
            continue
        parent = args.input.resolve() / name
        direct = parent / (name + ".macpoly")
        replay = parent / "Styled.macpoly"
        if not replay.is_dir():
            replay = parent.parent / name.lower() / "Styled.macpoly"
        projects.append(direct if direct.is_dir() else replay)
    if not all((p / "manifest.json").is_file() for p in projects):
        parser.error("Expected a styled portrait project for each name")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cli = args.cli.resolve()
    for i, project in enumerate(projects):
        exercise(cli, project, out / names[i], extra=i == 0, standalone=args.standalone)

    if args.native:
        for native, remote in (("Film.png", "mcp.png"), ("Scene.png", "plain.png"), ("Traced.png", "traced.png")):
            assert rgb(args.native / native) == rgb(out / names[0] / remote), "Native preview pixels differ"
        print("PASS", names[0], "native Traced, Film and Scene match all MCP views")
