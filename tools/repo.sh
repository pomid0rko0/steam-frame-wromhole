# Sourced by the tools after they set ROOT (the tree they are in), before anything else.
# Every tool runs in flake.nix's shell (what it gives and why: its top): outside it, the tool runs
# again, with its arguments, inside it, the flake of its own tree. Without Nix it goes on here:
# frame.sh installs, starts and stops the app from the Frame itself too, where there is none.
# (The option: an ordinary install of Nix has its commands for flakes switched off.)
if [ -z "${WORMHOLE_SHELL:-}" ] && command -v nix >/dev/null; then
	exec nix --extra-experimental-features "nix-command flakes" develop --option warn-dirty false "$ROOT" \
		--command "$(readlink -f "$0")" "$@"
fi
# REPO, the repository's own folder, which holds .wt/, also when the tool runs from a task's
# worktree (.wt/<branch>).
REPO=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && REPO=$(cd "$REPO/.." && pwd) || REPO=$ROOT
