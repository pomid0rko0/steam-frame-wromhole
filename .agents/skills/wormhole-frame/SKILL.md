---
name: wormhole-frame
description: Deliver, install, run and verify a Wormhole VR build on Steam Frame. Use for SSH access, device logs, benchmarks and the one-eye check.
---

# Steam Frame

Apply the [headset rules](../../../AGENTS.md#protect-the-headset-wearer) first. A powered
headset may be in use. You can read the running game's state and logs while it is worn.
Installing replaces the library executable and can stop the game. Leave the owner's session
and benchmarks undisturbed.

## Connect and deliver

Use [the SSH destination and diagnostics](../../../README.md#установка-на-frame)
for commands, transfers and MCP. Keep strict host verification. Never replace a
trusted key automatically or switch to an IP to bypass a name's key check.

Follow [tests and builds](../wormhole-tests/SKILL.md) for export and verification.
Attach the ZIP in cloud sessions. Link the CI run for a pushed commit. Identify the
build, what the owner can try and which checks are running.

## Verify the build before launching it yourself

- Use the exact ZIP printed by [the verified export](../../../README.md#сборка-без-push)
  after the full local stereo run succeeds. A `+` is fine with this evidence. Keep
  the filename. The ZIP alone on a different machine cannot authorize installation.
- `tools/frame.sh put <build>` installs that ZIP or fetches a verified CI build by
  commit or branch. For the one-eye variant from CI use `tools/frame.sh put --check <commit>`.
- Use `tools/frame.sh run <build>` when authorized. A bare `run` rechecks the installed
  executable offline. On missing or mismatched evidence, install a verified build.
  The script starts the Steam library entry and keeps an unworn headset from standing by
  while the app runs. Verify the build line with `tools/frame.sh log`.
- On the free, unworn Frame, run `tools/frame.sh run --bench <build>` in the background.
  Inspect the logs and [interpret the measurements](../wormhole-diagnose/SKILL.md)
  yourself. End your ordinary run with `tools/frame.sh stop`: the app closes and SteamVR
  gets the owner's settings back.
- A PC build streams to the same headset and needs the same evidence. Install it with
  `tools/frame.sh put --pc-linux <build>`. The owner starts it.

After a rendering change, also supply the `--check` build and ask the owner to perform
the [one-eye check](../../../README.md#проверки). Ask a visible yes/no question about
alignment during head turns. The owner should remove the headset immediately on a mismatch
and open both eyes only after each eye passes separately. Evaluate test images and numbers
yourself.
