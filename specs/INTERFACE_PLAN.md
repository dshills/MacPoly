# MacPoly interface redesign plan

Implements [INTERFACE_SPEC.md](INTERFACE_SPEC.md). Each phase ends with a build, a review of the off-screen pictures, a commit on `claude/ui-redesign`. Before each commit, `prism review staged --format json --slim --min-severity medium --fail-on high` exits with 0. A phase that moves a control used by a UI test updates and compiles that test in the same commit.

## Phase 1: See the interface without using the Mac

- `Sources/MacPoly/InterfaceSnapshots.swift` renders each workspace off screen (acceptance 1).
- Done when all pictures listed in it are written and the app exits with 0.

## Phase 2: Main window (UX-01 to UX-07, UX-14, UX-16)

- `AppleStudioTheme.swift`: colours for text on accent fills, spacing, filled selected states, shared controls.
- `StudioChrome.swift`: per-window state for which panel is open.
- `StudioToolbar.swift`, `StudioCanvasControls.swift`, `StudioGuide.swift`: toolbar, canvas controls and guide line.
- `StudioRootView.swift` keeps layout, sheets and banners.
- First view of a project from its shot camera.
- Done when Model and Sculpt pictures meet UX-01 to UX-07 at both sizes.

## Phase 3: Panels (UX-08 to UX-11)

- `StudioThumbnails.swift`: pictures of shapes, generators and materials.
- `StudioAddPanel.swift`, `StudioLookPanels.swift`, `StudioExportPanel.swift`.
- Scene panel and inspector.
- Done when every command from the old popovers is reachable from a new panel.

## Phase 4: Workspaces (UX-12, UX-13)

- Materials, Sculpt, Animate, Render and the Render Preview window.
- Done when pictures of each workspace in dark and light are reviewed.

## Phase 5: Proof (UX-14, UX-15)

- `Tests/MacPolyIntegrationTests`: contrast for each appearance and guide-line content. The code under test moves into a file both targets compile.
- Run all non-UI test bundles. Run the UI tests when the Mac is free.
- Update the documents that describe the old interface.

## Risks

| Risk | Response |
| --- | --- |
| A control moves and a UI test can no longer find it | Keep identifiers. Change the test in the same commit when the path to a control changes. |
| Toolbar items overflow at 1024 points | Drop labels, in this order: Library, Add, Preview, Export, search. The stage picker keeps its labels. |
| Rendering many pictures slows the app | One background renderer, one picture at a time, only for items on screen. |
