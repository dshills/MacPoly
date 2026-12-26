# MacPoly collaboration

## T3 Code

Codex leads the MacPoly team. Claude Code and Google Antigravity take assignments
from the lead. For a standalone session, follow the user's task directly.

- The lead owns scope, shared interfaces, review, integration and combined checks.
  Use T3's `delegate_task` with the requested provider and a **new worktree**
  for each writer. Claude can take geometry and modeling, Antigravity can take
  animation and rigging. Adjust scope to the task. Use independent reviews
  when implementation cannot be split safely.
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
  worktrees, assets and saves. Publishing, pushing, merging into main or
  installing a build requires a user request covering that action.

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
