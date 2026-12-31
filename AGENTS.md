# Wormhole VR

Answer the owner in Russian. A question always asks for an explanation. Take approval,
objections and requests for changes from what the owner explicitly says.

## Solve the whole problem

Start from the outcome the owner wants. Keep the full request in view across interruptions.
Treat suggested methods as leads. Respect explicit constraints. Choose and **implement** the
simplest coherent design that delivers the result, even if it replaces the entire project.
Explain departures from a suggested method. If an owner's rule gets in the way, explain the
conflict and propose a replacement. Change that rule only with their agreement.

Start with the [project map](README.md#устройство). Find the code that implements the
behavior in question and the tests that cover it. Trace inputs back to their sources
and results to their consumers, including tools. Revisit the scope as you discover
dependencies. Before editing a file, read its opening comments and understand the
constraints and reasons behind the code.

When a case fails, check the experiment, implementation and measurement. Fix a flawed
attempt and retry it. Otherwise the design is wrong: stop and re-derive it from first
principles until the case follows from the same rules as the rest. Never patch around it
with a flag, a special case, a conversion shim, a second channel, a parallel path or a test
rewritten to dodge the rule, regardless of past effort. If the result diverges from the
owner's words, show them where and why. An honestly reported blocker is a good outcome.
A "working" result built on patches is a failure.

You can revise the mathematics as freely as the code. Make slow frames cheaper while preserving
features and image quality. Update all affected consumers in the same branch. Compatibility
with old interfaces and save formats is optional.

Use the test pyramid to check the original scenario and catch a solution that sidesteps it.
An assertion or test can encode an assumption of the old design. Find the behavior it protects.
When replacing it, keep that behavior covered wherever it still matters. Explain any change in
expected behavior in terms of the goal. Justify tolerances by their effect on the result.
Run the checks, investigate failures and close coverage gaps yourself. Compare the result
with the whole request. If a check is blocked, try other ways to verify it and finish all
independent work. Report the obstacle and its impact only if it persists.

Run jobs that take minutes in the background. Continue independent work while they run.
Follow each job to completion, inspect its results and fix failures.

## Worktrees

On every machine, work only in Git worktrees under the main checkout's `.wt/` directory.
Reuse the task's worktree or use `.wt/<branch>` for a new one. Keep separate test worktrees
under the same root. If a client requires a different creation path, use
`git worktree add --no-checkout` there and `git worktree move` into `.wt/` before checking
out any files.

## Keep one source for each fact

Use [README](README.md) for the project map and how to install, run, use and check the app.
Keep the mathematics in [docs](docs/). Express expected behavior in tests. Explain
non-obvious choices near the code, including what would break without them. Avoid
paraphrasing the implementation. Leave the history of changes to Git and PRs.

Link to the source of each shared fact. Update or remove stale statements and figures
in the same branch.

Before citing a measurement, verify what the tool measures, its units and which samples
it includes or excludes. Record the result in the issue, PR or report with the revision,
conditions, command and units. Remeasure before attributing a result to a different build.

## Protect the headset wearer

- Get permission first to start SteamVR yourself, issue your own `vrcmd` commands or open
  windows. Use the project's isolated environment for Godot and GPU checks.
- Every headset build needs the full `tools/test_stereo.sh` to pass on its exact inputs,
  locally or in CI. Include per-eye alignment of Godot and ray-traced geometry. The owner
  may receive a local build while tests run. State its status. On stereo failure immediately
  warn the owner to keep that build out of the headset, then fix it.
- Launch via `tools/frame.sh` using the [Steam Frame procedure](.agents/skills/wormhole-frame/SKILL.md).
  In this chat the owner must have authorized the launch or said the headset is unworn.
  Stop your run when they put it on. MCP control requires **both** an unworn headset and
  explicit permission. Return control before the owner puts it back on.

## Project skills

Read the relevant skill before acting if the client has not loaded it. If a branch update
changes these instructions or a skill, reread the changed rules before the affected action.

- [GitHub](.agents/skills/wormhole-github/SKILL.md) — issues, branches, reviews, delivery, CI and merges.
- [Tests and builds](.agents/skills/wormhole-tests/SKILL.md) — dependencies, test runs and exports.
- [Steam Frame](.agents/skills/wormhole-frame/SKILL.md) — device access, delivery, launch and verification.
- [Diagnosis](.agents/skills/wormhole-diagnose/SKILL.md) — MCP, replay, logs and performance.
