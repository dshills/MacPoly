#!/usr/bin/env python3
"""Lets a real agent build in an off-screen MacPoly, to see how it gets on.

    python3 Scripts/real_agent_check.py claude|codex results-folder ["what to build"]

Uses the agent that is installed and signed in, and spends its owner's usage. MacPoly is added for this run only,
so the agent's settings stay as they are. Keeps the agent's own log and pictures of the live view.
"""
import json, os, pathlib, shutil, signal, subprocess, sys, time
from live_agent_check import running_app

LIMIT = 540


def command(agent, helper, path, wish):
    settings = {"command": str(helper), "args": ["mcp", "--live", "--socket", path]}
    if agent == "claude":
        return ["claude", "-p", wish, "--mcp-config", json.dumps({"mcpServers": {"macpoly": settings}}), "--strict-mcp-config",
                "--tools", "", "--allowedTools", "mcp__macpoly", "--setting-sources", "", "--no-session-persistence",
                "--output-format", "stream-json", "--verbose"]
    server = "mcp_servers.macpoly."
    return ["codex", "exec", "--ignore-user-config", "--ephemeral", "--skip-git-repo-check", "-s", "read-only", "--json",
            "-c", server + "command=" + json.dumps(settings["command"]), "-c", server + "args=" + json.dumps(settings["args"]),
            "-c", server + 'default_tools_approval_mode="approve"', wish]


def main():
    agent, results = sys.argv[1], pathlib.Path(sys.argv[2])
    wish = sys.argv[3] if len(sys.argv) > 3 else "Build me a small cabin at sunset in MacPoly."
    results.mkdir(parents=True, exist_ok=True)
    # A session that runs this check must not lend its own sign-in to the agent.
    environment = {key: value for key, value in os.environ.items() if not key.startswith(("CLAUDE", "ANTHROPIC", "CODEX", "OPENAI"))}
    with running_app(os.environ.get("MACPOLY_CHECK_APP", None)) as (folder, path):
        empty = folder / "work"
        empty.mkdir()
        helper = folder / "MacPoly.app/Contents/Helpers/macpoly"
        started, number = time.time(), 0
        with open(results / "agent.jsonl", "w") as log, open(results / "errors.txt", "w") as errors:
            process = subprocess.Popen(command(agent, helper, path, wish + " Don't save or export any files."), cwd=empty,
                                       env=environment, stdin=subprocess.DEVNULL, stdout=log, stderr=errors, start_new_session=True)
            try:
                while process.poll() is None and time.time() - started < LIMIT:
                    time.sleep(1)
                    if time.time() - started > 45 * (number + 1):
                        number += 1
                        try: folder.action(f"{number:02}", "picture")
                        except AssertionError as problem: print("no picture:", problem)
                print("finished" if process.poll() is not None else "stopped at the time limit", "after", round(time.time() - started), "seconds, exit", process.poll())
            finally:
                # Ends this run and what it started, and never another session of the same agent.
                try: os.killpg(process.pid, signal.SIGTERM)
                except ProcessLookupError: pass
                process.wait()
        time.sleep(3)
        try: folder.action("last", "picture")
        except AssertionError as problem: print("no picture:", problem)
        for picture in folder.glob("*.png"):
            shutil.copy(picture, results)


main()
