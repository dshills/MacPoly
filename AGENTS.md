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
