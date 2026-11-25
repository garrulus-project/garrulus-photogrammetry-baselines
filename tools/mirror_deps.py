#!/usr/bin/env python3
"""Mirror every git dependency of the ODM SuperBuild (recursively incl. submodules).

Why: anonymous GitHub clones failed intermittently inside the docker build, and 9
of ODM 3.6.2's dependencies are pinned to branch names rather than commits. The
mirrors make the build independent of the network and freeze each branch at a
recorded commit. During the build, git is redirected to the mirrors with
url.<mirror>.insteadOf, so ODM's own sources stay unchanged; git verifies every
checked-out commit by hash.

Writes:
  <mirrors>/<host>/<path>   bare mirrors (not committed)
  <lock>                    url, ref, resolved commit, date, submodules

Usage:
  mirror_deps.py <odm-source-dir> --mirrors DIR --lock OUT.json [--pin LOCK.json]

--pin LOCK.json: before resolving, move every branch/tag named in LOCK.json to the
commit recorded there (the commit must exist in the mirror). With it, a fresh set of
mirrors reproduces LOCK.json even if upstream branches have moved on since; build.sh
uses it and then requires OUT.json == odm/deps.lock.json. Without --pin, branch names
resolve to the current upstream heads (only for a deliberate update of the lock).
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlparse

MIRRORS = Path()            # set in main() from --mirrors
PINS: dict[tuple[str, str], str] = {}   # (url, ref) -> commit, from --pin
ENV = {"GIT_TERMINAL_PROMPT": "0", "PATH": "/usr/bin:/bin"}

# Git dependencies that the dependencies themselves fetch during their CMake build
# (found by scanning the mirrored sources at their pinned commits; see check_complete).
NESTED = [
    ("https://github.com/dthuerck/mapmap_cpu", "fa526e0963ca3e431a02aa7b9e87b85ba8a8e304",
     "OpenDroneMap/mvs-texturing@c5a4d0c:elibs/CMakeLists.txt"),
    ("https://github.com/pierotofy/rayint.git", "cuda",
     "OpenDroneMap/mvs-texturing@c5a4d0c:elibs/CMakeLists.txt"),
    ("https://github.com/microsoft/LightGBM", "e4231205a3bac13662a81db9433ddaea8924fbce",
     "uav4geo/OpenPointClass@dd6a560:CMakeLists.txt (ODM sets -DWITH_GBT=ON)"),
    ("https://github.com/alicevision/popsift", "a19d394d280593f4f8a0692fa12f9a3e837a3df3",
     "OpenDroneMap/pypopsift@fe2d1cc:CMakeLists.txt"),
]

# Nested dependencies fetched as plain sources (ExternalProject with empty
# CONFIGURE/BUILD/INSTALL commands): their own CMake files never run, so git URLs in
# them are not part of the build.
SOURCE_ONLY = {
    "https://github.com/dthuerck/mapmap_cpu": "mvs-texturing elibs: CONFIGURE_COMMAND/BUILD_COMMAND empty",
    "https://github.com/pierotofy/rayint.git": "mvs-texturing elibs: CONFIGURE_COMMAND/BUILD_COMMAND empty",
}

# Paths inside dependencies whose git URLs are not used by the ODM build
# (tests, CI, packaging, benchmarks, dev containers, maintainer scripts).
NOT_BUILT = re.compile(r"(^|/)(tests?|untests|ci|scripts|\.github|\.devcontainer|bench|fuzzers|doc|docs)/"
                       r"|resync_from_upstream\.sh$|package\.sh$")


def git(*args: str, cwd: Path | None = None) -> str:
    return subprocess.run(["git", *args], cwd=cwd, env=ENV, check=True,
                          capture_output=True, text=True).stdout.strip()


def mirror_path(url: str) -> Path:
    u = urlparse(url)
    return MIRRORS / u.netloc / u.path.strip("/")


def ensure_mirror(url: str) -> Path:
    path = mirror_path(url)
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        print(f"  mirroring {url}", flush=True)
        git("clone", "--mirror", "--quiet", url, str(path))
    return path


def pin(path: Path, url: str, ref: str) -> None:
    """Point branch/tag `ref` of the mirror at the commit recorded for (url, ref) in the --pin lock."""
    commit = PINS.get((url, ref))
    if commit is None or re.fullmatch(r"[0-9a-f]{40}", ref):
        return
    try:
        git("cat-file", "-e", f"{commit}^{{commit}}", cwd=path)
    except subprocess.CalledProcessError:
        raise SystemExit(f"{url}: pinned commit {commit} ({ref}) is not in the mirror")
    for candidate in (f"refs/heads/{ref}", f"refs/tags/{ref}"):
        try:
            git("rev-parse", "--verify", "--quiet", candidate, cwd=path)
        except subprocess.CalledProcessError:
            continue
        git("update-ref", candidate, commit, cwd=path)
        return
    raise SystemExit(f"{url}: ref {ref!r} not found in the mirror")


def _read_pins(lock: dict) -> None:
    for top in lock["dependencies"]:
        for e in _walk(top):
            PINS[(e["url"], e["ref"])] = e["commit"]


def resolve(path: Path, ref: str) -> str:
    """Commit for a ref, as git in the build would resolve it from a fresh clone."""
    if re.fullmatch(r"[0-9a-f]{40}", ref):
        git("cat-file", "-e", f"{ref}^{{commit}}", cwd=path)
        return ref
    for candidate in (f"refs/heads/{ref}", f"refs/tags/{ref}"):
        try:
            return git("rev-parse", "--verify", f"{candidate}^{{commit}}", cwd=path)
        except subprocess.CalledProcessError:
            continue
    raise SystemExit(f"cannot resolve {ref!r} in {path}")


def submodules(path: Path, commit: str, parent_url: str) -> list[dict]:
    try:
        text = git("show", f"{commit}:.gitmodules", cwd=path)
    except subprocess.CalledProcessError:
        return []
    entries, current = [], {}
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("[submodule"):
            current = {}
            entries.append(current)
        elif "=" in line:
            k, v = (s.strip() for s in line.split("=", 1))
            current[k] = v
    out = []
    for e in entries:
        url = e["url"]
        if url.startswith("../") or url.startswith("./"):
            url = parent_url.rstrip("/").rsplit("/", 1)[0] + "/" + url.split("/", 1)[1]
        tree = git("ls-tree", commit, e["path"], cwd=path).split()
        if len(tree) < 3 or tree[1] != "commit":
            continue  # submodule entry without a gitlink at this commit
        out.append({"path": e["path"], "url": url, "commit": tree[2]})
    return out


def lock_entry(url: str, ref: str, source: str | None = None) -> dict:
    path = ensure_mirror(url)
    pin(path, url, ref)
    commit = resolve(path, ref)
    date = git("show", "-s", "--format=%cI", commit, cwd=path)
    subs = []
    for s in submodules(path, commit, url):
        sub = lock_entry(s["url"], s["commit"])
        sub["path"] = s["path"]
        subs.append(sub)
    entry = {"url": url, "ref": ref, "commit": commit, "committed": date, "submodules": subs}
    if url in SOURCE_ONLY:
        entry["source_only"] = SOURCE_ONLY[url]
    if source:
        entry["declared_in"] = source
    return entry


def declared_deps(odm: Path) -> list[tuple[str, str, str]]:
    deps = []
    files = [odm / "SuperBuild" / "CMakeLists.txt", *sorted((odm / "SuperBuild" / "cmake").glob("External-*.cmake"))]
    for f in files:
        repo = None
        for line in f.read_text().splitlines():
            m = re.search(r"GIT_REPOSITORY\s+(\S+)", line)
            if m:
                repo = m.group(1)
            m = re.search(r"GIT_TAG\s+(\S+)", line)
            if m and repo:
                deps.append((repo, m.group(1), str(f.relative_to(odm))))
                repo = None
    return deps


def _walk(entry: dict):
    yield entry
    for sub in entry["submodules"]:
        yield from _walk(sub)


def check_complete(lock: dict) -> None:
    """Fail if any build-relevant CMake file of a mirrored dependency fetches an unmirrored git URL."""
    mirrored = {mirror_path(e["url"]) for top in lock["dependencies"] for e in _walk(top)}
    missing = []
    for top in lock["dependencies"]:
        for e in _walk(top):
            if e["url"] in SOURCE_ONLY:
                continue
            out = git("grep", "-n", "-I", "-E", r"GIT_REPOSITORY\s+\"?https?://", e["commit"], "--",
                      "*CMakeLists.txt", "*.cmake", cwd=mirror_path(e["url"])) if _has_hits(e) else ""
            for line in out.splitlines():
                _, path, _, text = line.split(":", 3)
                if NOT_BUILT.search(path):
                    continue
                url = re.search(r"https?://[^\s\")]+", text).group(0)
                if mirror_path(url) not in mirrored:
                    missing.append(f"{e['url']}@{e['commit'][:10]}:{path}: {url}")
    if missing:
        raise SystemExit("unmirrored git dependencies:\n  " + "\n  ".join(missing))


def _has_hits(e: dict) -> bool:
    r = subprocess.run(["git", "grep", "-q", "-I", "-E", r"GIT_REPOSITORY\s+\"?https?://", e["commit"], "--",
                        "*CMakeLists.txt", "*.cmake"], cwd=mirror_path(e["url"]), env=ENV)
    return r.returncode == 0


def main() -> int:
    global MIRRORS
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("odm", type=Path, help="ODM source tree (tag v3.6.2)")
    ap.add_argument("--mirrors", type=Path, required=True, help="directory for the bare mirrors")
    ap.add_argument("--lock", type=Path, required=True, help="lock file to write")
    ap.add_argument("--pin", type=Path, help="existing lock whose commits the mirrors are pinned to")
    args = ap.parse_args()
    MIRRORS = args.mirrors.resolve()
    MIRRORS.mkdir(parents=True, exist_ok=True)
    if args.pin:
        _read_pins(json.loads(args.pin.read_text()))
    odm = args.odm.resolve()
    lock = {"odm_commit": git("rev-parse", "HEAD", cwd=odm), "dependencies": []}
    for url, ref, src in declared_deps(odm):
        print(f"{url} @ {ref}", flush=True)
        lock["dependencies"].append(lock_entry(url, ref, src))
    for url, ref, src in NESTED:
        print(f"{url} @ {ref} (nested)", flush=True)
        lock["dependencies"].append(lock_entry(url, ref, src))
    check_complete(lock)
    args.lock.write_text(json.dumps(lock, indent=2) + "\n")
    hosts = sorted({p.name for p in MIRRORS.iterdir()})
    print(f"wrote {args.lock}; mirror hosts: {hosts}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
