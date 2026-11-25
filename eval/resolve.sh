#!/usr/bin/env bash
# Resolve eval/environment.yml once into an explicit lock (URL + md5 per package).
# Re-run only to deliberately update the environment; commit the new lock.
# The image itself is built only from conda-lock.txt (./build.sh eval).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
PKGS="${BASELINES_MAMBA_PKGS:-$REPO/work/mamba-pkgs}"   # package cache (gitignored)
BASE=mambaorg/micromamba@sha256:c3897a06f87c1c13f038188b3665a8c4162da62eac5109ae6a939d1e290dcefa
mkdir -p "$PKGS"
docker run --rm --user "$(id -u):$(id -g)" \
    -e MAMBA_ROOT_PREFIX=/tmp/mamba -e CONDA_PKGS_DIRS=/pkgs -e HOME=/tmp \
    -v "$HERE:/spec" -v "$PKGS:/pkgs" \
    --entrypoint /bin/bash "$BASE" -c '
        set -euo pipefail
        micromamba create -y -q -n eval -f /spec/environment.yml
        micromamba env export -n eval --explicit --md5 > /spec/conda-lock.txt.tmp
        micromamba list -n eval > /spec/conda-list.txt.tmp
    '
mv "$HERE/conda-lock.txt.tmp" "$HERE/conda-lock.txt"
mv "$HERE/conda-list.txt.tmp" "$HERE/conda-list.txt"
echo "resolved: $(grep -c '^https' "$HERE/conda-lock.txt") packages"
