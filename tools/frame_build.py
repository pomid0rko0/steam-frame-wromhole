"""Verify the exact archive and executable before frame.sh installs anything."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import time
from urllib.parse import quote
import zipfile

ROOT = Path(__file__).resolve().parents[1]
EXE = {"steam_frame": "wormhole_vr.arm64", "pc_linux": "wormhole_vr.x86_64"}   # by export.sh's target


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def api(path, output=subprocess.PIPE):
    result = subprocess.run(["gh", "api", "repos/{owner}/{repo}/" + path], cwd=ROOT, stdout=output)
    require(not result.returncode, "GitHub unavailable: cannot verify CI for " + path)
    if output == subprocess.PIPE:
        return json.loads(result.stdout)


def run_artifacts(path):
    page = 1
    while True:
        items = api(f"{path}/artifacts?per_page=100&page={page}")["artifacts"]
        yield from items
        if len(items) < 100:
            return
        page += 1


def ci_archive(ref, target, check, archive):
    # Choose one push, then poll that run only. A commit's check-runs can mix
    # several pushes. The workflow's final success covers all the stereo shares.
    encoded = quote(ref, safe="")
    commit = api("commits/" + encoded)["sha"]
    require(re.fullmatch("[0-9a-f]{40}", commit), "expected a full commit from GitHub")
    by_sha = len(ref) >= 4 and commit.startswith(ref.lower())
    query = f"event=push&head_sha={commit}&per_page=1"
    if not by_sha:
        query += "&branch=" + encoded
    runs = api("actions/workflows/ci.yml/runs?" + query)["workflow_runs"]
    require(runs, f"no CI push run for {ref} ({commit})")
    run = runs[0]
    branch = run["head_branch"] if by_sha else ref
    number, attempt = int(run["id"]), int(run["run_attempt"])
    path = f"actions/runs/{number}"
    origin = f"ci-{number}-{attempt}"
    deadline = time.monotonic() + 3600

    def validate(run):
        require(run["id"] == number and run["run_attempt"] == attempt and run["head_sha"] == commit
                and run["head_branch"] == branch and run["event"] == "push"
                and run["path"] == ".github/workflows/ci.yml",
                f"{origin}: different CI run, attempt or commit")
        if run["status"] != "completed":
            return False
        require(run["conclusion"] == "success", f"{origin}: CI ended with {run['conclusion']}")
        return True

    while not validate(run):
        require(time.monotonic() < deadline, f"{origin}: CI still running after one hour")
        print(f"{origin}: waiting for all CI tests", file=sys.stderr)
        time.sleep(30)
        run = api(path)
    # All attempts share one artifact list, even after a partial rerun.
    label = branch.replace("/", "-") + "_" + origin + ("_check" if check else "")
    prefix = f"wormhole_vr_{label}_"
    suffix = f"_{target}.zip"
    matches = []
    for item in run_artifacts(path):
        name = item["name"]
        if name.startswith(prefix) and name.endswith(suffix):
            short = name[len(prefix):-len(suffix)]
            if len(short) >= 7 and commit.startswith(short):
                matches.append((item, short))
    require(len(matches) == 1, f"{origin}: expected one {prefix}…{suffix}, found {len(matches)}")
    item, short = matches[0]
    producer = item["workflow_run"]
    require(producer["id"] == number and producer["head_sha"] == commit, f"{origin}: wrong artifact source")
    require(not item["expired"], f"{origin}: expired archive")
    artifact = int(item["id"])
    with archive.open("wb") as stream:
        api(f"actions/artifacts/{artifact}/zip", stream)
    require(item.get("digest") == "sha256:" + sha256(archive), f"{origin}: ZIP digest missing or different")
    require(validate(api(path)), f"{origin}: CI changed during download")
    return short, commit, f"{origin}-{artifact}"


def local_proof(records, archive, name):
    digest = sha256(archive)
    record = records / (digest + ".json")
    require(record.is_file(), "no full stereo result for this ZIP (unverified or changed): "
                              "use tools/export.sh, or give a commit/branch for CI")
    proof = json.loads(record.read_text())
    require(proof["archive"] == digest and proof["name"] == name, "changed or renamed ZIP: refusing installation")
    require(proof["status"] == "passed", f"local stereo {proof['status']}: refusing installation")
    return proof


def marker(binary):
    """build.json from the pack Godot embeds in the executable. Read here, so that an installation
    needs only Python: the Frame has neither Godot nor Nix. The layout is that of Godot's own reader
    (core/io/file_access_pack.cpp, PackedSourcePCK::try_open_pack), and test_export.sh compares the
    two on every kind of build. Whatever an export of ours does not have is refused."""
    data = binary.read_bytes()
    # The executable ends with the pack's length and, once more, its signature.
    end = len(data) - 12
    require(end >= 0, "no pack embedded in the executable")
    length, signature = struct.unpack_from("<Q4s", data, end)
    pack = data[max(end - length, 0):end]
    require(signature == b"GDPC" and len(pack) == length and pack.startswith(b"GDPC"),
            "no pack embedded in the executable")
    version, flags, files, at = struct.unpack_from("<I12xIQQ", pack, 4)     # 12x: the engine's version
    # The flag: offsets count from the pack's start. Others are of encrypted or divided packs.
    require(version in (3, 4) and flags == 2, f"unknown pack format {version}, flags {flags}")
    count, = struct.unpack_from("<I", pack, at)
    at += 4
    found = []
    for _ in range(count):
        length, = struct.unpack_from("<I", pack, at)
        entry = struct.Struct(f"<{length}sQQ16sI")
        name, *rest = entry.unpack_from(pack, at + 4)
        at += 4 + entry.size
        if name.rstrip(b"\0").removeprefix(b"res://") == b"build.json":
            found.append(rest)
    require(len(found) == 1, f"expected one build.json in the executable, found {len(found)}")
    offset, size, md5, flags = found[0]
    require(not flags, f"build.json is not a plain file: flags {flags}")
    content = pack[files + offset:files + offset + size]
    require(hashlib.md5(content).digest() == md5, "damaged build.json in the executable")
    build = json.loads(content)
    require(isinstance(build, dict) and isinstance(build.get("commit"), str), "invalid build.json in the executable")
    return build


def prepare(records, tmp, build, target, check):
    archive = tmp / "build.zip"
    local = Path(build).is_file()
    if local:
        # Never reopen the caller's path after verification, even for extraction.
        shutil.copyfile(build, archive)
        proof = local_proof(records, archive, Path(build).name)
        short, source, origin = proof["commit"], proof["inputs"], "local"
        require(re.fullmatch("[0-9a-f]{64}", source), "invalid local inputs")
        variant = proof["variant"]
        require(variant in (target, target + "_check"), f"not a {target} build: {variant}")
        require(not check or variant == target + "_check", "not a one-eye build")
    else:
        require(not build.endswith(".zip") and not build.startswith(("/", "./", "../")),
                f"no such ZIP: {build}")
        short, source, origin = ci_archive(build, target, check, archive)
        variant = target + ("_check" if check else "")

    require(re.fullmatch(r"[0-9a-f]{7,40}\+?", short), "invalid build label")
    with zipfile.ZipFile(archive) as z:
        require(z.namelist() == [EXE[target]], f"expected exactly one {EXE[target]}")
        binary = Path(z.extract(EXE[target], tmp))
    digest = sha256(binary)
    if local:
        require(proof["executable"] == digest, "executable differs from the verified export")
    meta = marker(binary)
    require(meta["commit"] == short, "embedded label does not match the verified build")
    if local:
        require(all(meta[k] == proof[k] for k in ("variant", "inputs", "attempt")),
                "embedded inputs or preset do not match the verified export")
    else:
        require(meta.get("source_commit") == source and meta.get("variant") == variant,
                "embedded source or preset does not match CI")
    print(digest, short, variant, source, origin)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("records", type=Path)
    parser.add_argument("tmp", type=Path)
    parser.add_argument("--pc-linux", dest="target", action="store_const", const="pc_linux", default="steam_frame")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("build")
    args = parser.parse_args()
    try:
        prepare(args.records, args.tmp, args.build, args.target, args.check)
    except (OSError, KeyError, TypeError, ValueError, OverflowError, struct.error, zipfile.BadZipFile,
            subprocess.CalledProcessError) as error:
        raise SystemExit(f"cannot verify the build: {error}") from error
