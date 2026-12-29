"""Choose the sources for one export. Run by export.sh inside the tests' environment."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import zipfile

from frame_build import sha256

ROOT = Path(__file__).resolve().parents[1]


def snapshot(dest):
    """The whole tree as it is now, with local edits and new files: the export and the stereo test
    both start from this copy, so later edits affect neither. Never choose here what the test needs.
    Everywhere else, in CI too, it runs from a whole tree, so a file missing from such a choice
    would fail it only in an export (#363)."""
    # Git ignores all of build/, but Godot can still pack resources from there. Leave out
    # only our products and rebuild the import cache from this copy, never the live tree.
    project = ROOT / "godot"

    def products(directory, names):
        directory = Path(directory)
        if directory == project:
            return {".godot", "build.json"}
        if directory == project / "build":
            return {name for name in names if name in ("wormhole_vr.arm64", "wormhole_vr.x86_64")
                    or (name.startswith("wormhole_vr_") and name.endswith(".zip"))}
        return set()

    shutil.copytree(project, dest / "godot", ignore=products)
    # Outside godot/ .gitignore tells the products, among them the worktrees and a completion
    # record left by a stereo test run by hand.
    listed = subprocess.run(["git", "-C", ROOT, "ls-files", "-z", "--deduplicate", "--cached", "--others",
                             "--exclude-standard", "--", ":!godot"], check=True, stdout=subprocess.PIPE).stdout
    for name in os.fsdecode(listed).split("\0")[:-1]:
        source, copy = ROOT / name, dest / name
        if source.is_symlink():
            target = Path(os.path.normpath(copy.parent / os.readlink(source)))
            if not target.is_relative_to(dest):
                raise SystemExit(f"{name} leads out of the tree: an edit there would reach the stereo test "
                                 "past the snapshot and its hash")
        elif not source.is_file():
            continue    # deleted, but still in Git's index, or a repository inside this one
        copy.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, copy, follow_symlinks=False)


def fingerprint(tree):
    sources = {str(p.relative_to(tree)): os.readlink(p) if p.is_symlink() else sha256(p)
               for p in tree.rglob("*") if p.is_symlink() or p.is_file()}
    return hashlib.sha256(json.dumps(sources, sort_keys=True).encode()).hexdigest()


def selected(godot, preset, project, paths):
    if not paths:
        return False
    # These control the pack itself. They need not occur as entries in it.
    if paths & {"project.godot", "export_presets.cfg", "override.cfg"}:
        return True
    # Ask the preset, including its importers and filters. Converted resources keep a
    # .remap or .import under the source name. Compare sources, not compiled bytes:
    # even two exports of the same scene can differ in their generated IDs.
    pack = project.with_suffix(".zip")
    run_godot(godot, project, "--export-pack", preset, pack)
    with zipfile.ZipFile(pack) as archive:
        files = set(archive.namelist())
    for path in paths:
        name = path.removesuffix(".uid")
        if {name, name + ".remap", name + ".import"} & files:
            return True
    return False


def prepare(godot, preset, work, short, verify):
    # The export and the stereo test import at once, each into a cache of its own.
    tree = shutil.copytree(work / "source/godot", work / "godot")
    with zipfile.ZipFile(work / "head.zip") as head:
        committed = {p for p in head.namelist() if not p.endswith("/")}
        current = {p.relative_to(tree).as_posix() for p in tree.rglob("*") if p.is_file()}
        changed = committed ^ current
        # Adding or removing .gdignore can hide or expose unchanged resources, too.
        for marker in [p for p in changed if p.endswith("/.gdignore")]:
            prefix = marker.removesuffix(".gdignore")
            changed.update(p for p in committed | current if p.startswith(prefix))
        changed.update(p for p in committed & current if head.read(p) != (tree / p).read_bytes())
        if not changed:
            return short
        # A probe imports resources and can generate UIDs. Keep it off the snapshot.
        probe = shutil.copytree(tree, work / "probe")
        if selected(godot, preset, probe, changed & current):
            return short + "+"
        # Deleted or hidden resources can only be found in the old pack.
        clean = work / "clean"
        head.extractall(clean)
        if selected(godot, preset, clean, changed & committed):
            return short + "+"
        if not verify:
            # For a plain export with only excluded changes use the commit.
            # Verification must keep local tests even though they are not packed.
            shutil.rmtree(tree)
            clean.rename(tree)
        return short


def private_editor(godot, work):
    """Godot's exporter writes every pack to /tmp/packtmp first, so two exports at once on a machine
    would write into one another's build. Beside a file _sc_ ("self-contained") the editor keeps its
    temporary files in its own folder, and with them its settings and the export templates."""
    data = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    folder = work / "editor"
    (folder / "editor_data").mkdir(parents=True)
    (folder / "_sc_").touch()
    (folder / "editor_data/export_templates").symlink_to((data / "godot/export_templates").resolve())
    # A copy, as Godot looks beside the file it really runs from: the flake's is a script that starts that.
    program = Path(shutil.which(godot)).resolve()
    wrapped = program.with_name(f".{program.name}-wrapped")
    return shutil.copy(wrapped if wrapped.exists() else program, folder / "godot")


def run_godot(godot, project, flag, preset, output):
    log = output.parent / "export.log"
    with log.open("wb") as stream:
        result = subprocess.run([godot, "--headless", "--path", project, flag, preset, output],
                                stdout=stream, stderr=subprocess.STDOUT)
    lines = log.read_text(errors="replace").splitlines()
    errors = [s for s in lines if s.startswith("ERROR") or "SCRIPT ERROR" in s or "SHADER ERROR" in s]
    if result.returncode or errors or not output.is_file() or not output.stat().st_size:
        print("\n".join(errors or lines[-20:]), file=sys.stderr)
        raise SystemExit("the export failed")


def interrupted(signum, frame):
    raise SystemExit(128 + signum)


def export(godot, work, preset, file, short, revision, target, check, label, mode, records):
    verify = mode == "verify"
    godot = private_editor(godot, work)
    source = work / "source"
    snapshot(source)
    commit = prepare(godot, preset, work, short, verify)
    build = {"commit": commit, "variant": target + check}
    if commit == short:
        build["source_commit"] = revision
    if verify:
        build["inputs"] = fingerprint(source)
        # Two attempts, even on identical sources, must not share a pending ZIP or proof.
        build["attempt"] = work.name.split(".")[-1]
        label += "_" + build["attempt"]
    marker = work / "godot/build.json"
    marker.write_text(json.dumps(build) + "\n")
    binary = work / file
    process = None
    try:
        if verify:
            shutil.copyfile(marker, source / "godot/build.json")
            process = subprocess.Popen([source / "tools/test_stereo.sh", "--full"], cwd=source,
                                       process_group=0)
        run_godot(godot, work / "godot", "--export-release", preset, binary)
        archive = work / "archive.zip"
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
            z.write(binary, file)
        dest = ROOT / "godot/build" / f"wormhole_vr_{label}{check}_{commit}_{target}.zip"
        if not verify:
            archive.replace(dest)
            print(f"{dest}: export only, no stereo result goes with it")
            return

        # Hash the private outputs, never a public path another export could replace.
        proof = dict(build, name=dest.name, archive=sha256(archive), executable=sha256(binary))
        records.mkdir(parents=True, exist_ok=True)
        record = records / (proof["archive"] + ".json")

        def status(state):
            tmp = work / "result.json"
            tmp.write_text(json.dumps(dict(proof, status=state)) + "\n")
            tmp.replace(record)

        status("incomplete")
        archive.replace(dest)
        print(f"{dest}: full stereo pending, do not use in the headset yet", flush=True)
        if process.wait() or not (source / ".wt/full-stereo").is_file():
            status("failed or interrupted")
            raise SystemExit(f"stereo failed or interrupted: keep {dest.name} out of the headset")
        if sha256(dest) != proof["archive"]:
            raise SystemExit("ZIP changed while checking stereo: refusing installation")
        status("passed")
        print(f"full stereo passed for {dest} (inputs {build['inputs']})")
    finally:
        if process is not None and process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            process.wait()


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    godot, directory, preset, file, short, revision, target, check, label, mode, records = sys.argv[1:]
    export(godot, Path(directory), preset, file, short, revision, target, check, label, mode, Path(records))
