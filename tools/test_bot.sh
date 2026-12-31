#!/usr/bin/env bash
# tools/bot.sh: what a command run through it sends to GitHub comes from the bot and never from the
# owner, whose own gh login and git password are here too, and flake.nix's gh by itself can't write.
# GitHub is a stand-in that checks the key's signature as the real one does. What the real one lets a
# bot do is not tested here.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/tools/repo.sh"
mkdir -p "$REPO/.wt/.out"
box=$(mktemp -d "$REPO/.wt/.out/test-bot.XXXXXX")
trap 'kill $github 2>/dev/null || true; rm -rf "$box"' EXIT
failed=0
check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: «$2», expected «$3»"; failed=1; fi; }

# the owner's own access, which must not be used
export HOME=$box/home XDG_CONFIG_HOME=$box/config GH_CONFIG_DIR=$box/gh GIT_CONFIG_GLOBAL=$box/gitconfig
unset GH_TOKEN GITHUB_TOKEN
mkdir -p "$HOME" "$GH_CONFIG_DIR"
printf 'http_unix_socket: %s\n' "$box/s" > "$GH_CONFIG_DIR/config.yml"
printf 'github.com:\n    user: owner\n    oauth_token: owner-token\n' > "$GH_CONFIG_DIR/hosts.yml"
git config --global credential.helper '!printf "username=owner\npassword=owner-token\n"; :'

git init -q "$box/tree"
git -C "$box/tree" remote add origin git@github.com:pomid0rko0/steam-frame-wromhole.git
mkdir "$box/tree/tools"
cp "$ROOT/tools/"{bot,repo}.sh "$box/tree/tools/"
bot() { (cd "$box/tree" && tools/bot.sh "$@"); }

openssl genrsa -traditional -out "$box/app.pem" 2048 2>/dev/null
openssl rsa -in "$box/app.pem" -pubout -out "$box/app.pub" 2>/dev/null
openssl genrsa -traditional -out "$box/other.pem" 2048 2>/dev/null
cat > "$box/github.py" <<'P'
import base64, http.server, json, os, socketserver, subprocess, sys, time
box = sys.argv[1]
def raw(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
def is_app(header):
    kind, _, jwt = header.partition(" ")
    if kind != "Bearer" or jwt.count(".") != 2: return False
    text, signature = jwt.rsplit(".", 1)
    open(box + "/signature", "wb").write(raw(signature))
    good = subprocess.run(["openssl", "dgst", "-sha256", "-verify", box + "/app.pub", "-signature", box + "/signature"],
                          input=text.encode(), capture_output=True).returncode == 0
    says = json.loads(raw(text.split(".")[1]))
    return good and says["iss"] == "123" and says["iat"] <= time.time() < says["exp"] <= time.time() + 600
class GitHub(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        who, ask = self.headers.get("Authorization", ""), (self.command, self.path)
        open(box + "/asked", "a").write(self.path + "\n")
        code, out = 404, {"message": "Not Found"}
        if ask == ("GET", "/user"): code, out = 200, {"login": who.split(" ")[-1]}
        elif not is_app(who): code, out = 401, {"message": "Bad credentials"}
        elif ask == ("GET", "/app"): code, out = 200, {"slug": "some-bot"}
        elif ask == ("GET", "/repos/pomid0rko0/steam-frame-wromhole/installation") and not os.path.exists(box + "/removed"):
            code, out = 200, {"id": 7}
        elif ask == ("POST", "/app/installations/7/access_tokens") and json.loads(body)["repositories"] == ["steam-frame-wromhole"]:
            code, out = 201, {"token": "bot-token", "permissions": {"contents": "write", "metadata": "read"}}
            rights = json.loads(body).get("permissions")   # none asked for: all that the bot has
            if rights: out["token"] = "read-token" if set(rights.values()) == {"read"} else "odd-token"
            if os.path.exists(box + "/no-token"): del out["token"]
        data = json.dumps(out).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    do_GET = do_POST = answer
socketserver.ThreadingUnixStreamServer(box + "/s", GitHub).serve_forever()
P
python3 "$box/github.py" "$box" &
github=$!
for _ in $(seq 100); do [ -S "$box/s" ] && break; sleep 0.1; done

check "the stand-in sees the owner without the script" "$(gh api user --jq .login)" owner-token
check "a role without a key does not run the command as the owner" "$(bot author echo ran 2>/dev/null || echo refused)" refused
check "a key of another app is refused" "$(bot add author 123 "$box/other.pem" 2>/dev/null || echo refused)" refused
check "and stays where it was" "$(ls "$box/other.pem" "$XDG_CONFIG_HOME" 2>/dev/null)" "$box/other.pem"
rm "$box/asked"
check "a key that cannot be read is not taken to GitHub" "$(bot add author 123 "$box/none.pem" 2>/dev/null || echo refused) $(cat "$box/asked" 2>/dev/null)" "refused "
cp "$box/app.pem" "$box/download.pem"
check "add says who the bot is and what it may" "$(bot add author 123 "$box/download.pem")" \
	"author: some-bot[bot] on pomid0rko0/steam-frame-wromhole, may: contents write, metadata read"
key=$XDG_CONFIG_HOME/wormhole-vr/bots/author/key.pem
check "the key is moved, for the owner's eyes only" "$(stat -c %a "$key" "${key%/*}" | xargs) $(ls "$box/download.pem" 2>/dev/null)" "600 700 "
check "gh writes as the bot" "$(bot author gh api user --jq .login)" bot-token
check "flake.nix's gh by itself takes a token that only reads" "$(gh api user --jq .login)" read-token
check "but not over a token it is given, as in CI" "$(GH_TOKEN=given gh api user --jq .login)" given
check "the owner's login can still be seen to" "$(gh auth token)" owner-token
check "git pushes over HTTPS, not by the owner's SSH key" "$(bot author git remote get-url --push origin)" \
	https://github.com/pomid0rko0/steam-frame-wromhole.git
check "with the bot's token, not the owner's password" \
	"$(printf 'protocol=https\nhost=github.com\n\n' | bot author git credential fill | grep -E '^(username|password)=' | tr '\n' ' ')" \
	"username=x-access-token password=bot-token "
# the owner's SSH key, in the ways git may be led to it
cat > "$box/ssh" <<S
#!/bin/sh
touch "$box/owner-ssh"
S
chmod +x "$box/ssh"
git config --global core.sshCommand "$box/ssh"
push() { git -C "$box/tree" remote set-url origin "$1"; bot author timeout 20 git push origin HEAD:refs/heads/x >/dev/null 2>&1 && echo pushed; ls "$box/owner-ssh" 2>/dev/null; rm -f "$box/owner-ssh"; }
git -C "$box/tree" -c user.name=x -c user.email=x@x.invalid commit -q --allow-empty -m x
git -C "$box/tree" push "ssh://git@github.com/pomid0rko0/steam-frame-wromhole.git" HEAD:refs/heads/x 2>/dev/null || true
check "without the script git takes the owner's SSH key" "$(ls "$box/owner-ssh")" "$box/owner-ssh"
rm "$box/owner-ssh"
check "with it an ssh:// origin does not" "$(push ssh://git@github.com/pomid0rko0/steam-frame-wromhole.git)" ""
git config --global url.git@github.com:.pushInsteadOf https://github.com/
check "nor an HTTPS one that the owner's settings turn to SSH" "$(push https://github.com/pomid0rko0/steam-frame-wromhole.git)" ""
git config --global --unset url.git@github.com:.pushInsteadOf
git -C "$box/tree" remote set-url origin git@github.com:pomid0rko0/steam-frame-wromhole.git
check "arguments with spaces arrive whole" "$(bot author printf '%s|' 'a b' '' 'c"d')" 'a b||c"d|'
check "the command's exit status comes back" "$(bot author bash -c 'exit 7' && echo 0 || echo $?)" 7
check "the other role still has no key" "$(bot reviewer echo ran 2>/dev/null || echo refused)" refused
cp "$box/app.pem" "$box/download.pem"
bot add reviewer 123 "$box/download.pem" >/dev/null
check "the reviewer writes as the bot" "$(bot reviewer gh api user --jq .login)" bot-token
check "but opens no PR" "$(bot reviewer gh pr create --title x 2>&1 || echo refused)" \
	"the reviewer opens no PR: tools/bot.sh author gh pr create
refused"
password() { printf 'protocol=https\nhost=github.com\n\n' | GIT_TERMINAL_PROMPT=0 bot "$1" git credential fill 2>/dev/null | grep '^password=' || echo none; }
check "and gets no password to push with, nor does reading" "$(password reviewer) $(password read)" "none none"
touch "$box/no-token"
check "an answer without a token does not run the command as the owner" "$(bot author gh api user --jq .login 2>/dev/null || echo refused)" refused
touch "$box/removed"
check "a bot removed from the repository does not run the command" "$(bot author echo ran 2>/dev/null || echo refused)" refused
exit $failed
