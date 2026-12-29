"""Check the edited Iona portrait through local MCP and scripting against PortraitCheck's result."""
import json
import base64
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

FOUNDATION = ["Eye alignment", "Brow relief", "Forehead arc", "Upper lid drape",
              "Lower lid contour", "Inner corner taper", "Tip projection", "Nostril rims",
              "Nose to cheek", "Upper lid fold", "Outer corner softness", "Upper lid cushion",
              "Lower lid to cheek"]
EDITS = {"Jaw contour": .7, "Nose projection": .9, "Lip projection": .6}


TURNS = [(0, 0, 1), (-34, 12, 1.28), (65, -9, 1.14)]
CAMERAS = ["11   Gaze front", "12   Gaze three-quarter", "13   Gaze profile"]


def verify(cli, project, photos=False, appearance=False, angles=None, inspection=False, iris=False, strands=False, tint=False, pins=False, expression=False, gaze=False, lighting=False, revisits=None, turn=False, numbers=False, lips=False, film=None, curved_hair=False):
    start = [cli, "mcp", "--all-tools"]
    if project is not None:
        start.extend(["--file", project])
    with subprocess.Popen(start, stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as server:
        serial = 0

        def ask(method, params, notice=False):
            nonlocal serial
            serial += 1
            data = dict(jsonrpc="2.0", method=method, params=params)
            if not notice:
                data["id"] = serial
            print(json.dumps(data), file=server.stdin, flush=True)
            if notice:
                return
            for line in server.stdout:
                response = json.loads(line)
                if response.get("id") == serial:
                    assert "result" in response, str(response)[:400]
                    return response["result"]
            raise RuntimeError("MacPoly closed unexpectedly")

        def call(name, **params):
            result = ask("tools/call", dict(name="character_studio_" + name, arguments=params))
            assert not result.get("isError"), str(result)[:500]
            return result.get("structuredContent") or json.loads(result["content"][0]["text"])

        def weights():
            data = call("inspect", character="Iona")
            return data["state"]["face"]["cranialDepthMM"], {key["name"]: key["weight"] for key in data["state"]["shapeKeys"] if key["name"] in EDITS}

        try:
            ask("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                   clientInfo=dict(name="Iona", version="1")))
            ask("notifications/initialized", {}, True)
            if project is None:
                def create(template):
                    return ask("tools/call", dict(name="scene_new", arguments={"template": template}))
                assert create("unregistered").get("isError")
                new = create("iona")
                assert not new.get("isError"), str(new)[:300]
                def read():
                    return call("inspect", character="Iona")["state"]["face"]["sculpt"]
                before = read()
                assert len(before) == 26 and [k["name"] for k in before[13:]] == FOUNDATION
                assert all(k["min"] == 0 and k["max"] == 1 for k in before)
                assert before[-1]["region"] == "Cheeks"
                bad = ask("tools/call", dict(name="character_studio_review",
                          arguments=dict(character="Iona", weights={FOUNDATION[0]: .4, FOUNDATION[-1]: 1.01})))
                assert bad.get("isError")
                review = call("review", character="Iona", weights=dict.fromkeys(FOUNDATION, .75))
                assert read() == before
                result = call("apply", checkpoint=review["checkpoint"], accept=True)
                after = read()
                assert after[:13] == before[:13] and all(k["weight"] == .75 for k in after[13:])
                return result["semanticHash"]
            if film:
                def picture(**options):
                    params = dict(camera=CAMERAS[0], clip="Light • Studio", frame=48,
                                  portraitCharacter="Iona", portraitMode="bare", engine="pathtracer",
                                  spp=32, bounces=3, denoise=True, width=640, height=800,
                                  portraitFinish="oidnAgx", includeBase64Image=True)
                    if curved_hair:
                        del params["portraitCharacter"], params["portraitMode"]
                    params.update(options)
                    return ask("tools/call", dict(name="render_frame", arguments=params))
                for bad in (dict(engine="raster"), dict(portraitFinish="bad"), dict(transparent=True),
                            dict(denoise=False), dict(spp=1), dict(width=4096), dict(shutter=0.5)):
                    assert picture(**bad).get("isError"), bad
                result = picture()
                assert not result.get("isError"), str(result)[:500]
                image = next(c for c in result["content"] if c["type"] == "image")
                (film / "MCP.png").write_bytes(base64.b64decode(image["data"]))
                return
            if revisits:
                for frame in REVIEW:
                    reply = ask("tools/call", dict(name="render_frame", arguments=dict(
                        camera=CAMERAS[0], clip="Light • Studio", frame=frame, samples=4, width=512,
                        height=640, portraitCharacter="Iona", portraitMode="bare", includeBase64Image=True)))
                    assert not reply.get("isError"), str(reply)[:340]
                    image = next(c for c in reply["content"] if c["type"] == "image")
                    (revisits / f"frame-mcp-{frame}.png").write_bytes(base64.b64decode(image["data"]))
            if angles:
                def picture(camera, **options):
                    return ask("tools/call", dict(name="render_frame", arguments=dict(
                        camera=camera, clip="Light • Studio", frame=48 if lighting or turn else 24, samples=4, width=512,
                        height=640, includeBase64Image=True, **options)))
                assert picture("Missing portrait camera").get("isError")
                if turn:
                    assert picture(CAMERAS[0], portraitYaw=35).get("isError")
                    assert picture(CAMERAS[1], portraitCharacter="Iona", portraitYaw=35).get("isError")
                    for name, invalid in (("portraitPitch", 51), ("portraitYaw", -181), ("portraitZoom", 0.64)):
                        assert picture(CAMERAS[0], portraitCharacter="Iona", **{name: invalid}).get("isError")
                if lighting:
                    assert picture(CAMERAS[0], portraitLighting="sun").get("isError")
                    assert picture(CAMERAS[0], portraitCharacter="Iona", portraitLighting="noon").get("isError")
                    assert picture(CAMERAS[0], portraitCharacter="Iona", portraitLighting="sun", viewLight="Studio").get("isError")
                if inspection:
                    assert picture(CAMERAS[0], portraitMode="bare").get("isError")
                    assert picture(CAMERAS[0], portraitCharacter="missing", portraitMode="bare").get("isError")
                    assert picture(CAMERAS[0], portraitCharacter="Iona", portraitMode="bad").get("isError")
                for i, camera in enumerate(CAMERAS):
                    if turn:
                        yaw, pitch, zoom = TURNS[i]
                        result = picture(CAMERAS[0], portraitCharacter="Iona", portraitMode="bare",
                                         portraitYaw=yaw, portraitPitch=pitch, portraitZoom=zoom)
                    elif lighting:
                        result = picture(CAMERAS[0], portraitCharacter="Iona", portraitLighting=LIGHTS[i])
                    elif inspection:
                        result = picture(CAMERAS[0], portraitCharacter="Iona", portraitMode=MODES[i])
                    else:
                        result = picture(camera)
                    assert not result.get("isError"), str(result)[:400]
                    image = next(c for c in result["content"] if c["type"] == "image")
                    (angles / f"mcp-{i}.png").write_bytes(base64.b64decode(image["data"]))
                return
            if expression or gaze:
                def tool(name, args, refuse=False):
                    reply = ask("tools/call", dict(name=name, arguments=args))
                    if refuse:
                        assert reply.get("isError")
                        return
                    assert not reply.get("isError"), str(reply)[:340]
                    return reply.get("structuredContent") or json.loads(reply["content"][0]["text"])
                if gaze:
                    args = dict(clip="Light • Studio", object="Iona")
                    def curves():
                        return {c['curve']: c for c in tool("animation_curves", args)['curves']}
                    before = curves()
                    patch = dict(args, slider="Look", action="glance", x=.58, y=.21, frame=48)
                    for bad in (dict(patch, frame=0), dict(patch, frame=142), dict(patch, keyOnly=True),
                                dict(patch, y=1.2), dict(patch, slider="Open Mouth"), dict(patch, x=0, y=0)):
                        tool("face_slider_edit", bad, True)
                    response = tool("face_slider_edit", patch)
                    assert response['frames'] == [45, 48, 54, 58]
                    assert [response['keyed'][a] for a in 'xy'] == [.58, .21]
                    tool("face_slider_edit", patch, True)
                    after = curves()
                    assert all(after[k] == v for k, v in before.items())
                    new = [after[k] for k in after.keys() - before.keys()]
                    assert len(new) == 2
                    assert {c['property'] for c in new} == {'faceControlX', 'faceControlY'}
                    for c in new:
                        value = .58 if c['property'] == 'faceControlX' else .21
                        assert [k['value'] for k in c['keys']] == [0, value, value, 0]
                        assert [k['tick'] for k in c['keys']] == [924000*f for f in response['frames']]
                    tool("scene_undo", {})
                    assert curves() == before
                    digest = tool("scene_redo", {})["semanticHash"]
                    assert curves() == after
                    return digest
                actor = next(o for o in json.loads((Path(project) / 'scene.json').read_text())['objects']
                             if o['name'] == 'Iona')
                rest = next(c['value'] for c in actor['faceControls'] if c['name'] == 'Smile')
                patch = dict(object="Iona", action="move", slider="Smile", keyOnly=True, y=.78)
                for failing in (patch, dict(patch, clip="Light • Studio", frame=-1),
                                dict(patch, clip="Light • Studio", frame=61, y=1.01)):
                    tool("face_slider_edit", failing, refuse=True)
                for frame, x, y in [(61, .03, .78), (80, -.11, .42)]:
                    result = tool("face_slider_edit", dict(patch, clip="Light • Studio", frame=frame, x=x, y=y))
                    assert result["keyed"]["x"] == x and result["keyed"]["y"] == y
                    assert [result["sliders"][0][i] for i in ("x", "y")] == rest
                undo = tool("scene_undo", {})["semanticHash"]
                redo = tool("scene_redo", {})["semanticHash"]
                assert undo != redo
                return redo
            if pins or revisits or numbers:
                weight = .70125 if numbers else (.72 if revisits else .5)
                def cheek():
                    return next(k['weight'] for k in call("inspect", character="Iona")["state"]["shapeKeys"]
                                if k["name"] == "Cheek contour")
                assert cheek() == 1
                invalid = ask("tools/call", dict(name="character_studio_review",
                              arguments=dict(character="Iona", weights={"Cheek contour": -0.01})))
                assert invalid.get("isError")
                review = call("review", character="Iona", weights={"Cheek contour": weight})
                assert cheek() == 1
                result = call("apply", checkpoint=review["checkpoint"], accept=True)
                assert cheek() == weight
                return result["semanticHash"]
            if tint:
                before = call("inspect", character="Iona")["state"]["face"]
                assert before["hairRoots"] == before["hairTips"] == "#FFFFFF"
                for value in ("amber", "#63D", "bad0000", "#AABBCCFF", [.5, .2, .3]):
                    denied = ask("tools/call", dict(name="character_studio_review",
                                 arguments=dict(character="Iona", hairTips=value)))
                    assert denied.get("isError")
                preview = call("review", character="Iona", hairRoots="#b1937c")
                assert preview["after"]["face"]["hairTips"] == "#FFFFFF"
                review = call("review", character="Iona", hairRoots="#B1937C", hairTips="#FFF3E1")
                after = review["after"]["face"]
                assert after["hairRoots"] == "#B1937C" and after["hairTips"] == "#FFF3E1"
                assert call("inspect", character="Iona")["state"]["face"] == before
                applied = call("apply", checkpoint=review["checkpoint"], accept=True)
                assert after == call("inspect", character="Iona")["state"]["face"]
                return applied["semanticHash"]
            if strands:
                before = call("inspect", character="Iona")["state"]["face"]
                limit = before["hairMaxChildren"]
                assert limit == 10 and before["hairGuideCount"] == 1420 and before["hairChildren"] == 1
                for fields in (dict(hairChildren=limit+1), dict(hairChildren=1.5), dict(hairClump=-.2),
                               dict(hairFlyaways=1.01), dict(hairLuster="dry"), dict(hairLuster=1.1)):
                    denied = ask("tools/call", dict(name="character_studio_review",
                                 arguments=dict(character="Iona", **fields)))
                    assert denied.get("isError")
                review = call("review", character="Iona", hairChildren=5, hairClump=.625,
                              hairFlyaways=.06, hairLuster=.65)
                after = review["after"]["face"]
                assert after["hairChildren"] == 5 and after["hairClump"] == .625
                assert abs(after["hairFlyaways"]-.06) < 1e-7 and after["hairLuster"] == .65
                assert before == call("inspect", character="Iona")["state"]["face"]
                result = call("apply", checkpoint=review["checkpoint"], accept=True)
                assert after == call("inspect", character="Iona")["state"]["face"]
                return result["semanticHash"]
            if iris:
                original = call("inspect", character="Iona")["state"]["face"]["irisColor"]
                target = [.204, .144, .052]
                assert original != target
                for bad in ([.5, .3], [.9, 1.1, .4], [-.1, .3, .2], "blue"):
                    denied = ask("tools/call", dict(name="character_studio_review",
                                 arguments=dict(character="Iona", irisColor=bad)))
                    assert denied.get("isError")
                review = call("review", character="Iona", irisColor=target)
                assert review["before"]["face"]["irisColor"] == original
                assert review["after"]["face"]["irisColor"] == target
                assert call("inspect", character="Iona")["state"]["face"]["irisColor"] == original
                applied = call("apply", checkpoint=review["checkpoint"], accept=True)
                assert call("inspect", character="Iona")["state"]["face"]["irisColor"] == target
                return applied["semanticHash"]
            if lips:
                def finish(data):
                    return data["face"]["lipTint"], data["face"]["lipGloss"]
                for fields in (dict(lipTint=1.0001), dict(lipGloss=-1.1), dict(lipGloss="rose"),
                               dict(lipGloss=.75, frontPhoto="Front", profilePhoto="Side")):
                    rejected = ask("tools/call", dict(name="character_studio_review",
                                   arguments=dict(character="Iona", **fields)))
                    assert rejected.get("isError")
                proposal = call("review", character="Iona", lipTint=.68, lipGloss=.55)
                assert finish(proposal["before"]) == (0, 0)
                assert finish(proposal["after"]) == (.68, .55)
                assert finish(call("inspect", character="Iona")["state"]) == (0, 0)
                accepted = call("apply", checkpoint=proposal["checkpoint"], accept=True)
                assert finish(call("inspect", character="Iona")["state"]) == (.68, .55)
                partial = call("review", character="Iona", lipGloss=-.8, skinTone=.1)
                assert finish(partial["after"]) == (.68, -.8)
                return accepted["semanticHash"]
            if appearance:
                def pair(data):
                    return data["face"]["age"], data["face"]["skinTone"]
                for fields in (dict(age=-1.001), dict(skinTone=1.01), dict(age="old"), dict(age=0.4, frontPhoto="Front", profilePhoto="Side")):
                    rejected = ask("tools/call", dict(name="character_studio_review",
                                   arguments=dict(character="Iona", **fields)))
                    assert rejected.get("isError")
                proposal = call("review", character="Iona", age=.75, skinTone=-.2)
                assert pair(proposal["before"]) == (0, 0)
                assert pair(proposal["after"]) == (.75, -.2)
                assert pair(call("inspect", character="Iona")["state"]) == (0, 0)
                accepted = call("apply", checkpoint=proposal["checkpoint"], accept=True)
                assert pair(call("inspect", character="Iona")["state"]) == (.75, -.2)
                partial = call("review", character="Iona", skinTone=.3)
                assert pair(partial["after"]) == (.75, .3)
                return accepted["semanticHash"]
            if photos:
                for invalid in (dict(frontPhoto="Front"), dict(frontPhoto="Side", profilePhoto="Front"),
                                dict(frontPhoto="Front", profilePhoto="Missing")):
                    bad = ask("tools/call", dict(name="character_studio_review", arguments=dict(character="Iona", **invalid)))
                    assert bad.get("isError")
                review = call("review", character="Iona", frontPhoto="Front", profilePhoto="Side")
                assert "photoFit" not in review["before"]["face"]
                assert len(review["after"]["face"]["photoFit"]) == 4
                assert "photoFit" not in call("inspect", character="Iona")["state"]["face"]
                applied = call("apply", checkpoint=review["checkpoint"], accept=True)
                assert call("inspect", character="Iona")["state"]["face"]["photoFit"] == review["after"]["face"]["photoFit"]
                return applied["semanticHash"]
            before = weights()
            assert abs(before[0] - 189.3791411514164) < 1e-8
            assert before[1] == {k: .2 if k == "Lip projection" else 1 for k in EDITS}
            for depth in (183.9, 210.1, "wrong"):
                denied = ask("tools/call", dict(name="character_studio_review",
                             arguments=dict(character="Iona", cranialDepthMM=depth, weights=EDITS)))
                assert denied.get("isError")
            invalid = ask("tools/call", dict(name="character_studio_review",
                          arguments=dict(character="Iona", weights={"Lip projection": 1.2})))
            assert invalid.get("isError")
            review = call("review", character="Iona", cranialDepthMM=202.5, weights=EDITS)
            assert weights() == before
            result = call("apply", checkpoint=review["checkpoint"], accept=True)
            assert weights() == (202.5, EDITS)
            return result["semanticHash"]
        finally:
            server.stdin.close()


def compare_glance(source, saved, native):
    # Keep generated UUIDs for editing, compare all the authored data.
    original = json.loads((source / "scene.json").read_text())
    actor = next(o for o in original['objects'] if o['name'] == 'Iona')
    eyes = next(c['id'] for c in actor['faceControls'] if c['name'] == 'Look')
    def read(project):
        scene = json.loads((project / "scene.json").read_text())
        curves = scene["propertyAnimation"]["curves"]
        for axis, target in zip("XY", [.58, .21]):
            key = dict(owner=actor['id'].upper(), element=eyes, channel="faceControl" + axis)
            curve, = [c for c in curves if c['target'] == key and c['clipID'] == scene["activeClipID"]]
            assert [k["tick"] for k in curve["keys"]] == [924000*f for f in [45, 48, 54, 58]]
            assert [k["value"]["scalar"]["_0"] for k in curve["keys"]] == [0, target, target, 0]
            assert all(k["interpolation"] == "linear" for k in curve["keys"])
            curves.remove(curve)
        assert scene == original
        return json.loads((project / "manifest.json").read_text())["inventory"]
    a, b = read(saved), read(native)
    assert [x for x in a if x['path'] != 'scene.json'] == [x for x in b if x['path'] != 'scene.json']


def compare(cli, source, native, photos=False, appearance=False, iris=False, strands=False, tint=False, pins=False, expression=False, gaze=False, revisits=None, numbers=False, lips=False):
    scripts = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(dir=native.parent) as folder:
        path = Path(folder)
        project = shutil.copytree(source, path / "mcp.macpoly")
        digest = verify(cli, project, photos, appearance, iris=iris, strands=strands, tint=tint, pins=pins, expression=expression, gaze=gaze, revisits=revisits, numbers=numbers, lips=lips)
        code = path / "portrait.py"
        settings = 'front_photo="Front", profile_photo="Side"' if photos else f'cranial_depth_mm=202.5, weights={EDITS!r}'
        if pins:
            settings = 'weights={"Cheek contour":0.5}'
        if lips:
            settings = "lip_tint=.68, lip_gloss=.55"
        if numbers:
            settings = 'weights={"Cheek contour":0.70125}'
        if tint:
            settings = 'hair_roots="#B1937C", hair_tips="#FFF3E1"'
        if strands:
            settings = 'hair_children=5, hair_clump=.625, hair_flyaways=.06, hair_luster=.65'
        if iris:
            settings = 'iris_color=(.204, .144, .052)'
        if appearance:
            settings = 'age=0.75, skin_tone=-0.2'
        code.write_text('import macpoly\nwith macpoly.script("Iona", needs=["tools.run"]) as scene:\n'
                        f'    scene.tools.character_studio_edit(character="Iona", {settings})\n')
        if expression:
            code.write_text('import macpoly\nwith macpoly.script("Expression", needs=["tools.run"]) as scene:\n'
                            '    for f,x,y in [(61,.03,.78),(80,-.11,.42)]:\n'
                            '        scene.tools.face_slider_edit(object="Iona",action="move",slider="Smile",'
                            'clip="Light • Studio",frame=f,x=x,y=y,key_only=True)\n')
        if gaze:
            code.write_text('import macpoly\nwith macpoly.script("Glance", needs=["tools.run"]) as scene:\n'
                            '    scene.tools.face_slider_edit(object="Iona", action="glance", slider="Look", '
                            'clip="Light • Studio", frame=48, x=.58, y=.21)\n')
        if revisits:
            code.write_text(f"""import macpoly
from pathlib import Path
with macpoly.script("Review", needs=["tools.run"]) as scene:
    for frame in {REVIEW[::-1]!r}:
        view = scene.tools.render_frame(camera={CAMERAS[0]!r}, clip="Light • Studio", frame=frame,
                                       samples=4, width=512, height=640, include_base64_image=True,
                                       portrait_character="Iona", portrait_mode="bare")
        Path({str(revisits)!r}, f"frame-script-{{frame}}.png").write_bytes(view.pictures[0].data)
    scene.tools.character_studio_edit(character="Iona", weights={{"Cheek contour": .72}})
""")
        saved = path / "script.macpoly"
        output = subprocess.check_output([cli, "script", "run", code, "--project", project, "--output", saved,
                                          "--libraries", scripts, "--allow", "tools.run", "--json"])
        if revisits:
            for frame in REVIEW:
                reference = rgb(revisits / f"Review-{frame}-render.png")
                assert reference == rgb(revisits / f"frame-mcp-{frame}.png") == rgb(revisits / f"frame-script-{frame}.png")
            print("PASS forward and reverse frames, identical RGB")
        if gaze:
            compare_glance(source, saved, native)
            print("PASS gaze curves in native, MCP and script, new identifiers per take")
            return
        assert json.loads(output)["documentHash"] == digest
        def inventory(package):
            return json.loads((package / "manifest.json").read_text())["inventory"]

        if photos:
            def portrait(package):
                scene = json.loads((package / "scene.json").read_text())
                return next(o for o in scene["objects"] if o["name"] == "Iona")
            assert portrait(native) == portrait(saved)
        else:
            assert inventory(native) == inventory(saved)
        print("Matching scene and weights", digest)


REVIEW = [45, 48, 58]
MODES = ["bare", "bareClay", "clay"]
LIGHTS = ["studio", "sun", "side"]


def check_angles(cli, source, folder, inspection=False, lighting=False, turn=False):
    """Compare decoded pixels. The AppKit capture has its own PNG encoding."""
    scripts = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        root = Path(tmp)
        project = shutil.copytree(source, root / "angles.macpoly")
        verify(cli, project, angles=folder, inspection=inspection, lighting=lighting, turn=turn)
        code = root / "angles.py"
        code.write_text(f"""import macpoly
from pathlib import Path
with macpoly.script("Portrait views", needs=["tools.run"]) as scene:
    for i, camera in enumerate({([CAMERAS[0]] * 3 if inspection or lighting or turn else CAMERAS)!r}):
        options = dict(portrait_character="Iona", portrait_mode={MODES!r}[i]) if {inspection!r} else {{}}
        if {turn!r}:
            yaw, pitch, zoom = {TURNS!r}[i]
            options = dict(portrait_character="Iona", portrait_mode="bare", portrait_yaw=yaw,
                           portrait_pitch=pitch, portrait_zoom=zoom)
        if {lighting!r}:
            options = dict(portrait_character="Iona", portrait_lighting={LIGHTS!r}[i])
        view = scene.tools.render_frame(camera=camera, clip="Light • Studio", frame={48 if lighting or turn else 24},
                                        samples=4, width=512, height=640, include_base64_image=True, **options)
        assert view["camera"] == camera and view["frame"] == {48 if lighting or turn else 24}
        Path({str(folder)!r}, f"script-{{i}}.png").write_bytes(view.pictures[0].data)
""")
        subprocess.run([cli, "script", "run", code, "--project", project, "--preview",
                        "--libraries", scripts, "--allow", "tools.run", "--json"], check=True)
    compare_pixels(folder, lighting, turn)


def check_film(cli, source, folder, curves=False):
    scripts = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        root = Path(tmp)
        project = shutil.copytree(source, root / "film.macpoly")
        verify(cli, project, film=folder, curved_hair=curves)
        inspection = '' if curves else 'portrait_character="Iona", portrait_mode="bare",'
        code = root / "finish.py"
        code.write_text(f"""import macpoly
from pathlib import Path
with macpoly.script("Portrait finish", needs=["tools.run"]) as scene:
    view = scene.tools.render_frame(camera={CAMERAS[0]!r}, clip="Light • Studio", frame=48,
                                    {inspection}
                                    engine="pathtracer", spp=32, bounces=3, denoise=True,
                                    width=640, height=800, portrait_finish="oidnAgx",
                                    include_base64_image=True)
    assert view["portraitFinish"] == "oidnAgx"
    Path({str(folder / 'Python.png')!r}).write_bytes(view.pictures[0].data)
""")
        subprocess.run([cli, "script", "run", code, "--project", project, "--preview",
                        "--libraries", scripts, "--allow", "tools.run", "--json"], check=True)
    compare_film(folder)


def compare_film(folder):
    # Even two independent Studio traces have sparse 8-bit rounding differences.
    # CheckFilm.swift separately requires exact replay from a fixed buffer.
    native = rgb(folder / "Film-render.png", 640, 800)
    for name in ("MCP.png", "Python.png"):
        other = rgb(folder / name, 640, 800)
        delta = [abs(a - b) for a, b in zip(native, other) if a != b]
        assert max(delta, default=0) <= 1 and len(delta) * 10000 <= len(native), (name, len(delta), max(delta))
        print("PASS OIDN + AgX", name, len(delta), "of", len(native), "channels differ by one step")


def rgb(file, width=512, height=640):
    data = subprocess.check_output(["ffmpeg", "-loglevel", "error", "-i", file,
                                    "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    assert len(data) == width * height * 3
    return data


def compare_pixels(folder, lighting=False, turn=False):
    def pixels(name):
        return rgb(folder / name)
    if lighting:
        assert pixels("Scene-render.png") == pixels("Light-0-render.png") == pixels("Restored-render.png")
    views = set()
    for i, camera in enumerate(CAMERAS):
        native = pixels(f"Turn-{i}-render.png" if turn else f"Light-{i}-render.png" if lighting else f"View-{i}.png")
        assert native == pixels(f"mcp-{i}.png") == pixels(f"script-{i}.png"), camera
        views.add(native)
    assert len(views) == 3
    print("PASS three distinct previews, identical RGB through Studio, MCP and scripting")


if __name__ == "__main__":
    if sys.argv[-1] == "--foundation":
        cli, native = (Path(arg).resolve() for arg in sys.argv[1:3])
        digest = verify(cli, None)
        print("PASS MCP starter, refusal, review and apply", digest, flush=True)
        scripts = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory(dir=native.parent) as temp:
            code = Path(temp) / "edit.py"
            saved = Path(temp) / "script.macpoly"
            run = [cli, "script", "run", code, "--template", "iona", "--output", saved,
                   "--libraries", scripts, "--allow", "tools.run", "--json"]
            def edit(weights):
                code.write_text('import macpoly\nwith macpoly.script("Iona", needs=["tools.run"]) as scene:\n'
                                f'    scene.tools.character_studio_edit(character="Iona", weights={weights!r})\n')
            edit({FOUNDATION[0]: .4, FOUNDATION[-1]: 1.01})
            refusal = subprocess.run(run, capture_output=True)
            assert refusal.returncode and not saved.exists() and b"Lower lid to cheek" in refusal.stdout + refusal.stderr
            edit(dict.fromkeys(FOUNDATION, .75))
            result = json.loads(subprocess.check_output(run))
            assert result["documentHash"] == digest
            def manifest(path):
                return json.loads((path / "manifest.json").read_text())
            assert manifest(native)["documentUUID"] != manifest(saved)["documentUUID"]
            assert manifest(native)["inventory"] == manifest(saved)["inventory"]
            print("PASS script refusal, matching independent projects, native / MCP / scripting", digest)
        sys.exit(0)
    if sys.argv[-1] in ("--film", "--curves"):
        check_film(*(Path(arg).resolve() for arg in sys.argv[1:4]), curves=sys.argv[-1] == "--curves")
        sys.exit(0)
    if sys.argv[-1] == "--lips":
        compare(*(Path(arg).resolve() for arg in sys.argv[1:4]), lips=True)
        sys.exit(0)
    if sys.argv[-1] == "--numbers":
        compare(*(Path(arg).resolve() for arg in sys.argv[1:4]), numbers=True)
        sys.exit(0)
    if sys.argv[-1] == "--review":
        cli, source, native = (Path(arg).resolve() for arg in sys.argv[1:4])
        compare(cli, source, native, revisits=native.parent)
        sys.exit(0)
    if sys.argv[-1] in ("--angles", "--inspection", "--lighting", "--turn"):
        check_angles(*(Path(arg).resolve() for arg in sys.argv[1:4]), inspection=sys.argv[-1] == "--inspection", lighting=sys.argv[-1] == "--lighting",
                     turn=sys.argv[-1] == "--turn")
        sys.exit(0)
    if sys.argv[-1] in ("--orbit", "--regions"):
        EDITS.update({"Lid contour": .35, "Orbital fold": .45, "Iris scale": .55, "Lash curl": .65})
    if sys.argv[-1] == "--regions":
        EDITS.update({"Canthal tilt": .75, "Orbital support": .85, "Nasal contour": .25,
                      "Cheek contour": .52, "Nostril roll": .48, "Upper cheek blend": .77})
    photos = sys.argv[-1] == "--photos"
    compare(*(Path(arg).resolve() for arg in sys.argv[1:4]), photos=photos, appearance=sys.argv[-1] == "--appearance", iris=sys.argv[-1] == "--iris", strands=sys.argv[-1] == "--strands", tint=sys.argv[-1] == "--tint", pins=sys.argv[-1] == "--pins", expression=sys.argv[-1] == "--expression", gaze=sys.argv[-1] == "--gaze")
