---
name: wormhole-diagnose
description: Investigate a Wormhole VR incident through MCP or logs. Use for replay, input and visibility bugs, stereo discrepancies, dropped frames and performance comparisons.
---

# Investigate a recorded incident

Start with the reported build, log, action, pose and observed effect. Save relevant evidence
while it is still in the live history. Follow the [device procedure](../wormhole-frame/SKILL.md)
for access and the [headset rules](../../../AGENTS.md#protect-the-headset-wearer) for control.

## Read the scene

Start with `state` without a frame number, also after a late start or restart. Check
`build`, `pid` and `controlled`. Discovery is local. For missing tools check Python 3 and
[MCP setup for your client](../../../README.md#разбор-сцены-через-mcp). For a failed call check its SSH
diagnostic and the regular OpenXR game's Scene MCP log entry. The one-eye build omits
the server.

Find the event in `history` using pose, buttons or the held object. The default samples
can miss a brief event. Narrow the interval and sample every frame around it. Follow `next`
to the end of the range. Ask for `timing` only when looking for late frames. Inspect
`state` before and after it, following parent frames. Correlate `logs` by monotonic time.
The `tree` is always live. The in-memory history is lost on exit. For a comparison across launches,
[save the episode](../../../README.md#как-сравнить-две-сборки) under control
before exiting. Keep the ID and capture the reference eyes before switching builds.

## Replay under control

With the headset off the owner's head and explicit permission, call `take_control`.
It pauses normal headset submission and timing. The game refuses while the headset may be
in use and ends control as soon as someone picks it up. The `headset` field of `state` gives
the reason. After that, leave the scene to the wearer until they say the headset is off again.
Use `replay` to revisit the event, vary one condition through `changes`, or use `step` to
simulate new input. To move the throat as the wearer does by the menu, give `step` a `throat`
height or length and [enough time](../../../README.md#разбор-сцены-через-mcp) to get there. Then look at
the frames on the way through `history`, `replay` and `eyes`. Always call `release` on exit, including on errors. A lost reply can mean
the command executed.
After a disconnect, read live `state` again, verify `controlled=false` before telling
the owner they can put the headset back on, and recheck permission and headset status
before a new `take_control`. Never replay an interrupted command automatically.

`eyes` works without taking control, also while the owner is wearing the headset. A full-size
pair takes one to two seconds longer. During replay the game renders the eyes again, before
SteamVR reprojection and optics.
To test visibility, compare the same poses per eye with only the object's color changed.

For a saved episode, repeat `play_episode` in the same mode through the same
source frame. Check the first difference and toy timeline. Compare `eyes` per
eye with the same poses, projections and dimensions. Return control on every run.

## Measure separately

Use the [performance target](../../../README.md#требования) to guide optimization. Report
progress even when a run falls short. Check the actual refresh rate and per-eye size.
Compare identical scenes, poses, inputs and rendering modes in ordinary builds on Frame.
Keep MCP control separate from timing. In a saved run use the original
`recorded.timing`, checking capture activity and distance from release.

- The fixed-pose comparison measures typical GPU cost. Check the tour and the reported
  incident for individual misses, bursts and the worst intervals. Include raw counts.
  OpenXR display times are predictions. Distinguish them from compositor evidence.
- Use `tools/frame.sh run --bench --angles <build>` with a stationary headset to vary
  conditions. Run `--copies` separately in place of `--angles` and compare matching steps.
  Counter readback affects timing.
- GPU measurements arrive late. Match simulation, draw and GPU frame IDs where available.
  Treat an unverified association as a hypothesis. Test it by changing one factor and
  repeating the same segment.
