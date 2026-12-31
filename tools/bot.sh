#!/usr/bin/env bash
# Runs a command that writes to GitHub as one of the project's two bots (GitHub Apps), not as the owner.
#   tools/bot.sh author <command...>     gh, git push or a script with them, as the bot that makes changes
#   tools/bot.sh reviewer <command...>   as the one that reviews them: GitHub lets nobody approve
#                                        their own PR, so a change and its review need two. It opens
#                                        no PR and pushes nothing, which GitHub's rights can't forbid
#   tools/bot.sh read <command...>       with a token that can't write: what gh of flake.nix does by
#                                        itself, so that an agent that forgot the bots gets a refusal
#                                        and does not write as the owner
#   tools/bot.sh add <author|reviewer> <App ID> <key.pem>
#                                        once on each machine: tries the bot's key and moves it to KEYS.
#                                        How to make the bots: README, «Боты для GitHub»
# A bot is its key, which never expires. GitHub takes the key only for a token that lives an hour, so
# each run gets a new one and a chat may come back to its PR any day. A command that runs longer, like
# gh run watch, is started again. The token opens this repository alone, even if the bot has more.
# Only the command sees it: the owner's login in gh and SSH key stay as they are, for all outside.
set -euo pipefail
usage() { sed -n '/^#   tools/,/^# A bot/{/^# A bot/d;s/^# //p}' "$0" >&2; exit 2; }
case ${1:-} in
	author|reviewer|read) [ $# -ge 2 ] || usage; role=$1 ;;
	add) [ $# = 4 ] && [[ $2 =~ ^(author|reviewer)$ && $3 =~ ^[0-9]+$ ]] || usage; role=$2 ;;
	*) usage ;;
esac
[ "$role ${*:2:3}" != "reviewer gh pr create" ] || { echo "the reviewer opens no PR: tools/bot.sh author gh pr create" >&2; exit 1; }
# In flake.nix's shell already, this file may be its gh's copy, with no tree around it.
if [ -z "${WORMHOLE_SHELL:-}" ]; then
	ROOT=$(cd "$(dirname "$0")/.." && pwd)
	. "$ROOT/tools/repo.sh"
fi
KEYS=${XDG_CONFIG_HOME:-$HOME/.config}/wormhole-vr/bots
repo=pomid0rko0/steam-frame-wromhole
rights=()   # all that the bot has
key=$role
if [ $role = read ]; then
	key=author
	for r in actions checks contents issues pull_requests statuses; do rights+=(-f "permissions[$r]=read"); done
fi

base64url() { base64 -w0 | tr '+/' '-_' | tr -d =; }
# as_app <App ID> <key> <gh api's arguments...>: asks GitHub as the app itself, by a pass signed with its
# key. It may only ask about itself and for tokens. (gh's own header would not say Bearer, which it needs.)
as_app() {
	local now pass signature
	now=$(date +%s)
	pass=$(printf '{"alg":"RS256","typ":"JWT"}' | base64url)
	pass+=.$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 60)) "$1" | base64url)
	signature=$(printf %s "$pass" | openssl dgst -sha256 -sign "$2" | base64url) || return
	GH_TOKEN=$pass.$signature gh api -H "Authorization: Bearer $pass.$signature" "${@:3}"
}
# token <App ID> <key> <jq filter>: what GitHub answers to the request for a new token
token() {
	local place
	place=$(as_app "$1" "$2" "repos/$repo/installation" --jq .id) || {
		echo "no access for the bot $role, why is above. Not Found: it is not installed on $repo" >&2
		return 1
	}
	as_app "$1" "$2" -X POST "app/installations/$place/access_tokens" -f "repositories[]=${repo#*/}" "${rights[@]}" --jq "$3"
}

if [ "$1" = add ]; then
	name=$(as_app "$3" "$4" app --jq .slug)
	may=$(token "$3" "$4" '.permissions | to_entries | map("\(.key) \(.value)") | join(", ")')
	mkdir -p "$KEYS/$role"
	chmod 700 "$KEYS" "$KEYS/$role"
	mv "$4" "$KEYS/$role/key.pem"
	chmod 600 "$KEYS/$role/key.pem"
	echo "$3" > "$KEYS/$role/id"
	echo "$role: $name[bot] on $repo, may: $may"
	exit
fi

[ -r "$KEYS/$key/key.pem" ] || { echo "no key of the bot $key on this machine: README, «Боты для GitHub»" >&2; exit 1; }
GH_TOKEN=$(token "$(cat "$KEYS/$key/id")" "$KEYS/$key/key.pem" .token)
[ -n "$GH_TOKEN" ] || { echo "GitHub gave no token for the bot $role" >&2; exit 1; }   # without one gh takes the owner's login
export GH_TOKEN
# git: over HTTPS with this token alone (the empty helper drops those of the owner's own settings).
# SSH would take the owner's key, and an address or a setting of theirs may lead there: it is shut.
export GIT_SSH_COMMAND='echo "tools/bot.sh: the bots have no SSH key, origin must lead to https://github.com or git@github.com:" >&2; exit 1; :'
export GIT_CONFIG_COUNT=3
export GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_0=git@github.com:
export GIT_CONFIG_KEY_1=credential.https://github.com.helper GIT_CONFIG_VALUE_1=
export GIT_CONFIG_KEY_2=credential.https://github.com.helper GIT_CONFIG_VALUE_2='!gh auth git-credential'
[ $role = author ] || GIT_CONFIG_VALUE_2='!echo "only tools/bot.sh author pushes" >&2; echo quit=1; :'
exec "${@:2}"
