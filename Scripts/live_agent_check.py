#!/usr/bin/env python3
"""Drives a Debug build of MacPoly over a private socket, the way an agent does.

    python3 Scripts/live_agent_check.py [path/to/MacPoly.app]

The app runs off screen with throwaway settings, recovery files and socket, so it touches nothing of the person's.
It draws its canvas, so it uses graphics. Exits with 1 when a check fails.
"""
import json, os, pathlib, shutil, socket, subprocess, sys, tempfile, time


class Agent:
    def __init__(self, path):
        self.line, self.number = socket.socket(socket.AF_UNIX), 0
        self.line.settimeout(40)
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
        result = self.send("tools/call", name=tool, arguments=settings)
        text = result["content"][0]["text"]
        assert result["isError"] == refused, f"{tool}: {text}"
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


CHECKS = [open_projects_are_kept]


def main():
    app = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".build/dd/Build/Products/Debug/MacPoly.app").resolve()
    # A socket path has to stay short.
    folder = pathlib.Path(tempfile.mkdtemp(prefix="mpa", dir="/tmp"))
    path = str(folder / "s")
    # From an external drive macOS may ask the person for access, so a copy on this one runs.
    subprocess.run(["ditto", app, folder / "MacPoly.app"], check=True)
    app = folder / "MacPoly.app"
    environment = {**os.environ, "MACPOLY_ISOLATED_DEFAULTS": "1", "MACPOLY_OFFSCREEN": "1", "MACPOLY_SKIP_RECOVERY_DIALOG": "1",
                   "MACPOLY_RECOVERY_DIR": str(folder / "recovery"), "MACPOLY_MCP_SOCKET": path}
    failed = 0
    with open(folder / "log", "w") as log:
        process = subprocess.Popen([app / "Contents/MacOS/MacPoly"], env=environment, stdout=log, stderr=log)
        try:
            limit = time.time() + 30
            while not os.path.exists(path):
                if process.poll() is not None or time.time() > limit:
                    sys.exit("MacPoly did not open its socket:\n" + (folder / "log").read_text()[-2000:])
                time.sleep(0.2)
            for check in CHECKS:
                try:
                    check(Agent(path), folder)
                    print("passed", check.__name__)
                except Exception as problem:  # Report every check, then fail once.
                    failed += 1
                    print("FAILED", check.__name__, repr(problem))
        finally:
            process.kill()
            process.wait()
    shutil.rmtree(folder)
    sys.exit(1 if failed else 0)


main()
