"""Choose the sources for one export. Run by export.sh inside the tests' environment."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile


def snapshot(source, dest):
    # Git ignores all of build/, but Godot can still pack resources from there. Leave out
    # only our products and rebuild the import cache from this copy, never the live tree.
    def products(directory, names):
        directory = Path(directory)
        if directory == source:
            return {".godot", "build.json"}
        if directory == source / "build":
            return {name for name in names if name in ("wormhole_vr.arm64", "wormhole_vr.x86_64")
                    or (name.startswith("wormhole_vr_") and name.endswith(".zip"))}
        return set()

    shutil.copytree(source, dest, ignore=products)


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
    subprocess.run([godot, "--headless", "--path", project, "--export-pack", preset, pack], check=True)
    with zipfile.ZipFile(pack) as archive:
        files = set(archive.namelist())
    for path in paths:
        name = path.removesuffix(".uid")
        if {name, name + ".remap", name + ".import"} & files:
            return True
    return False


def prepare(godot, preset, work, short):
    tree = work / "godot"
    snapshot(Path(__file__).resolve().parents[1] / "godot", tree)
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
        if selected(godot, preset, tree, changed & current):
            return short + "+"
        # Deleted or hidden resources can only be found in the old pack. If only
        # excluded files changed, actually export the commit.
        clean = work / "clean"
        head.extractall(clean)
        if selected(godot, preset, clean, changed & committed):
            return short + "+"
        shutil.rmtree(tree)
        clean.rename(tree)
        return short


if __name__ == "__main__":
    godot, preset, directory, short, revision = sys.argv[1:]
    work = Path(directory)
    commit = prepare(godot, preset, work, short)
    build = {"commit": commit}
    if commit == short:
        # Old exports could claim the same short label despite extra resources.
        build["source_commit"] = revision
    (work / "godot/build.json").write_text(json.dumps(build) + "\n")
    (work / "commit").write_text(commit + "\n")
