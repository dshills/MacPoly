# People and agents building together

Status: design, 23 December 2026. Branch `claude/agent-control`. Findings: `docs/AGENT_AUDIT.md`.

## The end goal

A person tells their agent "build me a small cabin at sunset". A window opens and they watch it take shape. They stop it, change something by hand, and tell the agent to go on.

Working backwards:

1. Going on after a change by hand means the agent learns what the person changed, and doesn't undo it.
2. Stopping means the person holds the control, and an agent's request can wait without failing.
3. Watching means one window belongs to this agent's project, stays safe from stray clicks, and shows each step in plain words.
4. A window that opens means the agent's helper can start MacPoly.
5. Any agent means MCP, a tool list it can read, and setup without editing files.

## Domain model

| Term | Meaning |
| --- | --- |
| **Agent** | A program connected through MCP. It has a name, which it gives when it connects. |
| **Agent session** | One agent working in one project, from its first request until it disconnects. |
| **Step** | One tool call that changed the project. One undo step, named after what it did. |
| **Control** | Who may change the project: `agent`, `person` or `both`. |
| **Hand-over** | Control moving between person and agent, with a note of what changed meanwhile. |
| **Watching** | A window that shows an agent at work and can't be edited by accident. |

The session is the aggregate. It owns control, the steps, and what the agent has already seen. The project knows nothing about it, and **nothing is stored in project files**, so no new reader version is needed.

### Session rules

- A session belongs to the program that connected, recognised by its process.
- It binds to a project on first use: the front project, or a new one when none is open. It stays there when the person clicks another window.
- `scene_new` and `scene_open` open a window and bind the session to it. They never replace an open project.
- If its project is closed, the next request says so and offers `scene_open` or `scene_new`.
- One agent at a time changes a project. A second one can look, and is told who is working.

## Who is in control

| State | Person | Agent | Reached by |
| --- | --- | --- | --- |
| **Watching** | Looks around | Builds | A new project made by an agent |
| **Together** | Edits | Builds | An agent joins a project that is already open, or the person picks Edit Together |
| **Paused** | Looks around | Reads only | Pause |
| **Yours** | Edits | Reads only | Take Over |

- **Pause** stops before the next step. A step that is running finishes, so nothing is left half done.
- **Take Over** also opens the tools. **Hand Back** returns to the state before.
- While the agent may not build, its request waits up to 20 seconds. After that it gets the answer `person_in_control` and is told to call `session_wait`, which waits until control returns. This isn't a failure, and nothing has changed.
- When control returns, the agent's next answer lists what the person changed.

## Undo

- One tool call is one undo step, also when the tool makes several edits. Its label starts with the agent's name.
- Undo is one shared line, for person and agent alike. The person can always undo.
- An agent can undo only while the last step is its own. Otherwise it gets `not_your_step`.

## Changes at the same time

The same rule as scripts: **work planned on an old project is refused, never merged.**

1. *During a call.* If the project changes between an agent's read and its edit, the edit is refused with `project_changed` and the agent runs it again.
2. *Between calls.* MacPoly remembers what the person changed since the agent last looked. If the agent's next step touches one of those things, it is refused once with `person_changed_this` and a list. The agent has then been told, so its next try goes through.
3. A step that touches other things goes through, and its answer lists the person's changes.
4. While the person is in the middle of a drag, the agent waits.

## Permissions

- The connection stays a socket file that only this user can open. It checks the user of each connection. Nothing listens on the network.
- One switch turns it off. Two more, both on by default, allow building and writing files. Looking is always allowed while connected.
- Nothing works unseen: the first change opens or marks the project's window.
- An agent runs as the user. The permissions limit what it does through MacPoly, not what it does elsewhere, and Settings says so.

## Fewer tools to choose from

`tools/list` gives about 30 everyday tools, in under 40,000 characters. Every other tool is found with `tools_find` ("spiral staircase", "bevel") and run with `tools_run`. Calling any tool by its name keeps working. `macpoly mcp --all-tools` gives the full list.

- Every tool says whether it reads, changes or deletes (MCP annotations).
- Unknown settings are refused, with the closest right name.
- `scene_inspect` gives an overview for large scenes and takes a filter and a page.
- Answers are compact JSON.

### Shared with scripting

The described command set in `ScriptingAPI` is the one description of basic edits. `automation_run` takes its description from there, and new basic edits go there first. MCP adds what only an agent needs: sessions, pictures and finding tools. The 306 tools stay until a command replaces them.

### Rule for new tools

> Put the tools in a file of their own. Name them `thing_action` in plain words, such as `collection_create`. Start the description with a verb, say what changes and when to use it, in at most 200 characters without praise. Say `object`, `material`, `translation`, `rotationDegrees`, `scale` and `path` for those things. One tool with an `action` choice is better than four tools. Mark required settings, and list the choices. Errors say what to do next. Return names and IDs of what changed, not the whole scene.

## The live view

The project's own window, in a quiet form:

- The canvas fills the window. Panels, rail and guide line are gone.
- **Caption**, bottom centre: the agent's name, a softly pulsing dot, and one line such as "Adding Roof". Buttons: Pause, Take Over. When paused: Resume, Take Over. When it's yours: Hand Back.
- **Steps**, a short fading list above it. All steps open on click.
- The camera glides to keep the new work in view. Looking around by hand stops that until the person presses Follow.
- The look is lit material, never grey solid.
- Clicks don't select, keys don't edit. A first try to edit points to Take Over.
- It opens without taking the keyboard from the program the person is using.
- In a project the person already had open, their panels stay and only the caption appears.
- Reduce Motion: no glide and no pulse. VoiceOver reads each step.

Step text comes from what really changed, so it can't claim something that didn't happen. An agent may add its own line with `session_say`, shown as its words.

## Setup

Settings → Agents, one row for each agent: Claude, Codex, Antigravity, Cursor, Any other. Each shows whether it is connected. **Connect** shows exactly what is added and where, and adds it only after a yes, keeping a copy of the file. Copying the text by hand always works.

## Done when

- The cabin story works from start to finish with a small test client: open, build, pause, change by hand, hand back, go on.
- A test for each row of the control table, each error and each undo rule.
- Clicking another window doesn't move the agent, and `scene_new` leaves the open project untouched.
- `tools/list` is under 40,000 characters, and every registered tool can be found.
- Pictures of the live view in dark and light, at 1024 by 700 and full size.
- An untouched project is saved byte for byte as before.

## Order of work

1. Session, control, conflicts and step text, without any interface (`PolyMCP`, tested).
2. The app's side: binding, new windows, one undo step per call.
3. Short tool list, find and run, setting checks, compact answers.
4. Live view.
5. The helper starts MacPoly.
6. Setup in Settings.
7. Gaps from the audit, in its order.
