---
name: wormhole-frame
description: Deliver, install, run and verify a Wormhole VR build on Steam Frame. Use for SSH access, device logs, benchmarks and the one-eye check.
---

# Steam Frame

Apply the [headset rules](../../../CLAUDE.md#protect-the-headset-wearer) first. A powered
headset may be in use. You can read the running game's state and logs while it is worn.
Installing replaces the library executable and can stop the game. Leave the owner's session
and benchmarks undisturbed.

## Connect and deliver

The PC normally connects by SSH key to `steamos@frame.local`. `WH_FRAME` overrides the
destination. Distinguish name resolution failure, host key mismatch, authentication failure
and an unavailable game. The Avahi fallback in `tools/frame.sh` can replace the name
with an IP address. If that loses the saved key association, check the original host
name with SSH's `HostKeyAlias`. Keep strict host verification.

Follow [tests and builds](../wormhole-tests/SKILL.md) for export and verification.
Attach the ZIP in cloud sessions. Link the CI run for a pushed commit. Identify the
build, what the owner can try and which checks are running.

## Verify the build before launching it yourself

A full local stereo run can verify the exact sources. The current installer separately
requires successful CI stereo checks for the named commit. It cannot consume local
evidence yet. Use a matching CI-verified build for agent launches until the tool supports
that path. The installer checks the embedded build label against the archive name.
Verify the producing CI run too, since the stereo check still uses commit statuses.
Keep local work going if GitHub is unavailable.

- From the PC, `tools/frame.sh put <build>` accepts a Frame ZIP, commit or branch.
  For the one-eye variant from CI use `tools/frame.sh put --check <commit>`.
- Use `tools/frame.sh run <build>` when authorized. The script starts the Steam library
  entry and manages standby so an unworn headset renders. Verify the build line with
  `tools/frame.sh log`. A bare `run` trusts the installed file. Establish its identity
  and verification first, or supply a known build explicitly.
- On the free, unworn Frame, run `tools/frame.sh run --bench <build>` in the background.
  Inspect the logs and [interpret the measurements](../wormhole-diagnose/SKILL.md)
  yourself. End your ordinary run with `tools/frame.sh stop` to restore standby.

After a rendering change, also supply the `--check` build and ask the owner to perform
the [one-eye check](../../../README.md#проверки). Ask a visible yes/no question about
alignment during head turns. The owner should remove the headset immediately on a mismatch
and open both eyes only after each eye passes separately. Evaluate test images and numbers
yourself.
