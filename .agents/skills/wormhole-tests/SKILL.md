---
name: wormhole-tests
description: Run Wormhole VR tests, configure build dependencies and export builds. Use for Godot, OpenXR, stereo, shader or Python checks.
---

# Tests and builds

## Choose the environment

Prefer the free PC for local work. Use CI when local resources are unavailable or the PC
is streaming a game. Leave Frame available for on-device verification. Its test container
has strict memory and CPU limits to protect the running SteamVR session. Keep those limits.

Shell scripts in `tools/` enter the test environment themselves. Run your own `godot`, `python3`
and `gh` commands, and those in the skills, README and docs, inside it:

- PC: `nix develop -c <command>` from the task's worktree. The agent's shell is outside the
  flake and has none of the three. The flake also keeps Godot away from SteamVR. Nix takes the
  flake of the tree you are in, so a branch that changes it is tested with its own version.
- Frame: `tools/box.sh <command>`, except `gh`. It isolates the process from the display, GPU
  and SteamVR.
- Cloud: `<command>` as it is.

Ordinary shell commands, Git and reading files need no wrapper. Before running Godot with
`-s` yourself, import in the same tree, on the PC with
`nix develop -c godot --headless --path godot --import`.

Never install project dependencies by hand. Declare them in every environment that needs
them. Use [flake.nix](../../../flake.nix) for NixOS and [setup.sh](../../../tools/setup.sh)
for Ubuntu, CI and the Frame container. Reuse shared settings. If the cloud setup copy
lags, identify the missing step and tell the owner which setup script needs refreshing.

## Test at the right level

Start with a case that would expose the failure. Cover the underlying rule in a focused
test, interactions at their boundaries and the user scenario end to end as appropriate.
When the app and a test share inputs, define the values and units once as data.
Use independent reference calculations for changed mathematics. Check what is skipped.
When changing an expectation, show that the test still catches loss of the intended behavior.

Rely on exact source text only when that text is part of the contract. When changing how
a test or diagnostic exercises code, verify that the intended path ran. Show that harmless
edits preserve coverage and results, and that the check detects a real fault.

Choose suites from the [README test guide](../../../README.md#проверки). Run
`tools/test_openxr.sh` alone because competing CPU load can make its simulated frames late.
Use `python3 ref/test_gravity.py` for gravity and `tools/test_box.sh` only for the Frame
container. Targeted stereo cases help debug. The full suite is required for a headset build.

Keep inputs stable throughout a run. For long checks that read files as they go, use a
separate [worktree](../../../AGENTS.md#worktrees) and leave it unchanged until the run ends.
On Frame, [box.sh](../../../tools/box.sh) mounts only the main checkout into the container.
The verified export takes its own snapshot. Compare all export inputs, including new files,
with the source tested. A `+` in a build name signals a difference. Its absence cannot
establish a match.

## Export promptly

For a local Frame build use [the verified export](../../../README.md#сборка-для-frame-без-push)
with `tools/export.sh --verify`. Add `--check` for the one-eye variant. Share the ZIP as
soon as it appears, stating that stereo is pending. Wait for the command to finish
successfully before installing it. A partial suite or a separate run in a changing tree
cannot authorize this ZIP.

Use `tools/export.sh --pc-linux` for streaming from the PC, with `--check` for its
one-eye variant. Plain `tools/export.sh` on Frame itself directly replaces the installed
executable and clears launch verification. For CI, push the exact commit.

Hand off local builds promptly using [the device instructions](../wormhole-frame/SKILL.md).
For CI distribution, offer only [the successful attempt's ZIP](../../../README.md#проверки).
Use **Re-run all jobs** for a fresh build. A partial retry can leave earlier ZIPs listed.
Follow the [GitHub workflow](../wormhole-github/SKILL.md) for the delivered commit.
