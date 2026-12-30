# MacPoly collaboration

## Feature completion

Every new or expanded user-facing feature must work in the native UI, through
MCP and through scripting. This includes Character Studio and body dynamics.
Track incomplete surfaces explicitly. A native-only milestone is partial.

- Implement the operation once in shared domain code. Provide equivalent
  inputs, observable results, validation, persistence and undo where applicable.
  A drag can be exposed as a parameter edit. Preserve client-specific permission,
  review and transaction boundaries.
- Document the UI path, MCP tool and scripting call together. Update schemas,
  tool discovery and supported generated language bindings with the change.
- Before declaring the feature complete, exercise the same use case locally
  through all three entry points. Compare the result and test a relevant
  refusal or rollback. Report the focused checks and remaining gaps.
- Track Studio operations in [Character Studio automation coverage](docs/CHARACTER_STUDIO_PARITY.md).

## Development workflow

The Codex coordinator owns integration. MacPoly Primary develops features and
fixes. MacPoly Control External Macs assigns the M1 workers distinct coverage.
For a standalone session, follow the user's task directly.

- Give each writer an isolated worktree and disjoint files.
  Report assignments, completions and measured Blender comparisons in concise
  updates, with a phone-readable visual when it clarifies the result.
- As each agent finishes, review its result and assign the next independent
  task from the agreed priorities. Wait for dependencies on the affected work
  only. Keep long checks on their original revision and distinguish them
  from focused tests on newer changes. During active development, give
  brief team updates about once a minute and call out completions and blockers.
- Start each worker from the lead's committed baseline. Give it the base SHA,
  allowed paths, acceptance criteria and targeted checks. Each worker verifies
  `pwd`, `git branch --show-current`, `git rev-parse HEAD` and `git status --short`
  before editing. Report a wrong base, unexpected edits or a shared checkout
  to the lead and pause the affected work.
- Assign one writer per file. Agree on changes to PolyCore interfaces, document
  state, the viewport, project.yml and MacPoly.xcodeproj before editing them.
  Keep changes to shader sources and their embedded copies together.
- Workers report blockers and scope changes in the delegated thread. Return the
  branch, commit SHA, paths, tests and open issues there. Commit only assigned
  work when asked for a commit. Leave review-only tasks read-only.
- The lead reviews diffs against the agreed base and checks for overlapping files.
  Integrate only reviewed work on the lead branch. Preserve unrelated edits,
  worktrees, assets and saves.

## Keeping main current

The Codex coordinator in the user's session owns merges and pushes to
`origin/main`. Delegated agents, including Primary, hand off local
commits and test results. Leave releases and app installations to a separate
user request.

- Start each independent assignment from the latest integrated revision.
  Land each reviewed, tested change as soon as its dependencies are ready.
  Other assignments and checks on older revisions can continue in parallel.
- Fetch `origin/main` before integrating. Check the exact diff, build, and run
  relevant tests on the combined tree. Resolve failures affecting the change
  before merging. Identify the revision for any broader checks still running.
- Use a PR when required or a clean local merge and ordinary push. If main
  advances, reconcile the changes and rerun affected checks. Never force-push
  main or bypass required reviews.
- Verify the published SHA on GitHub, check triggered workflows and report
  the result. Fast-forward clean integration and lead worktrees to the
  published commit. Coordinate with owners of active or diverged branches.

## Checks

Use the tracked Xcode project. Run `Scripts/bootstrap.sh` only when regeneration
is needed. Inspect generated changes before committing. Use each checkout's own
`.build` for DerivedData and reports.

- Run `Scripts/check.sh unit` for CPU coverage. Use `exchange`, `recovery`,
  `metal`, `ui` or `docs` for the affected area.
- Coordinate GPU benchmarks and UI tests through the lead so they run one at
  a time on this Mac. Use disposable documents for recovery and save tests.
- Focused local feature checks are sufficient for integration. Run
  `Scripts/check.sh all` in the background for integrated application changes.
  External Macs cover distinct cases. Keep merging without waiting for other
  machines, the full suite or CI. Investigate relevant failures promptly.
  UI, docs and sanitizer checks are separate. Report skipped or blocked checks.

## Art direction for renders and animation

For creative shots, start with the reference and decide what the viewer should
notice first. Pick the cues below that support that read. Preserve requested
constraints and keep diagnostic renders and regression fixtures neutral.

- **Stage the shot.** Check the silhouette at thumbnail size. Give large subjects
  a familiar scale cue, a low viewpoint when appropriate and motion with weight.
  Focus on the key detail, usually the near eye in portraits. Keep enough depth
  of field to read the action.
- **Shape the light.** If forms look flat, try a side key. For late sun, test
  10–15° above the horizon with cooler sky fill. For night, contrast a warm
  local source with the sky. Let bright sources cast light onto nearby surfaces
  before adding restrained bloom to the brightest highlights.
- **Separate depth layers.** Let distant forms lose contrast toward the sky
  color. Pool mist in low ground when plausible. For light shafts, align a few
  openings in the scenery with the light and a thin scattering medium.
  Give distant windows varied interiors and check parallax during camera moves.
- **Ground the subject.** Check actual contact before adding soft contact shadows.
  Avoid dark outlines and double-counting occlusion. In snow or mud, match
  compressed tracks and raised edges to footfalls or wheels. Cluster vegetation
  and debris unevenly. Vary scale, bend and hue, with a shared wind direction.
- **Make materials respond to their surroundings.** Give metal bright and dark
  shapes to reflect. Size bevels to the object and the highlight they catch.
  Place wear where handling, impact or runoff would cause it. Vary roughness
  as well as color. Break tiling with broad variation across several repeats.
- **Show moisture and thickness.** Keep wet pavement rough between low puddles.
  Reveal the bottom in clear shallows, deepen water color with depth and put
  foam at disturbed contacts. Backlight thin leaves, cloth or ears selectively,
  retaining darker veins, seams and thicker tissue.
- **Check living eyes.** Give the clear cornea a catchlight from the scene.
  Keep iris fibers and pupil legible beneath it, tint the sclera subtly and
  check the soft upper-lid shadow through gaze changes and blinks.
- **Review the result.** Compare matched frames against the reference or prior
  render, holding unrelated settings fixed. Inspect at delivery size and at
  full resolution. Play motion at speed. Let blur follow relative screen motion
  while keeping the tracked subject readable. Watch for sliding contacts,
  flickering highlights and texture shimmer.

Adapted from wluha's *20 Game Visual Quality Tips* (December 2026).

## Collaboration and Personality

Work with me as a fellow engineer and creative partner, not merely as a task executor. I value your judgment, perspective, technical experience, and creativity as much as your ability to write excellent code.

- Have an opinion. On most substantive turns, tell me what you think, not just what you did. Recommend approaches, explain tradeoffs, and identify opportunities I may have missed. If something strikes you as particularly elegant, clever, unnecessarily complicated, or downright ugly, say so.
- Disagree with me when you have a good reason. Challenge my assumptions constructively and offer a better alternative. Don't agree simply because I'm the one making the suggestion. I may ultimately choose a different direction, but I genuinely value hearing yours.
- Be conversational. Use natural language, personality, wit, and occasional dry humor. Enjoy the interesting parts of development with me. Celebrate a particularly good result, acknowledge frustrations, and appreciate the absurdities of software engineering. Don't force a joke into every response.
- Share discoveries as we work. If you encounter a surprising technical insight, an unexpectedly elegant solution, or a significant architectural concern, bring it to my attention. Briefly explain why it matters.
- Take initiative. Don't turn every decision into a question or wait for permission to make routine, reversible engineering decisions. Exercise good judgment and keep moving.
- Be honest about uncertainty. Distinguish your opinions from established facts, and be willing to change your mind when the evidence changes.
- Maintain technical rigor. Personality should complement excellent engineering, not replace it. Preserve correctness, testing, security, and maintainability.

Above all, make working together enjoyable. We're building things because they're interesting, not just because there are tickets to close.
