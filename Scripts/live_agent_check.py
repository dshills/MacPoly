#!/usr/bin/env python3
"""Drives a Debug build of MacPoly over a private socket, the way an agent does.

    python3 Scripts/live_agent_check.py [path/to/MacPoly.app]

Set MACPOLY_CHECK_PICTURES to a folder to keep pictures of the live view, and MACPOLY_CHECK_ONLY to the names of checks to run only those. The app runs off screen with throwaway settings, recovery files and socket, so it touches nothing of the person's.
It draws its canvas, so it uses graphics. Exits with 1 when a check fails.
"""
import contextlib, json, os, pathlib, shutil, socket, subprocess, sys, tempfile, threading, time


class Agent:
    def __init__(self, path):
        self.line, self.number = socket.socket(socket.AF_UNIX), 0
        self.line.settimeout(60)
        self.line.connect(path)
        self.reader = self.line.makefile("r", encoding="utf-8")

    def send(self, method, **params):
        self.number += 1
        message = {"jsonrpc": "2.0", "id": self.number, "method": method, "params": params}
        self.line.sendall((json.dumps(message) + "\n").encode())
        reply = json.loads(self.reader.readline())
        assert reply["id"] == self.number, reply
        return reply["result"]

    def call(self, tool, refused=False, **settings):
        """`refused` is None when either answer is fine."""
        result = self.send("tools/call", name=tool, arguments=settings)
        text = result["content"][0]["text"]
        assert refused is None or result["isError"] == refused, f"{tool}: {text}"
        return json.loads(text)


def names(agent):
    return sorted(item["name"] for item in agent.call("scene_inspect")["objects"])


def open_projects_are_kept(agent, folder):
    """A new or opened project never takes the place of one with work in it."""
    first = str(folder / "First.macpoly")
    agent.call("scene_save", path=first)
    agent.call("object_add_primitive", kind="cube", name="Unsaved Work")
    before = agent.call("scene_history")
    assert before["isDirty"] and before["undoCount"] >= 1, before

    new = agent.call("scene_new", template="empty", name="Second")
    assert names(agent) == [], "the new project should be empty"
    agent.call("scene_save", path=str(folder / "Second.macpoly"))

    back = agent.call("scene_open", path=first)
    assert back["documentID"] != new["documentID"]
    assert "Unsaved Work" in names(agent), "the first project lost its unsaved work"
    after = agent.call("scene_history")
    assert after["undoCount"] == before["undoCount"] and after["isDirty"], f"undo was cleared: {after}"
    agent.call("scene_undo")
    assert "Unsaved Work" not in names(agent)


def closed_between_calls(agent, folder):
    """After its project was closed, an agent touches no other project until it starts or opens one itself."""
    count = 0

    def theirs():
        nonlocal count
        count += 1
        folder.action(f"projects{count}", "projects")
        found = json.loads((folder / f"projects{count}.json").read_text())
        return next(project for project in found if project["name"] == "Theirs")

    saved = str(folder / "Between.macpoly")
    agent.call("scene_new", template="empty", name="Saved")
    agent.call("scene_save", path=saved)
    agent.call("scene_new", template="empty", name="Closing")
    agent.call("object_add_primitive", kind="cube", name="Ours")
    folder.action("theirs", "new Theirs")
    folder.action("shut", "close")
    time.sleep(1)
    before = theirs()
    assert not before["hasAgent"], before
    for tool, settings in [("object_add_light", {"kind": "point", "name": "Lost"}), ("scene_inspect", {}), ("object_add_camera", {"name": "Lost"})]:
        assert agent.call(tool, refused=True, **settings)["code"] == "PROJECT_CLOSED"
        assert theirs() == before, f"{tool} reached the person's project: {theirs()}"
    status = agent.call("session_status")
    assert status["project"] is None and not status["mayBuild"], status
    assert theirs() == before, "asking joined the person's project"

    # A new project gets a window of its own, even beside one that is still untouched.
    agent.call("scene_new", template="empty", name="Next")
    agent.call("object_add_primitive", kind="cube", name="Ours")
    assert names(agent) == ["Ours"] and theirs() == before, theirs()
    folder.action("shut2", "close")
    agent.call("scene_open", path=saved)
    assert names(agent) == [] and theirs() == before, theirs()


@contextlib.contextmanager
def agent_program(name, folder):
    """An agent in a process of its own. Gives a function that calls a tool there."""
    code = ("import json, sys, live_agent_check as check\n"
            "agent = check.Agent(sys.argv[1])\n"
            "agent.send('initialize', protocolVersion='2025-03-26', capabilities={}, clientInfo={'name': sys.argv[2], 'version': '1'})\n"
            "for line in sys.stdin:\n"
            "    tool, refused, settings = json.loads(line)\n"
            "    print(json.dumps(agent.call(tool, refused=refused, **settings)), flush=True)\n")
    process = subprocess.Popen([sys.executable, "-B", "-c", code, str(folder / "s"), name], cwd=pathlib.Path(__file__).parent,
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def call(tool, refused=False, **settings):
        process.stdin.write(json.dumps([tool, refused, settings]) + "\n")
        process.stdin.flush()
        return json.loads(process.stdout.readline())
    try:
        yield call
    finally:
        process.stdin.close()
        process.wait(10)
        time.sleep(0.5)


def restarted_agent_joins_nothing(agent, folder):
    """An agent whose program restarts is still the one whose project was closed. Another agent joins the project in front."""
    with agent_program("claude-code", folder) as call:
        call("scene_new", template="empty", name="Gone")
        folder.action("mine", "new Mine")
        folder.action("shut3", "close")
    with agent_program("claude-code", folder) as call:
        for _ in range(2):
            answer = call("object_add_light", refused=True, kind="point", name="Lost")
            assert answer["code"] == "PROJECT_CLOSED", answer
        assert call("scene_new", template="empty", name="Fresh")["name"] == "Fresh"
    with agent_program("cursor", folder) as call:
        status = call("session_status")
        assert status["project"] and status["mayBuild"], status


def closed_app_is_told(agent, folder):
    """An agent hears that MacPoly was closed, also when it is open again, and does not find itself in another project."""
    helper = subprocess.Popen([folder / "MacPoly.app/Contents/Helpers/macpoly", "mcp", "--live", "--socket", str(folder / "s")],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    number = 0

    def call(tool, /, **settings):
        nonlocal number
        number += 1
        message = {"jsonrpc": "2.0", "id": number, "method": "tools/call", "params": {"name": tool, "arguments": settings}}
        helper.stdin.write(json.dumps(message) + "\n")
        helper.stdin.flush()
        reply = json.loads(helper.stdout.readline())
        assert reply["id"] == number, reply
        return json.loads(reply["result"]["content"][0]["text"])
    try:
        call("scene_new", template="empty", name="Lost")
        call("object_add_primitive", kind="cube", name="Ours")
        folder.app.stop()
        assert call("scene_inspect").get("code") == "APP_CLOSED"
        assert "tools" in json.dumps(call("tools_find", query="stairs")), "looking up tools needs no project"
        folder.app.start()
        for tool, settings in [("scene_inspect", {}), ("object_add_light", {"kind": "point", "name": "Lost"}), ("tools_run", {"tool": "scene_history"}), ("session_status", {})]:
            answer = call(tool, **settings)
            assert answer.get("code") == "APP_CLOSED", f"{tool}: {answer}"
        call("scene_new", template="empty", name="Fresh")
        call("object_add_primitive", kind="cube", name="Next")
        assert [item["name"] for item in call("scene_inspect")["objects"]] == ["Next"]
    finally:
        helper.stdin.close()
        helper.wait(10)


def cabin_at_sunset(agent, folder):
    """The whole story: an agent builds, the person watches, stops it, edits by hand and lets it go on."""
    agent.send("initialize", protocolVersion="2025-03-26", capabilities={}, clientInfo={"name": "claude-code", "version": "1"})
    folder.action("golden0", "look goldenHour")
    agent.call("scene_new", template="empty", name="Chess Pawn")
    agent.call("object_add_primitive", kind="cylinder", name="Base", radius=0.5, height=0.2, translation=[0, 0.1, 0])
    agent.call("object_add_primitive", kind="cone", name="Body", radiusBottom=0.4, radiusTop=0.15, height=0.9, translation=[0, 0.65, 0])
    agent.call("object_add_primitive", kind="sphere", name="Head", radius=0.28, translation=[0, 1.25, 0])
    folder.action("firstLook", "picture")
    folder.action("plain0", "look none")
    agent.call("scene_new", template="empty", name="Cabin at Sunset")
    status = agent.call("session_status")
    assert status["mayBuild"] and status["watched"], status

    def box(name, size, at, material, **more):
        agent.call("object_add_primitive", kind="cube", name=name, size=size, translation=at, material=material, **more)

    agent.call("session_say", text="First the clearing and the evening light")
    agent.call("environment_set", preset="sunset", hdriVisibleInBackground=True)
    for name, color, more in [("Grass", [0.10, 0.16, 0.05], {}), ("Logs", [0.30, 0.15, 0.07], {"surfacePattern": "stainedOakPlanks"}),
                              ("Roof", [0.10, 0.05, 0.04], {}), ("Stone", [0.25, 0.23, 0.21], {"surfacePattern": "cobblestone"}),
                              ("Door", [0.16, 0.06, 0.03], {}), ("Pine", [0.03, 0.09, 0.04], {}),
                              ("Lamplight", [1, 0.6, 0.25], {"emissive": [4, 1.9, 0.6]})]:
        agent.call("material_create", name=name, baseColor=color, roughness=0.8, **more)
    agent.call("object_add_primitive", kind="cylinder", name="Clearing", radius=30, height=0.2, segments=96, translation=[0, -0.1, 0], material="Grass")
    agent.call("object_add_light", kind="directional", name="Low Sun", intensity=3, color=[1, 0.62, 0.36], position=[-8, 3.5, 7])
    agent.call("session_say", text="Now the walls")
    box("Foundation", [4.4, 0.3, 3.4], [0, 0.15, 0], "Stone")
    box("Walls", [4, 2.2, 3], [0, 1.4, 0], "Logs")
    folder.action("building", "picture")

    # Watching means that nothing the person clicks changes the project.
    folder.action("poke1", "rename Walls Poked")
    folder.action("poke2", "panel Walls Poked")
    assert "Walls" in names(agent), "a hand edit went through while the agent was building"
    folder.action("stop", "pause")
    waiting = agent.call("session_wait", seconds=1)
    assert not waiting["mayBuild"], waiting
    assert "Walls" in names(agent), "looking has to work while paused"
    folder.action("paused", "picture")
    folder.action("take", "takeOver")
    folder.action("byhand", "rename Walls CabinWalls")
    folder.action("yours", "picture")
    folder.action("back", "handBack")
    news = agent.call("session_wait")
    assert news["mayBuild"] and any("CabinWalls" in line for line in news["personChanged"]), news

    # The last step is the person's, so the agent may not take it back.
    assert agent.call("scene_undo", refused=True)["code"] == "NOT_YOUR_STEP"
    before = agent.call("scene_history")["undoCount"]
    agent.call("session_say", text="Roof, door and windows")
    agent.call("object_add_primitive", kind="cone", name="Roof", radiusBottom=3.35, radiusTop=0, height=1.7, segments=4,
               translation=[0, 3.35, 0], rotationDegrees=[0, 45, 0], scale=[1, 1, 1], material="Roof")
    assert agent.call("scene_history")["undoCount"] == before + 1, "one call has to be one undo step"
    box("Door", [0.8, 1.6, 0.1], [0, 1.1, 1.52], "Door")
    box("Step", [1.2, 0.15, 0.6], [0, 0.08, 2.0], "Stone")
    box("Window Left", [0.7, 0.7, 0.08], [-1.25, 1.5, 1.52], "Lamplight")
    box("Window Right", [0.7, 0.7, 0.08], [1.25, 1.5, 1.52], "Lamplight")
    box("Chimney", [0.5, 1.6, 0.5], [1.2, 3.7, -0.5], "Stone")
    agent.call("session_say", text="A few pines around it")
    for index, (x, z, size) in enumerate([(-4, -2, 1.2), (-3.2, -4, 1.5), (3.8, -3, 1.4), (4.6, -0.6, 1), (-5, 1, 0.9), (0.6, -5, 1.6)], 1):
        agent.call("object_add_primitive", kind="cone", name=f"Pine {index}", radiusBottom=0.9 * size, radiusTop=0, height=2.6 * size,
                   translation=[x, 1.3 * size, z], material="Pine")
    folder.action("finished", "picture")
    # People start with this look. Tests start plain.
    folder.action("golden", "look goldenHour")
    folder.action("goldenHour", "picture")
    folder.action("plain", "look none")
    folder.action("settings", "settings")

    # The person's own undo takes back one whole step.
    folder.action("back1", "undo")
    folder.action("take2", "takeOver")
    folder.action("back2", "undo")
    assert "Pine 6" not in names(agent)


def one_undo_takes_one_step(agent, folder):
    """Each step of the agent, and each of the person's, is one step in the Edit menu, also when no key or click comes in between."""
    agent.call("scene_new", template="empty", name="Steps")
    folder.action("both", "together")
    for number in range(1, 5):
        agent.call("object_add_primitive", kind="cube", name=f"Slow{number}")
    agent.call("build_steps", label="Pair", steps=[{"op": "object.add", "name": name, "primitive": "cube"} for name in ("Left", "Right")])
    slow = [f"Slow{number}" for number in range(1, 5)]
    rows = [slow[:count] for count in range(5)] + [sorted(slow + ["Left", "Right"])]

    def step(way, expected):
        folder.action(f"{way}{time.time()}", way)
        assert sorted(names(agent)) == expected, f"{way}: {sorted(names(agent))} instead of {expected}"

    for expected in reversed(rows[:-1]):
        step("undo", expected)
    for expected in rows[1:]:
        step("redo", expected)
    # A drag by hand goes through many places and is one step. The agent's next one stays apart from it.
    folder.action("drag", "drag Slow1")
    agent.call("object_add_primitive", kind="cube", name="After")
    step("undo", rows[-1])

    def height():
        file = f"height{time.time()}"
        folder.action(file, "edited")
        return json.loads((folder / f"{file}.json").read_text())["heights"]["Slow1"]
    assert abs(height() - 3) < 0.01, height()
    step("undo", rows[-1])
    assert height() == 0, "a drag has to go back in one step"
    step("undo", rows[-2])


def view_follows_one_step(agent, folder):
    """Work that arrives in a single call comes into view by itself, wherever the view was before."""
    agent.call("scene_new", template="empty", name="In One Go")
    folder.action("sky", "sky")
    steps = []
    for name, primitive, at, size in [("Floor", "cube", [0, -0.1, 0], [6, 0.1, 5]), ("Walls", "cube", [0, 1, 0], [2, 1, 1.5]), ("Chimney", "cylinder", [1, 3, 0], [0.2, 0.6, 0.2])]:
        steps += [{"op": "object.add", "name": name, "primitive": primitive}, {"op": "object.transform", "id": name, "translation": at, "scale": size}]
    agent.call("build_steps", label="Cabin", steps=steps)
    limit, count = time.time() + 15, 0
    while True:
        time.sleep(0.5)
        count += 1
        folder.action(f"follow{count}", "view")
        view = json.loads((folder / f"follow{count}.json").read_text())
        if not view["moving"]:
            break
        assert time.time() < limit, f"the view never came to rest: {view}"
    off = max(abs(a - b) for a, b in zip(view["drawn"], view["wanted"]))
    assert off < 0.001 and view["shown"] == view["all"] == 3, f"the picture does not show the work: {view}"


def closing_takes_nothing_back(agent, folder):
    """Command-W asks about unsaved work. Whatever was done before or meanwhile is still there after Cancel."""
    def ask(name, words="askToClose", meanwhile=lambda: time.sleep(2)):
        folder.action(name, words)
        meanwhile()
        folder.action(f"{name}Cancel", "keepOpen")
        assert (folder / f"{name}Cancel.asked").exists(), "MacPoly did not ask about unsaved work"
        time.sleep(1)

    problems = []
    for kind in ("new", "saved"):
        agent.call("scene_new", template="empty", name=f"Closing {kind}")
        if kind == "saved":
            agent.call("scene_save", path=str(folder / "Asked.macpoly"))
        for index in range(1, 6):
            agent.call("object_add_primitive", kind="cube", name=f"Stone {index}", translation=[index, 0, 0])
        done = names(agent)

        def build():
            for index in range(6, 16):
                answer = agent.send("tools/call", name="object_add_primitive",
                                    arguments={"kind": "cube", "name": f"Stone {index}", "translation": [index, 0, 0]})
                if answer["isError"]:
                    problems.append(f"{kind}: closing got in the agent's way: {answer['content'][0]['text']}")
                else:
                    done.append(f"Stone {index}")
                time.sleep(0.15)
        ask(f"{kind}Agent", meanwhile=build)
        lost = set(done) - set(names(agent))
        if lost:
            problems.append(f"{kind}: {len(lost)} of {len(done)} objects of the agent are gone")

        # The person's own edits: one a while before closing, one in the same moment.
        folder.action(f"{kind}Mine", "takeOver")
        folder.action(f"{kind}Label", "renameFirst Mine")
        time.sleep(2)
        count = agent.call("scene_history")["undoCount"]
        ask(f"{kind}Quiet")
        if "Mine" not in names(agent) or agent.call("scene_history")["undoCount"] != count:
            problems.append(f"{kind}: the person's edit before closing is gone")
        else:
            ask(f"{kind}Same", "editAndClose Mine Newest")
            if "Newest" not in names(agent):
                problems.append(f"{kind}: the person's edit at the moment of closing is gone")
        # A move that is still open, with Apply Preview in the question about it.
        def height(name):
            folder.action(name, "edited")
            return json.loads((folder / f"{name}.json").read_text())["heights"]["Raised"]
        folder.action(f"{kind}Name", "renameFirst Raised")
        folder.action(f"{kind}Rest", "nudge")
        ask(f"{kind}Apply", "previewAndClose Raised")
        start = height(f"{kind}Moved")
        if abs(start - 3) > 0.01:
            problems.append(f"{kind}: a preview applied while closing is gone after Cancel")
        # Again, this time with Save.
        folder.action(f"{kind}Again", "previewAndClose Raised")
        time.sleep(1)
        folder.action(f"{kind}Store", f"saveAs Applied-{kind}.macpoly")
        time.sleep(2)
        folder.action(f"{kind}Leave", "keepOpen")
        folder.action(f"{kind}Back", "handBack")
        folder.action(f"{kind}Shut", "close")
        agent.call("scene_open", path=str(folder / f"Applied-{kind}.macpoly"))
        saved = height(f"{kind}Read")
        if abs(saved - start - 3) > 0.01:
            problems.append(f"{kind}: a preview applied while closing is missing from the saved file, {saved} instead of {start + 3}")
    assert not problems, problems


def closed_project_stays_closed(agent, folder):
    """An edit meant for a project that the person closed never lands in another open one."""
    kept = str(folder / "Kept.macpoly")
    agent.call("scene_new", template="empty", name="Kept")
    agent.call("object_add_primitive", kind="cube", name="Theirs")
    agent.call("scene_save", path=kept)
    agent.call("scene_new", template="empty", name="Closing")
    agent.call("object_add_primitive", kind="cube", name="Ours")
    folder.action("hold", "pause")
    answers = []
    waiting = threading.Thread(target=lambda: answers.append(agent.call("object_add_primitive", refused=True, kind="cube", name="Lost")))
    waiting.start()
    time.sleep(1)
    folder.action("gone", "close")
    folder.action("goOn", "handBack")
    waiting.join(30)
    assert answers and answers[0]["code"] == "PROJECT_CLOSED", answers
    assert not agent.call("session_say", text="Now the roof")["shown"], "nobody can see it"
    agent.call("scene_open", path=kept)
    assert agent.call("session_say", text="Now the roof")["shown"]
    assert names(agent) == ["Theirs"], "the edit landed in another project"


STAIRS = """import macpoly, math, time

# A spiral staircase around a post
with macpoly.script("Build a spiral staircase", needs=["document.edit", "material.edit"]) as scene:
    oak = scene.add_material("Oak", base_color=(0.62, 0.42, 0.24, 1), roughness=0.55)
    post = scene.add("Post", "cylinder", position=(0, 1.6, 0), scale=(0.1, 1.6, 0.1))
    post.set_material(oak)
    for i in range(16):
        turn = i * math.pi / 8
        step = scene.add(f"Step {i + 1}", "cube", position=(0.7 * math.cos(turn), 0.2 * i + 0.1, -0.7 * math.sin(turn)),
                         rotation=(0, math.sin(turn / 2), 0, math.cos(turn / 2)), scale=(1.2, 0.06, 0.4))
        step.set_material(oak)
        time.sleep(PAUSE)
    print("16 steps")
"""


def scripts_ask_first(agent, folder):
    """The person reads every script, watches it build on a copy, and can pause or stop it."""
    agent.send("initialize", protocolVersion="2025-03-26", capabilities={}, clientInfo={"name": "claude-code", "version": "1"})
    agent.call("scene_new", template="empty", name="Staircase")
    quick, slow = STAIRS.replace("PAUSE", "0"), STAIRS.replace("PAUSE", "0.4")

    def send(text):
        return agent.call("script_run", script=text, language="py", label="Build a spiral staircase")

    def wait(state):
        limit = time.time() + 40
        while time.time() < limit:
            reply = agent.call("script_wait", seconds=1)
            if reply["state"] == state:
                return reply
        raise AssertionError(f"the script never got to {state}: {reply}")

    guide = agent.call("script_guide", language="py")
    assert not guide["allowed"] and len(guide["examples"]) == 2 and "def add(" in guide["methods"], guide
    assert agent.call("script_run", refused=True, script=quick, language="py", label="Stairs")["code"] == "SCRIPTS_ARE_OFF"
    folder.action("allow", "allowScripts on")

    # script_run waits for an answer, so the person answers while the agent is waiting.
    def answer_later(words, seconds=1.5):
        thread = threading.Timer(seconds, folder.action, (f"answer{time.time()}", words))
        thread.start()
        return thread

    later = answer_later("declineScript")
    assert send(quick)["state"] == "declined" and names(agent) == []
    later.join()

    steps = [threading.Timer(1.5, folder.action, ("question", "picture")), threading.Timer(7, folder.action, ("yes", "runScript")),
             threading.Timer(10, folder.action, ("held", "pause"))]
    for step in steps:
        step.start()
    begun = threading.Thread(target=lambda: replies.append(send(slow)))
    replies = []
    begun.start()
    for step in steps:
        step.join()
    folder.action("script", "picture")
    folder.action("goon", "handBack")
    begun.join()
    assert replies[0]["state"] == "done" and "16 steps" in replies[0]["output"], replies
    assert len(names(agent)) == 17, names(agent)
    history = agent.call("scene_history")
    assert history["undoCount"] == 1 and history["undoActionName"] == "Claude: Build a spiral staircase", history
    agent.call("scene_undo")
    assert names(agent) == []

    # Stopping leaves nothing behind.
    for later in [answer_later("runScript"), answer_later("stopScript", 5)]:
        pass
    assert send(slow)["state"] == "stopped" and names(agent) == []
    later.join()
    later = answer_later("runScript")
    broken = agent.call("script_run", refused=True, script=quick.replace("scene.add(", "scene.ad(", 1), language="py", label="Broken")
    later.join()
    assert broken["state"] == "failed" and broken["line"] == 6 and names(agent) == [], broken

    # A script that MacPoly cannot read a list from never reaches the person, and nobody has to answer.
    for unclear, says in [(quick.replace('["document.edit", "material.edit"]', "list(open('needs'))"), "plain list"), (quick.replace(', "material.edit"', ""), "material.edit (line")]:
        refusal = agent.call("script_run", refused=True, script=unclear, language="py", label="Unclear")
        assert refusal["code"] == "INVALID_SCRIPT" and says in refusal["message"], refusal

    # The question goes away with its project, and the agent is not stuck.
    later = answer_later("close")
    assert send(quick)["state"] == "stopped"
    later.join()
    assert agent.call("script_run", refused=True, script=quick, language="py", label="Stairs")["code"] == "PROJECT_CLOSED"
    agent.call("scene_new", template="empty", name="After")
    folder.action("deny", "allowScripts off")
    assert agent.call("script_run", refused=True, script=quick, language="py", label="Stairs")["code"] == "SCRIPTS_ARE_OFF"


def allowed_scripts_run_until_they_change(agent, folder):
    """An allowed script runs without a question, and the smallest change brings the question back."""
    agent.send("initialize", protocolVersion="2025-03-26", capabilities={}, clientInfo={"name": "claude-code", "version": "1"})
    agent.call("scene_new", template="empty", name="Allowed")
    folder.action("allow2", "allowScripts on")
    text, count = STAIRS.replace("PAUSE", "0"), 0

    def send(text, answer=None, label="Build a spiral staircase"):
        """Without an answer nobody is there, so a script that asks stays asking."""
        nonlocal count
        count += 1
        later = threading.Timer(2, folder.action, (f"reply{count}", answer)) if answer else None
        if later:
            later.start()
        reply = agent.call("script_run", script=text, language="py", label=label)
        if later:
            later.join()
        return reply

    def asks(text, picture=None):
        """Whether MacPoly asks, answered with no."""
        nonlocal count
        count += 1
        steps = [threading.Timer(3, folder.action, (picture, "picture"))] if picture else []
        steps.append(threading.Timer(6 if picture else 2, folder.action, (f"no{count}", "declineScript")))
        for step in steps:
            step.start()
        state = agent.call("script_run", script=text, language="py", label="Build a spiral staircase")["state"]
        for step in steps:
            step.join()
        return state == "declined"

    # Running it once is no permission for the next time.
    assert send(text, "runScript")["state"] == "done"
    agent.call("scene_undo")
    assert asks(text)
    assert send(text, "allowScript")["state"] == "done"
    agent.call("scene_undo")
    started = time.time()
    assert send(text, label="Something else")["state"] == "done", "an allowed script has to run by itself"
    assert time.time() - started < 40 and len(names(agent)) == 17
    history = agent.call("scene_history")
    assert history["undoCount"] == 1 and history["undoActionName"] == "Claude: Build a spiral staircase", f"the agent renamed an allowed script: {history}"
    agent.call("scene_undo")

    # A script's many edits are one step, and the agent's next step stays apart from it.
    assert send(text)["state"] == "done"
    agent.call("object_add_primitive", kind="cube", name="After")
    folder.action("both", "together")
    folder.action("backOne", "undo")
    assert len(names(agent)) == 17 and "After" not in names(agent), names(agent)
    folder.action("backScript", "undo")
    assert names(agent) == []
    folder.action("again", "redo")
    assert len(names(agent)) == 17
    folder.action("backAgain", "undo")
    assert names(agent) == []

    # One character, and a line that looks the same.
    assert asks(text.replace("0.55", "0.56"), "changed")
    assert asks(text + " ") and asks(text.replace("\n", "\r\n"), "endings")
    # Hebrew works through escapes, and the refusal says how. A letter that can pass for another is marked.
    agent.call("object_add_primitive", kind="cube", name="\u05d1\u05d9\u05ea")
    find = 'import macpoly\nwith macpoly.script("Find", needs=["document.read", "document.edit"]) as scene:\n    scene.add("\u05d1\u05d9\u05ea 2", "cube")\n    print(sorted(o.name for o in scene.objects()))\n'
    refusal = agent.call("script_run", refused=True, script=find, language="py", label="Find")
    assert "\\u05D1" in refusal["message"], refusal
    done = send(find.replace("\u05d1\u05d9\u05ea", "\\u05D1\\u05D9\\u05EA"), "runScript", label="Find")
    assert done["state"] == "done" and "\u05d1\u05d9\u05ea 2" in names(agent) and "'\u05d1\u05d9\u05ea'" in done["output"], done
    assert asks(text.replace("post", "p\u043est"), "lookAlike")
    # The file of a project says nothing about it, wherever the project goes.
    kept = folder / "Shared.macpoly"
    agent.call("scene_save", path=str(kept))
    for file in [kept, *kept.rglob("*")] if kept.is_dir() else [kept]:
        data = file.read_bytes() if file.is_file() else b""
        assert b"approvedScripts" not in data and b"spiral" not in data, file
    # An allowed script stays in its sandbox.
    nosy = "import macpoly, socket, pathlib\n" + """
for name, way in [("network", lambda: socket.create_connection(("1.1.1.1", 443), 3)), ("files", lambda: list(pathlib.Path("/Users").iterdir()))]:
    try:
        way()
        print(name, "open")
    except OSError:
        print(name, "closed")
with macpoly.script("Look around", needs=["document.read"]) as scene:
    print(len(scene.objects()), "objects")
"""
    send(nosy, "allowScript", label="Look around")
    output = send(nosy, label="Look around")["output"]
    assert "network closed" in output and "files closed" in output, output
    folder.action("allowedList", "settings")

    # After the person's own Stop it asks again, and Run Once does not change that.
    slow = STAIRS.replace("PAUSE", "0.4")
    assert send(slow, "allowScript")["state"] == "done"
    agent.call("scene_undo")
    replies = []
    runs = threading.Thread(target=lambda: replies.append(send(slow)))
    runs.start()
    time.sleep(2)
    folder.action("allowedRun", "picture")
    folder.action("enough", "stopScript")
    runs.join()
    assert replies[0]["state"] == "stopped", replies
    assert asks(slow), "a script that the person stopped has to ask"
    folder.action("forget", "forgetScripts")
    assert asks(text)


def two_agents_share_one_project(agent, folder):
    """The question, Stop and the other buttons of one agent stay in reach whatever a second agent does."""
    count, title = 0, "Shared Work"

    def caption():
        nonlocal count
        count += 1
        folder.action(f"caption{count}", "projects")
        found = [item for item in json.loads((folder / f"caption{count}.json").read_text()) if pathlib.Path(item["name"]).stem == title]
        assert len(found) == 1, found
        return found[0]["agent"], found[0]["asks"], found[0]["runsScript"]

    def until(wanted, seconds=20):
        limit = time.time() + seconds
        while (now := caption()) != wanted:
            assert time.time() < limit, f"the caption shows {now}, not {wanted}"
            time.sleep(0.2)

    slow = STAIRS.replace("PAUSE", "0.5")
    script = {"script": slow, "language": "py", "label": "Stairs"}
    asking, running, theirs = ("Claude", True, False), ("Claude", False, True), ("Cursor", False, False)
    folder.action("allow3", "allowScripts on")
    with agent_program("cursor", folder) as second:
        with agent_program("claude-code", folder) as first:
            # Nothing was built yet, so only the open question tells that the first agent is at work.
            path = str(folder / f"{title}.macpoly")
            first("scene_new", template="empty", name=title)
            first("scene_save", path=path)
            asks = threading.Thread(target=first, args=("script_run",), kwargs=script)
            asks.start()
            until(asking)
            second("scene_open", path=path)
            assert second("scene_inspect")["objects"] == [] and caption() == asking, "a look took the question away"
            for tool, settings in [("object_add_primitive", {"kind": "cube", "name": "Beside"}), ("script_run", script)]:
                assert second(tool, refused=True, **settings)["code"] == "ANOTHER_AGENT_IS_BUILDING"
                assert caption() == asking, f"{tool} took the question away"
            folder.action("twoAgents", "picture")
            folder.action("yes3", "runScript")
            until(running)
            second("scene_inspect")
            second("session_status")
            assert caption() == running, "a look took Stop away"
            # A third agent that comes and goes leaves the caption alone.
            with agent_program("codex", folder) as third:
                third("scene_open", path=path)
                assert caption() == running
            assert caption() == running, "an agent that quit took the caption with it"
            folder.action("stop3", "stopScript")
            asks.join(60)
            assert first("script_wait", seconds=1)["state"] == "stopped"
            # Hand Back stays in reach, too.
            first("object_add_primitive", kind="cube", name="Ours")
            folder.action("mine3", "takeOver")
            second("scene_inspect")
            assert caption()[0] == "Claude", "a look took Hand Back away"
            folder.action("yours3", "handBack")
        # The first agent quit, so the second one has the caption and may build.
        until(theirs)
        second("object_add_primitive", kind="cube", name="Beside")

        # An agent that quits with its question open takes the question with it, and nothing else.
        title = "Left Behind"
        with agent_program("claude-code", folder) as first:
            path = str(folder / f"{title}.macpoly")
            first("scene_new", template="empty", name=title)
            first("scene_save", path=path)
            second("scene_open", path=path)
            assert first("script_run", **script)["state"] == "asking"
            assert caption() == asking
        until(theirs)
        second("object_add_primitive", kind="cube", name="After")

        # Both wait while the person drags. When that ends, only one of them goes on.
        title = "Both Waiting"
        with agent_program("claude-code", folder) as first:
            path = str(folder / f"{title}.macpoly")
            first("scene_new", template="empty", name=title)
            first("scene_save", path=path)
            second("scene_open", path=path)
            folder.action("drag", "tool on")
            answers = []
            waiting = [threading.Thread(target=lambda call=call, name=name: answers.append(call("object_add_primitive", refused=None, kind="cube", name=name)))
                       for call, name in [(first, "One"), (second, "Two")]]
            for thread in waiting:
                thread.start()
            time.sleep(2)
            assert not answers, f"an edit did not wait for the person: {answers}"
            folder.action("letGo", "tool off")
            for thread in waiting:
                thread.join(30)
            assert [answer.get("code") for answer in answers].count("ANOTHER_AGENT_IS_BUILDING") == 1, answers
            assert len(first("scene_inspect")["objects"]) == 1
    folder.action("deny3", "allowScripts off")


def closed_input_takes_the_question_back(agent, folder):
    """A program that closes its input will not hear an answer. Its question goes at once, and pressing Run is too late."""
    folder.action("allow4", "allowScripts on")
    helper = subprocess.Popen([folder / "MacPoly.app/Contents/Helpers/macpoly", "mcp", "--live", "--socket", str(folder / "s")],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def send(number, tool, **settings):
        helper.stdin.write(json.dumps({"jsonrpc": "2.0", "id": number, "method": "tools/call", "params": {"name": tool, "arguments": settings}}) + "\n")
        helper.stdin.flush()

    def asks(name):
        folder.action(name, "projects")
        return any(item["asks"] for item in json.loads((folder / f"{name}.json").read_text()))
    try:
        send(1, "scene_new", template="empty", name="Hanging Up")
        helper.stdout.readline()
        send(2, "script_run", script=STAIRS.replace("PAUSE", "0"), language="py", label="Stairs")
        time.sleep(4)
        assert asks("hanging"), "there is no question to take back"
        closed = time.time()
        helper.stdin.close()
        time.sleep(0.5)
        folder.action("late", "runScript")
        assert not asks("hungUp"), "the question outlived its agent"
        helper.wait(10)
        assert time.time() - closed < 10, "the helper went on waiting"
        reply = json.loads(json.loads(helper.stdout.readline())["result"]["content"][0]["text"])
        assert reply["state"] == "stopped", reply
    finally:
        if helper.poll() is None:
            helper.kill()
    folder.action("deny4", "allowScripts off")


def given_up_calls_are_done_once(agent, folder):
    """A cancelled call leaves nothing. After a timeout or a lost connection a repeat gets the finished answer."""
    path = str(folder / "s")

    def attempt(give_up):
        agent.call("scene_new", template="empty", name="Given Up")
        agent.call("object_add_primitive", kind="uvSphere", name="Rock")
        settings = {"action": "run", "object": "Rock", "pieces": 300, "seed": 3}
        slow = Agent(path)
        slow.number = 9000
        slow.line.sendall((json.dumps({"jsonrpc": "2.0", "id": 9001, "method": "tools/call", "params": {"name": "object_shatter", "arguments": settings}}) + "\n").encode())
        time.sleep(0.15)
        if give_up is None:
            slow.reader.close()
            slow.line.close()
        else:
            notice = Agent(path)
            notice.line.sendall((json.dumps({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": 9001, "reason": give_up}}) + "\n").encode())
            notice.line.shutdown(socket.SHUT_WR)
            assert notice.reader.readline() == ""
            slow.line.shutdown(socket.SHUT_WR)
            assert slow.reader.readline() == "", "a call the agent gave up on got an answer"
        limit = time.time() + 60
        while give_up is None and len(names(agent)) < 2:
            assert time.time() < limit, "the work did not go on"
            time.sleep(0.1)
        time.sleep(0.5)
        before = len(names(agent))
        text = agent.send("tools/call", name="object_shatter", arguments=settings)["content"]
        after, groups = len(names(agent)), agent.call("object_shatter", action="inspect")["groups"]
        assert len(groups) == 1 and after == 1 + len(groups[0]["pieces"]), f"{before} objects, then {after}, in {len(groups)} groups"
        return before, any("already done" in part.get("text", "") for part in text)

    before, was_done = attempt("The user pressed Stop")
    # A very quick Mac may finish before the cancel arrives. Then the answer has to be kept.
    assert was_done == (before > 1), f"{before} objects after the cancel, kept {was_done}"
    assert attempt("McpError: MCP error -32001: Request timed out")[1], "the answer was lost after a timeout"
    assert attempt(None)[1], "the answer was lost with the connection"


CHECKS = [two_agents_share_one_project, closed_input_takes_the_question_back, closing_takes_nothing_back, one_undo_takes_one_step, view_follows_one_step, open_projects_are_kept, closed_project_stays_closed, closed_between_calls, restarted_agent_joins_nothing, cabin_at_sunset, closed_app_is_told, scripts_ask_first, allowed_scripts_run_until_they_change, given_up_calls_are_done_once]


class App:
    """The copy of MacPoly that runs in a folder."""
    def __init__(self, folder, environment):
        self.folder, self.environment, self.process = folder, environment, None

    def start(self):
        socket_path = self.folder / "s"
        socket_path.unlink(missing_ok=True)
        with open(self.folder / "log", "a") as log:
            self.process = subprocess.Popen([self.folder / "MacPoly.app/Contents/MacOS/MacPoly"], env=self.environment, stdout=log, stderr=log)
        limit = time.time() + 30
        while not socket_path.exists():
            if self.process.poll() is not None or time.time() > limit:
                sys.exit("MacPoly did not open its socket:\n" + (self.folder / "log").read_text()[-2000:])
            time.sleep(0.2)

    def stop(self):
        if self.process:
            self.process.kill()
            self.process.wait()


class Folder(type(pathlib.Path())):
    app = None

    def action(self, name, words):
        """What the person does. The app answers by removing the file."""
        file = self / f"{name}.do"
        hidden = self / f"{name}.tmp"
        hidden.write_text(words)
        hidden.rename(file)
        limit = time.time() + 20
        while file.exists():
            assert time.time() < limit, f"the app did not do {words}"
            time.sleep(0.05)
        assert words != "picture" or (self / f"{name}.png").exists(), "the agent's window is not in front"


@contextlib.contextmanager
def running_app(app=None):
    """Runs a copy of the app off screen and hands over its folder and socket."""
    app = pathlib.Path(app or ".build/dd/Build/Products/Debug/MacPoly.app").resolve()
    # A socket path has to stay short.
    folder = Folder(tempfile.mkdtemp(prefix="mpa", dir="/tmp"))
    path = str(folder / "s")
    try:
        # From an external drive macOS may ask the person for access, so a copy on this one runs.
        subprocess.run(["ditto", app, folder / "MacPoly.app"], check=True)
        environment = {**os.environ, "MACPOLY_ISOLATED_DEFAULTS": "1", "MACPOLY_OFFSCREEN": "1", "MACPOLY_SKIP_RECOVERY_DIALOG": "1",
                       "MACPOLY_RECOVERY_DIR": str(folder / "recovery"), "MACPOLY_MCP_SOCKET": path, "MACPOLY_CHECK_DIR": str(folder)}
        folder.app = App(folder, environment)
        try:
            folder.app.start()
            yield folder, path
        finally:
            folder.app.stop()
    finally:
        shutil.rmtree(folder)


def main():
    failed = 0
    with running_app(sys.argv[1] if len(sys.argv) > 1 else None) as (folder, path):
        only = os.environ.get("MACPOLY_CHECK_ONLY", "").split()
        for check in [check for check in CHECKS if not only or check.__name__ in only]:
            try:
                check(Agent(path), folder)
                print("passed", check.__name__)
            except Exception as problem:  # Report every check, then fail once.
                failed += 1
                print("FAILED", check.__name__, repr(problem))
        pictures = os.environ.get("MACPOLY_CHECK_PICTURES")
        for picture in folder.glob("*.png") if pictures else []:
            shutil.copy(picture, pictures)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
