---
name: wormhole-github
description: Manage Wormhole VR issues, branches, commits, CI and pull requests. Use when tracking or delivering a change.
---

# GitHub workflow

On the PC run every `gh` command below as `nix develop -c gh …` from the task's worktree
([why](../wormhole-tests/SKILL.md#choose-the-environment)). On Frame gh lives at
`~/.local/bin/gh`.

## Track the wish

Use one chat and one branch per wish. Find the issue first. Create one for a new change
requested in chat. Write in Russian, starting with what the owner will see or be able to do.
For a headset bug, start with the reported build and log. Split large issues into GitHub
sub-issues. File independent findings left outside this change separately. When changing
something named in an open issue, find the affected issues and update them.

Use [the label definitions](../../../.github/labels.json) for area, difficulty, bugs and speed.
Add new labels there. The Labels workflow applies them on main.

GitHub shows issues and comments under the owner's account. End each issue body and every
comment posted through `gh` with the matching signature below. The cloud session's GitHub tools
add a footer to comments themselves.

- 🤖 *Написал Codex. На GitHub показан от имени владельца.*
- 🤖 *Написал Claude (Claude Code); на GitHub показан от имени владельца.*

## Work on the issue branch

Run `git fetch --prune` and check `git branch -a --list '*/<N>-*'`. Use the issue branch if
present, unless `gh pr view <branch> --json state` says `MERGED`: a merged branch is finished.
Otherwise start a new branch from fresh `origin/main`. Use Conventional Branch with the issue
number and a few English words, e.g. `feat/47-throat-shape` or `fix/43-cube-tearing`.
The owner authorizes pushes only to the issue branch. Use it even if a cloud session
starts on a different branch. Never push directly to `main`.

Use Conventional Commits with Russian summaries.
Commit as `Codex <codex@openai.com>` or `Claude <noreply@anthropic.com>` as appropriate.

Use `gh auth setup-git` when Git needs the owner's configured credentials. Cloud sessions push
branches through their proxy.

## Deliver and verify

Push the result and follow [CI](../../../.github/workflows/ci.yml) for that exact SHA. On
the PC or Frame use `gh run watch` and `gh run view --log-failed`. In the cloud, subscribe to
the PR and use the GitHub tools for jobs and logs. Investigate failures and fix them. On a
docs-only branch CI checks only the links. Verify the changed content yourself. If CI
stalls, continue available checks locally.

## Preserve the PR in main

The PR title and full description become the single commit in `main`. The title also
becomes a release note. Use a Conventional Commit header in Russian describing the effect
in the headset or the change to tools, tests or docs. Keep both fields current. Describe
the result, verification including CI, any genuine blocker, a visible yes/no headset check
when relevant, and `Closes #N`.

When reorganizing instructions, link each affected rule to its new location in the PR
description. For any change in meaning or removal, state what the owner approved.

Only squash PRs into `main`, with the branch up to date and «Все проверки» green. The owner
merges changes to `godot/` outside `godot/tests/`, `tools/setup.sh` or `tools/export.sh`,
unless they explicitly ask you to merge in chat. Merge other eligible PRs yourself unless the
owner asks to keep the change on its branch. The owner triggers releases in Actions.

Edit the PR before merging. Let GitHub generate the squash message from the PR and credit
the branch authors. Omit `commit_title` and `commit_message` from the merge API call or
use `gh pr merge <N> --squash` without subject or body overrides. A custom message can
drop the `Co-authored-by` trailers. After merging, check the resulting commit for the
PR title, full description and credit for each author, including the agent.

## Clean up after the merge

Once your PR is merged, by you or by the owner, remove your worktree and local branch. GitHub
deletes the remote branch itself. First compare `gh pr view <branch> --json state,headRefOid`
with `git rev-parse <branch>`: the state must be `MERGED` and the SHA the same, or the branch
holds work that is not in `main`. Move results worth keeping out of the worktree, because Git
deletes ignored files such as builds and `.wt/` with it. Then from the main checkout run:

```sh
git worktree remove .wt/<branch>   # refuses while there are uncommitted files: look at them
git branch -D <branch>             # -d refuses after a squash
```

Leave the worktrees and branches of other tasks alone.
