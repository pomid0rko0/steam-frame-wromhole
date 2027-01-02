---
name: wormhole-github
description: Manage Wormhole VR issues, branches, commits, CI, reviews and pull requests. Use when tracking, reviewing or delivering a change.
---

# GitHub workflow

## Write as the bots

On the PC and Frame, run every command that writes to GitHub through
[`tools/bot.sh`](../../../tools/bot.sh): `tools/bot.sh reviewer` for [reviews](#review-on-the-pr),
`tools/bot.sh author` for everything else, including issues, comments, `git push`, PRs, merges
and CI reruns. If the machine has no key, ask the owner to
[add it](../../../README.md#боты-для-github) and do not write under their account.

On the PC, take `gh` from the flake: `nix develop -c gh`. Without the script it can only read. An
app may offer an agent another `gh`, which is logged in as the owner: do not use it. On Frame the
only `gh`, `~/.local/bin/gh`, is the owner's too: read with it. A hook on the PC refuses an
agent's `git push`. A refusal means that the command went around the bots. Repeat it through the
script and do not look for another way in. Repository settings are out of the bots' reach: ask
the owner.

The bot's name says that an agent wrote the text. Add no signature or «Generated with» line,
PR descriptions included.

A cloud session has no keys and writes as the owner. There, end each issue body and each
comment, review threads included, with the matching signature:

- 🤖 *Написал Codex. На GitHub показан от имени владельца.*
- 🤖 *Написал Claude (Claude Code); на GitHub показан от имени владельца.*

## Track the wish

Use one chat and one branch per wish. Find the issue first. Create one for a new change
requested in chat. Write in Russian, starting with what the owner will see or be able to do.
For a headset bug, start with the reported build and log. Split large issues into GitHub
sub-issues. File independent findings left outside this change separately. When changing
something named in an open issue, find the affected issues and update them.

Use [the label definitions](../../../.github/labels.json) for area, difficulty, bugs and speed.
Add new labels there. The Labels workflow applies them on main.

## Work on the issue branch

Run `git fetch --prune` and check `git branch -r --list 'origin/*/<N>-*'`. Use the issue branch
if present, unless `gh pr view <branch> --json state` (the name without `origin/`) says `MERGED`:
that one is finished. Otherwise start a new one from fresh `origin/main`. Use Conventional Branch
with the issue number and a few English words, e.g. `feat/47-throat-shape` or
`fix/43-cube-tearing`.
The owner authorizes pushes only to the issue branch. Use it even if a cloud session
starts on a different branch. Never push directly to `main`.

Use Conventional Commits with Russian summaries.
Commit as `Codex <codex@openai.com>` or `Claude <noreply@anthropic.com>` as appropriate.

Cloud sessions push branches through their proxy.

## Deliver and verify

Push the result and follow [CI](../../../.github/workflows/ci.yml) for that exact SHA. On
the PC or Frame use `gh run watch` and `gh run view --log-failed`. In the cloud, subscribe to
the PR and use the GitHub tools for jobs and logs. Investigate failures and fix them. On a
docs-only branch CI checks only the links. Verify the changed content yourself. If CI
stalls, continue available checks locally.

## Review on the PR

Every PR needs a review before the merge, published on the PR. The reviewer is an agent that
did not write the change. GitHub does not call one: the author's chat starts it. `main` accepts
a PR only with the reviewer's approval and every thread resolved, so a missing review and a
finding posted as a thread block the merge by themselves, even after the chats are gone. A new
commit drops the approval and needs another review. Bringing in `main` without conflicts keeps
it.

The reviewer bot opens no PRs and pushes nothing: GitHub closes the PR and refuses the push. The
reviewer:

- Submits one review of an exact SHA with the event `REQUEST_CHANGES` if it opens threads,
  otherwise `APPROVE`. With auto-merge on, `APPROVE` is the merge. Always send `commit_id`: then
  GitHub refuses to approve a commit that is no longer the latest. Without it the approval would
  go to code you have not read.
- In a cloud session uses `COMMENT`: an approval from there would look like the owner's. `main`
  does not count it. The approval, resolving threads and auto-merge take an agent on the PC: tell
  the owner that the PR waits for one.
- Opens a thread for each finding that must be settled before the merge, on a changed line or
  on a changed file as a whole. State what breaks, where, and how you checked it. GitHub
  refuses threads outside the diff, and one such line rejects the entire review. For a place
  the PR does not touch, use the closest changed file and name the real place in the text.
- Puts the verdict, what was checked and optional remarks marked «не блокирует» in the review
  body. The body blocks nothing, so a finding that must be settled needs a thread. Submit the
  review even without findings.

The author replies in the thread with the fixing commit or a reasoned objection and leaves the
thread open. The reviewer checks the new SHA, submits a review of it the same way and resolves
the threads it settles. If the reviewer is gone, another agent that did not write the change
does this: it acts as the same bot, so its verdict replaces the old one. GitHub lets the author
bot resolve threads too. Never resolve a thread to get a merge through. GitHub also lists every
thread reply as a review with an empty body: only an entry with a verdict counts.

The repository is public. Never post the owner's private words, addresses or the contents of
personal files. Leave experiments, scripts and long logs in `.wt/reports/` and post the
conclusion with its numbers and command. A message to another chat about a review carries only
the link to it.

```bash
# {"commit_id": "<SHA>", "event": "REQUEST_CHANGES", "body": "…",
#  "comments": [{"path": "…", "line": 12, "side": "RIGHT", "body": "…"}]}
tools/bot.sh reviewer gh api "repos/{owner}/{repo}/pulls/<N>/reviews" --input review.json
# a thread on a whole file
tools/bot.sh reviewer gh api "repos/{owner}/{repo}/pulls/<N>/comments" -f commit_id=<SHA> -f path=<file> -f subject_type=file -F body=@finding.md
# the author's reply in a thread, by the id of its first comment
tools/bot.sh author gh api "repos/{owner}/{repo}/pulls/<N>/comments/<ID>/replies" -F body=@reply.md
# threads, then resolve one
gh api graphql -F owner="{owner}" -F repo="{repo}" -F pr=<N> -f query='query($owner:String!,$repo:String!,$pr:Int!){
  repository(owner:$owner,name:$repo){pullRequest(number:$pr){reviewThreads(first:100){nodes{
    id isResolved path line originalLine comments(first:100){nodes{databaseId body}}}}}}}'
tools/bot.sh reviewer gh api graphql -f id=<THREAD> -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}'
```

## Preserve the PR in main

The PR title and full description become the single commit in `main`. The title also
becomes a release note. Use a Conventional Commit header in Russian describing the effect
in the headset or the change to tools, tests or docs. Keep both fields current. Describe
the result, verification including CI, any genuine blocker, a visible yes/no headset check
when relevant, and `Closes #N`. The first merged PR with that line closes the issue: if it takes
several, put it only in the last.

When reorganizing instructions, link each affected rule to its new location in the PR
description. For any change in meaning or removal, state what the owner approved.

GitHub lets a PR into `main` only squashed, with the branch up to date, «Все проверки» green,
every review thread resolved and the reviewer's approval. Once the title and description are
final, turn on auto-merge with `tools/bot.sh author gh pr merge <N> --squash --auto`. GitHub
then merges the PR as soon as all of that holds. Use it only for PRs into `main`: nothing guards
other branches. GitHub does not update a branch that `main` has left behind, also while the PR
waits for the owner: run `tools/bot.sh author gh pr update-branch <N>`, or merge `main` by hand
if it conflicts. Follow the PR until it is merged.

Leave auto-merge off for changes to `godot/` outside `godot/tests/`, `flake.nix` or
`tools/export.sh`: the owner merges them or turns it on, unless they explicitly ask you to
merge in chat. Leave it off too if the owner asks to keep the change on its branch. Once on, it
stays on, whatever is pushed later. Before a push that brings such a change into a PR with
auto-merge, or adds to one where the owner turned it on, and as soon as the owner asks to wait,
run `tools/bot.sh author gh pr merge <N> --disable-auto`. The owner triggers releases in Actions.

Edit the PR before merging. Let GitHub generate the squash message from the PR and credit
the branch authors. Omit `commit_title` and `commit_message` from the merge API call or
run the merge command above without subject or body overrides. A custom message can drop the
`Co-authored-by` trailers. After merging, check the resulting commit for the PR title, full
description and credit for each author, including the agent.

## Clean up after the merge

Once the PR is merged, by you or by the owner, remove the task's worktrees, the ones for tests
too, and its local branch. First see, from the main checkout, that nothing of yours is left out
of the PR, which may be ahead of your copy:

```bash
git -C .wt/<folder> fetch origin pull/<N>/head   # there: each worktree has a FETCH_HEAD of its own
git -C .wt/<folder> log --oneline FETCH_HEAD..HEAD <branch>
```

A commit in that list is in no PR: stop and keep the folder. Git deletes ignored files such as
builds with the worktree and says nothing: move what is worth keeping to the main checkout's
`.wt/reports/`. Only then:

```bash
git worktree remove .wt/<folder>   # refuses while there are uncommitted files: look at them
git branch -D <branch>             # -d refuses after a squash
```

Leave the worktrees and branches of other tasks alone.
