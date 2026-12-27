# MacPoly collaboration

## T3 Code

Codex leads the MacPoly team. Claude Code and Google Antigravity take assignments
from the lead. For a standalone session, follow the user's task directly.

- Give Codex the largest implementation tasks, shared interfaces, review,
  integration and combined checks. Assign Claude a few well-defined complex
  tasks. Use Gemini Neon through Antigravity for bug hunting and performance
  reviews. Reproduce findings before changing code.
- The Codex lead may use subagents when splitting the work helps. Use native
  subagents for independent investigations or T3’s `delegate_task` to choose
  a provider. Give each writer a **new worktree** and disjoint files.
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

The Codex coordinator in the user's session owns T3 merges and pushes to
`origin/main`. Delegated agents, including the T3 coding lead, hand off local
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
  the result. Fast-forward clean T3 integration and lead worktrees to the
  published commit. Coordinate with owners of active or diverged branches.

## Checks

Use the tracked Xcode project. Run `Scripts/bootstrap.sh` only when regeneration
is needed. Inspect generated changes before committing. Use each checkout's own
`.build` for DerivedData and reports.

- Run `Scripts/check.sh unit` for CPU coverage. Use `exchange`, `recovery`,
  `metal`, `ui` or `docs` for the affected area.
- Coordinate GPU benchmarks and UI tests through the lead so they run one at
  a time on this Mac. Use disposable documents for recovery and save tests.
- For integrated application changes run `Scripts/check.sh all`. UI, docs and
  sanitizer checks are separate. Report skipped or blocked checks explicitly.
