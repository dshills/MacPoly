# Direct your AI in MacPoly

An AI client can inspect the current project, change individual objects and return a picture. Start with a scene you can recognize. Name the part that must stay fixed and ask for one comparison before committing to a direction.

## Connect and check the scene

Open **MacPoly → Settings → Agents**. Use the button beside your client, follow its setup instructions and start a conversation with access to MacPoly. For another client, use the [connection settings](../MCP.md#settings-for-another-agent). Choose live mode to follow along in the app. An offscreen session has its own document.

> Open Turning Windmill. Tell me the active camera, clip name and frame range. Leave the scene unchanged and show me frame 6.

Expect *ShotCamera*, *Turn* and frames **0–47**. If you see a cube, ask which document the client has open. Check the client’s connection and the active session before granting additional access. The MacPoly helper runs locally. Check your chosen client’s settings before sharing project data or rendered pictures with an external service.

## Compare two ideas

> Make a working copy of Turning Windmill. Show me frame 6 from ShotCamera. Then give Blade_1 a mesh of its own and extend its outer end. Keep the other blades, camera and timing unchanged. Show the same frame again. Wait before saving.

Look at the silhouette first. If all blades change together, ask the agent to inspect mesh sharing. Compare [the manual version](academy/windmill.md) and check that the rotor still completes its turn.

**Pause** stops the next edit while the client can still inspect the scene. **Take Over** lets you work directly. Move the camera, then use **Hand Back** and ask the client to keep your framing. **Build Together** allows edits from both sides. A completed tool call is one undo step. Taking over during a script ends that run.

## Direct a watch advertisement

![Frame zero of Watch Close-Up rendered through the MacPoly MCP server](shots/watch.webp)

> Open Watch Close-Up. Inspect the scene. Render frame 0 of TourbillonDrive through MacroBokehCam at 1280 × 720 with the path tracer and 48 samples. Leave all objects unchanged.

The picture above came from the local MCP tools `scene_open`, `scene_inspect` and `render_frame` using those settings. [Open the watch](../../Examples/CinematicWatchMacro.macpoly) or [watch the original motion](motion/CinematicWatchMacro.mp4).

> Save a separate working copy. Keep the watch and its motion. Add one long, warm area light behind the watch. Show me frames 0 and 36 from the original camera and stop.

A good reflection describes the curve of the case without obscuring the hands. If the crystal turns white, ask the agent to move the light higher or reduce its brightness. Keep the frame and exposure fixed during the comparison.

> Keep the lighting I chose. Make a second camera that slowly approaches the mechanism. Show me the first, middle and last frames before rendering the whole three-second shot.

Approve the framing, then ask for *TourbillonDrive*, frames **0–71** at **24 fps**, in a new MP4. A camera move may jump if you repeat the movie. Render a fixed-camera version as well if you need a loop.

## Choose the right kind of automation

For a single change, ask for a preview. For repeatable variations, review the [script cookbook](cookbook.md). For a whole assembly, use [MacCad Live Link](academy/studio.md). File outputs such as exported movies remain on disk after undo, so give experiments new names.

[Studio guide](../README.md) · [MCP tool reference](../MCP.md#3-tool-catalog) · [Live controls](../MCP.md#4-watch-pause-take-over-hand-back)
