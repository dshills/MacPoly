# What an AI agent can and can't do in MacPoly

Audit of `main` at `aff6e75e`, 23 December 2026. Numbers come from calling the installed 9.6.0 helper (295 tools) and from reading the source (306 tools). "Read" marks findings from source only.

## Problems that come first

| # | Finding | Evidence | Fix |
| --- | --- | --- | --- |
| 1 | An agent works in whichever window is in front. If the person clicks another project, the next edit lands there. | Read: `ActiveAppMCPDocumentHost.activeDocument()` | An agent stays with one project |
| 2 | `scene_new` and `scene_open` replace the front project and clear its undo history. Recovery is the only way back. | Read: `replaceDocumentForMCP` | Open a new window |
| 3 | A wrong setting name is ignored and reported as success. `object_transform` with `position` answers without an error, and nothing moves. | Called | Refuse it and name the right one |
| 4 | An agent overwrites a person's edit without knowing about it. | Read: no revision check | See the design |
| 5 | `scene_undo` can undo the person's last edit. | Read | Only undo the agent's own step |
| 6 | If MacPoly is closed when the agent starts, the server exits and the agent shows no MacPoly tools. | Read: `MCPCommand` exits with 5 | Start without the app and open it when needed |

## How easily an agent finds the right tool

- The list is **324,883 characters**, sent before any work starts. By the usual rough count of four characters a token, that is about 80,000 tokens.
- 125 of 295 tools add one ready-made object (`object_add_katana`, `object_add_violin_bow`). They take 53% of the list.
- Nothing groups the tools, and none says whether it only reads or also changes something.
- Names differ for the same thing: `translation` in 125 tools, `position` in 4.
- 161 tools have settings but mark none as required.
- Descriptions praise ("One-click", "cinema") more often than they say when to use the tool.

## How an agent sees its result

- Pictures work well: `render_frame` and `render_multiview_contact_sheet` return them directly.
- `scene_inspect` doesn't scale. An example with 243 objects returns 290,793 characters, one with 612 returns 698,768.
- Every answer is spaced-out JSON, with each coordinate on its own line. Compact JSON is about 40% smaller for those scenes.
- Edits don't say what changed since the agent last looked.

## How clear errors are

- Good: a wrong object name lists the objects that exist.
- Poor: a missing setting is named, but not the settings that were sent by mistake or the choices.
- Poor: an unknown tool answers "call tools/list", which is the long list again.

## What a person can do that an agent can't

The app has 96 kinds of edit. 52 are used by both the app and MCP code. 35 are used by the app only, and 8 by neither under that name. This is a search by name, so check each before building. Branches not in `main` yet add tools for painting, rigging, sculpting, UVs and geometry graphs.

| Area | Missing | Order |
| --- | --- | --- |
| Organise | Create, rename and nest collections, move objects into them, lock objects | 1 |
| Materials | Duplicate, rename, remove unused, relink images | 1 |
| Render settings | Read and change the project's saved picture settings | 1 |
| Objects | Set origin, convert to mesh | 2 |
| Animation | Move, scale and delete keys, edit curves, delete and trim clips | 2 |
| Rigging | Edit and delete skeletons, remove IK and shape keys | 2, after `artist-combined` |
| View and history | Choose the camera to look through, see the person's selection as a picture | 2 |
| Film | Colour, calibrated light, sequence timeline, tracking, drawing | 3 |
| Files | Import OBJ, SVG and motion capture; text blocks; game asset settings | 3 |
| Project | Units, scene layouts, saved views | 3 |

## What is already good

- The connection is a socket file that only this user can open. Nothing listens on the network.
- It is on by default, which the rules allow because it is limited to this Mac and this user.
- Each edit goes through the same undo as the person's edits.
- An agent can't edit while the person is in the middle of a drag.
