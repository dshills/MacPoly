# Scripting in any language

Status: design, 23 December 2026. Branch `claude/scripting`.

## The end goal

An artist writes a script in a language they like, presses **Run**, sees the scene change, and can take it all back with one **Undo**. The same script runs from the command line without opening the app. A script that crashes, hangs or asks for something wrong leaves the project as it was.

Working backwards from that:

1. One Undo means the whole script works on a copy, which is applied in one step at the end.
2. Working on a copy means MacPoly keeps a *session* open while the script runs.
3. Any language means the script is an ordinary program that talks to the session over something every language has: a local socket and JSON.
4. Client code that never drifts from the app means one machine-readable description of the commands, which clients are generated from.

There is no compatibility with Blender's scripts or add-ons and no conversion guide. The commands follow MacPoly's own model.

## What exists, and what we do with it

| Exists | Decision |
| --- | --- |
| Automation version 1 (`AutomationRegistry`): JSON commands for objects, meshes, materials and modifiers, planned on a copy. The console, command line, MCP, Python client and extensions use it. | **Build on it.** These are the shared commands. Scripting adds the session, the description and more commands over time. |
| Extension permissions (`ExtensionPermission`) | **Reuse the names and rules.** |
| Live MCP socket, 306 tools | **Leave alone.** The tools are shaped for AI assistants and each one is its own undo step. Its line-based socket code is reused. |
| `Scripts/Python/macpoly` | **Keep working.** It sends one batch per process launch, so a script cannot read a result and carry on. The new client replaces it for new scripts. |
| Python subset console | **Keep until the new console works**, then propose removing it. It is not Python and it imitates `bpy`. |
| JavaScript extensions | **Leave alone.** They are sandboxed packages for sharing. Scripts are the owner's own programs. |

## Domain model

| Term | Meaning |
| --- | --- |
| **Project** | The open document. It has an ID and a revision that changes with every edit. |
| **Object** | A named thing in the scene with a position, rotation, scale and optional parent. |
| **Mesh** | The geometry of an object. Several objects can share one. |
| **Material** | A named surface, put on an object's material slot. |
| **Modifier** | A live, reorderable change to an object's shape. |
| **Selection** | An ordered list of objects. The last is the active one. |
| **Script** | A program in any language, started by MacPoly. |
| **Session** | One run of a script against one project. Holds the staged copy, the permissions and the label. |
| **Command** | One named request, such as `material.add`. Changes the staged copy or reads from it. |
| **Batch** | One to 512 commands that succeed or fail together. |

A session is the aggregate. It moves through `waiting`, `open`, then exactly one of `finished` or `discarded`. Nothing outside it can see the staged copy, and the project only changes on `finished`.

Objects, meshes, materials and modifiers are named by UUID. The script picks the ID of anything it creates, so it can use the ID in the same batch. Clients do this for the author.

## How a script connects

MacPoly starts the script, from the app or with `macpoly script run`. For each run it makes a Unix socket in a new folder that only this user can open, and passes two environment variables:

- `MACPOLY_SOCKET`: the path of the socket
- `MACPOLY_TOKEN`: a random secret for this run

It accepts one connection, checks that the other end belongs to the same user, and removes the socket when the run ends. **Nothing listens when no script runs**, and nothing listens on the network. Standard output and error stay free for `print`, and the console shows them.

Letting a program that MacPoly did not start connect to it is left out. It would need a setting that is off by default.

Messages are JSON-RPC 2.0, one JSON object per line, UTF-8. Any language with a socket and JSON can take part without a client library. Lua needs a socket library, because its standard library has none.

| Method | Purpose |
| --- | --- |
| `session.open` | Sends the token, protocol version and wanted permissions. Returns the project, granted permissions, commands and limits. Must be first. |
| `session.run` | Runs one batch on the staged copy and returns a result for each command. |
| `session.tool` | Runs one of the tools that agents have on the staged copy, and waits until it is done. Returns its result, notes, pictures and the selection. |
| `session.finish` | Marks the staged copy as ready, with a label. MacPoly applies it as one undo step once the script ends without an error. |
| `session.discard` | Drops everything. |

If the script ends without `session.finish`, exits with an error after it, or is stopped, nothing is applied.

## Agents and live sessions

Davin wants any AI agent to be able to drive MacPoly while a person watches or joins in. The thread on `claude/agent-control` owns the MCP server, the live view and who is in control. It uses this command set and description, not a second one:

- Each command in the description has a JSON Schema (`input`) and says whether it `changes` the project, which is what an MCP tool needs.
- `LiveSession` is the counterpart of `ScriptSession`. Each batch is planned against the project as it is now and becomes its own undo step, so changes show as they happen.
- Permissions, limits and error codes are the same for both.
- A script that finishes while an agent is building counts as the person's edit, so the agent is told what changed.
- While a window is Watching or Paused, scripts are refused until the person takes over.

## Undo and changes made meanwhile

A finished session is one undo step, named after the script unless it gives a label. A selection-only script makes no undo step, as today.

If the project was edited while the script ran, the finish is refused with `project_changed` and the script can be run again. Merging two sets of edits could give a scene nobody asked for.

## Permissions

The names are those of extensions: `document.read`, `document.edit`, `mesh.read`, `mesh.edit`, `material.read`, `material.edit`, `modifier.read` and `modifier.edit`. Scripts have one more, `tools.run`, for every tool. Extensions cannot ask for it. Nothing is granted by default. In the app, `session.open` shows the request and waits for the person's answer, which holds for that script's exact contents, that project and that app session. On the command line, `--allow` names them. A command without its permission is refused with `not_permitted`.

**Files:** a tool that reads or writes a file needs a yes for its folder, which also covers the folders inside. The question names the folder. The answer holds as long as the one for permissions. On the command line, `--files` names one folder.

**One undo step:** a script that only used commands is replayed as one batch. Tools cannot be replayed, because a copy of an object gets a new ID each time. So the project's history takes over the finished scene of the staged copy as one step, and only when the project still has the revision the copy started from.

**What permissions do not do:** a script is a normal program running as the user. It can read and change the user's files like any other program, and permissions only limit what it does to the project through MacPoly. The app says this before a script's first run. Extensions remain the sandboxed choice for code from other people.

Safe mode blocks scripts too.

## The sandbox for scripts from agents

`ScriptRunner.runConfined` takes the text of a script. It never falls back to running outside the sandbox: when something cannot be set up, it refuses.

- **Rules.** `sandbox-exec` with everything refused that is not named. The script reads its folder, the script libraries, its language and what macOS needs to start a program. It writes only in its folder and reaches only MacPoly's private socket. Links are refused, because they could lead MacPoly or a compiler elsewhere.
- **Two steps.** Compilers need to start their own parts, so building may fork and running may not. Both are confined, since a script can name any file in an `#include`.
- **Other programs.** `sysctl` and `process-info` are limited to named values, because they show the environment of other programs, where keys often live. `kern.hostname` stays readable, since Python and Node do not start properly without it.
- **Environment.** It starts empty. MacPoly's own is never passed on.
- **Tools** run in MacPoly, outside the sandbox. `ConfinedTools` lists the ones a script may use, and a test fails when a tool is on neither list or a setting that names a file is unknown.
- **Limits.** Time, without the time on hold, output, memory and the size of the folder. `ConfinedRun` says which one ended the script.
- **Proof.** `ConfinedScriptTests` runs a script that tries every way out we know. Something found later becomes another attempt in that test.

## Versioning

- `protocol` is a whole number for the messages above. It starts at 1 and changes only if an old client would break.
- Commands are added freely. An existing command keeps its fields and meaning. New fields are optional.
- `session.open` lists the commands of this build, so a client can check before using a newer one.
- Batches carry automation version 1 semantics. Extension API 1 and 2 are unchanged.

Scripting stores nothing in projects, so it needs no new reader version or feature name. Projects are written as before.

## Errors

A refused batch changes nothing, and the session stays open so the script can handle it. Errors carry a stable `code`, a message for people, and the index of the command.

| Code | Meaning |
| --- | --- |
| `invalid_request` | Not a valid message, or sent in the wrong order |
| `unsupported_protocol` | The client speaks a protocol this build does not |
| `unknown_command` | No such command in this build |
| `invalid_command` | A field is missing, wrong or out of range |
| `not_permitted` | The permission was not granted |
| `limit_exceeded` | Too large for one batch or one session |
| `project_changed` | The project was edited while the script ran |
| `cancelled` | The person stopped the script |

## The description

`macpoly script describe` prints every command with its fields, types, results, permission and a one-line summary. The same text is checked in as `Schemas/scripting-v1.json`. It comes from one table in `PolyCore`, and tests fail if the table, the checked-in file and the commands the app accepts disagree.

`Scripts/scripting/generate.py` reads only that file and writes the Python and Go command methods. Another language needs one more template and a small hand-written connection.

## Clients

Both are small, use only their standard library and offer the same shape: open a session, call typed commands, finish on success and discard on error. `Examples/Scripting` holds the same script in both languages. A test runs each and requires equal scenes.

- **Python** 3.9 or later, whichever is on the Mac. That includes the 3.9 that comes with Apple's command line tools.
- **Go**, run with `go run` or built first.

## In the app

A script editor with a console below it: Run, Stop, output, errors and the permission request. It starts any executable file, `.py` with `python3` and `.go` with `go run`. Menu entries come last and stay small, because the everyday commands branch owns those files.

## Order of work

1. Description table, session and errors in `PolyCore`, without any socket.
2. Socket host and `macpoly script run` and `describe`.
3. Generator, Python and Go clients, the shared example.
4. Update `COMPATIBILITY.md` and the automation reference.
5. Editor and console.
6. No bundled Python (Davin, 2026-12-23). MacPoly finds the ones on the Mac, and the person picks one.

## Done when

- The example gives the same scene from Python and Go, on the command line and in the app.
- One Undo restores the scene from before the script, checked by hash.
- A script that crashes, hangs, is stopped, sends nonsense or lacks a permission leaves the project unchanged, each with a test.
- A client with the wrong token, or a second client, is refused.
- An untouched project is saved byte for byte as before.

## Left out for now

Tools and panels made by scripts, events sent to scripts, rendering and exporting from scripts, animation, and attaching from outside. The description can grow to hold each of these without a new protocol.
