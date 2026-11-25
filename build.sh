#!/usr/bin/env bash
# Rebuild the pinned engine images from their upstream release tags (CUDA 12.8.1 base).
#
# Why: the official ODM 3.6.2-gpu / COLMAP 4.2.1 images use CUDA 12.9.1, which drivers that
# support at most CUDA 12.8 cannot run. Deviations from upstream are only:
#   odm/upstream.diff        FROM lines -> nvidia/cuda 12.8.1 (pinned digest)
#   colmap/upstream.diff     FROM lines -> nvidia/cuda 12.8.1 (pinned digest)
#   odm/upstream.diff        + git redirected to local mirrors during the build step
#   odm/upstream.diff        + PIP_CONSTRAINT = Python versions of the official 3.6.2 image
#   odm/source.patch         Ceres 2.0.0 tarball from the GitHub tag archive, pinned by sha256
#   colmap/p1-tri-max-extra-param.patch  (tag 4.2.1-cuda12.8-p1 only) exposes the existing
#                            GlobalMapper retriangulation max_extra_param as a CLI option, default unchanged
# All ODM git dependencies come from local mirrors (tools/mirror_deps.py), pinned to the
# commits recorded in odm/deps.lock.json.
#
# The eval image (GDAL/PDAL/PROJ) is built from eval/conda-lock.txt (eval/resolve.sh).
#
# Usage: ./build.sh [colmap|colmap-p1|colmap-multiarch|odm|eval|colmap-py|release-eval|all]
#
# Environment:
#   BASELINES_WORK          work directory for sources, mirrors, logs (default: <repo>/work, gitignored)
#   BASELINES_STRICT_BUILDER_ID=1   colmap-multiarch: fail (instead of warn) if the builder stage
#                           is not the original one (see images.lock.yaml, colmap_cuda128_sm708086)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${BASELINES_WORK:-$REPO/work}"
SRC="$WORK/src"
MIRRORS="$WORK/git-mirrors"
LOGS="$WORK/logs"
mkdir -p "$SRC" "$MIRRORS" "$LOGS"

ODM_TAG=v3.6.2
ODM_COMMIT=47f41f1f2d09f7c15dff33dd3c15ab29c8a97d45
COLMAP_TAG=4.2.1
COLMAP_COMMIT=bd1fcf654d2dd8fefa1466999c190a246f83f4b9

PYCOLMAP_WHEEL=pycolmap-4.2.1-cp312-cp312-manylinux_2_28_x86_64.whl
PYCOLMAP_SHA256=711cef7bd0d30326a5d75967043371c98667f24db305b8cd5cd19339d02a7073

checkout() {  # repo_url tag commit dir
    local url=$1 tag=$2 commit=$3 dir=$4
    if [ ! -d "$dir/.git" ]; then
        git clone -q --depth 1 --branch "$tag" "$url" "$dir"
    fi
    local head
    head="$(git -C "$dir" rev-parse HEAD)"
    [ "$head" = "$commit" ] || { echo "$dir: HEAD $head != expected $commit" >&2; exit 1; }
}

checkout_colmap_clean() {
    local dir="$SRC/colmap-4.2.1"
    checkout https://github.com/colmap/colmap.git "$COLMAP_TAG" "$COLMAP_COMMIT" "$dir"
    git -C "$dir" diff --quiet || { echo "$dir has local changes; expected a clean tag" >&2; exit 1; }
}

build_colmap() {
    local dir="$SRC/colmap-4.2.1"
    checkout_colmap_clean
    docker build --progress=plain -f "$REPO/colmap/Dockerfile-cuda12.8" --target runtime \
        --build-arg CUDA_ARCHITECTURES=86 \
        -t garrulus/colmap:4.2.1-cuda12.8 "$dir" 2>&1 | tee "$LOGS/build-colmap.log"
}

build_colmap_p1() {  # same tag, Dockerfile and arch + colmap/p1-tri-max-extra-param.patch, NEW tag
    local dir="$SRC/colmap-4.2.1" p1="$SRC/colmap-4.2.1-p1"
    checkout_colmap_clean
    rm -rf "$p1" && mkdir -p "$p1"
    git -C "$dir" archive "$COLMAP_COMMIT" | tar -x -C "$p1"   # tracked files of the tag
    patch -d "$p1" -p1 --no-backup-if-mismatch < "$REPO/colmap/p1-tri-max-extra-param.patch"
    docker build --progress=plain -f "$REPO/colmap/Dockerfile-cuda12.8" --target runtime \
        --build-arg CUDA_ARCHITECTURES=86 \
        -t garrulus/colmap:4.2.1-cuda12.8-p1 "$p1" 2>&1 | tee "$LOGS/build-colmap-p1.log"
}

# Image id of the builder stage of the original garrulus/colmap:4.2.1-cuda12.8 build.
COLMAP_BUILDER_SM86_ID=sha256:888b188c34af578820d456d6a9a932f1a23edb86c2302833282557baccc6044d

build_colmap_multiarch() {  # garrulus/colmap:4.2.1-cuda12.8 recompiled for CUDA 70;80;86, see the Dockerfile
    local dir="$SRC/colmap-4.2.1"
    checkout_colmap_clean
    # The original builder stage. Only a build cache that still holds the original build reproduces its image id;
    # a fresh machine rebuilds it from scratch (different id, binaries not byte-identical to the original).
    docker build --progress=plain -f "$REPO/colmap/Dockerfile-cuda12.8" --target builder \
        --build-arg CUDA_ARCHITECTURES=86 \
        -t garrulus/colmap-builder:4.2.1-cuda12.8-sm86 "$dir" 2>&1 | tee "$LOGS/build-colmap-builder-sm86.log"
    local id
    id="$(docker image inspect garrulus/colmap-builder:4.2.1-cuda12.8-sm86 --format '{{.Id}}')"
    if [ "$id" != "$COLMAP_BUILDER_SM86_ID" ]; then
        echo "builder $id != original $COLMAP_BUILDER_SM86_ID (no build cache of the original build)" >&2
        [ "${BASELINES_STRICT_BUILDER_ID:-0}" = 1 ] && exit 1
    fi
    docker build --progress=plain -f "$REPO/colmap/Dockerfile-cuda12.8-multiarch" --target runtime \
        -t garrulus/colmap:4.2.1-cuda12.8-sm708086 "$dir" 2>&1 | tee "$LOGS/build-colmap-multiarch.log"
}

mirror_odm_deps() {  # local git mirrors of every pinned ODM dependency (incl. submodules)
    python3 "$REPO/tools/mirror_deps.py" "$SRC/odm-3.6.2" --mirrors "$MIRRORS" \
        --pin "$REPO/odm/deps.lock.json" --lock "$WORK/deps.lock.json"
    diff "$REPO/odm/deps.lock.json" "$WORK/deps.lock.json" \
        || { echo "mirrored dependencies differ from odm/deps.lock.json" >&2; exit 1; }
    local hosts
    hosts="$(ls "$MIRRORS" | tr '\n' ' ')"
    # the Dockerfile redirects only these two hosts
    [ "$hosts" = "github.com gitlab.com " ] || { echo "unexpected mirror hosts: $hosts" >&2; exit 1; }
}

build_odm() {
    local dir="$SRC/odm-3.6.2"
    checkout https://github.com/OpenDroneMap/ODM.git "$ODM_TAG" "$ODM_COMMIT" "$dir"
    mirror_odm_deps
    # The working tree must be exactly tag + odm/source.patch.
    if git -C "$dir" diff --quiet; then
        git -C "$dir" apply "$REPO/odm/source.patch"
    fi
    diff <(git -C "$dir" diff) "$REPO/odm/source.patch" >/dev/null \
        || { echo "$dir differs from tag + source.patch" >&2; exit 1; }
    docker build --progress=plain -f "$REPO/odm/gpu-cuda12.8.Dockerfile" \
        --build-arg GIT_COMMIT="$ODM_COMMIT" \
        --build-arg IMAGE_VERSION=3.6.2-gpu-cuda12.8 \
        --build-arg BUILD_DATE="$(date -Is)" \
        --build-context gitmirrors="$MIRRORS" \
        --build-context odmextra="$REPO/odm" \
        -t garrulus/odm:3.6.2-gpu-cuda12.8 "$dir" 2>&1 | tee "$LOGS/build-odm.log"
}

build_eval() {
    docker build --progress=plain -t garrulus/eval:2026.11 "$REPO/eval" 2>&1 | tee "$LOGS/build-eval.log"
}

fetch_pycolmap_wheel() {  # PyPI wheel into colmap/colmap-py/ (gitignored); identity = sha256
    local dest="$REPO/colmap/colmap-py"
    if [ ! -f "$dest/$PYCOLMAP_WHEEL" ]; then
        python3 -m pip download --no-deps --only-binary=:all: --platform manylinux_2_28_x86_64 \
            --python-version 3.12 --implementation cp --abi cp312 -d "$dest" pycolmap==4.2.1
    fi
    echo "$PYCOLMAP_SHA256  $dest/$PYCOLMAP_WHEEL" | sha256sum -c -
}

build_colmap_py() {  # needs garrulus/eval
    fetch_pycolmap_wheel
    docker build --progress=plain -t garrulus/colmap-py:4.2.1 "$REPO/colmap/colmap-py" 2>&1 | tee "$LOGS/build-colmap-py.log"
}

build_release_eval() {
    docker build --progress=plain -t garrulus/release-eval:2026.11 "$REPO/release-eval" 2>&1 | tee "$LOGS/build-release-eval.log"
}

case "${1:-all}" in
    colmap) build_colmap ;;
    colmap-p1) build_colmap_p1 ;;
    colmap-multiarch) build_colmap_multiarch ;;
    odm) build_odm ;;
    eval) build_eval ;;
    colmap-py) build_colmap_py ;;
    release-eval) build_release_eval ;;
    all) build_colmap; build_odm; build_eval; build_colmap_py ;;
    *) echo "usage: $0 [colmap|colmap-p1|colmap-multiarch|odm|eval|colmap-py|release-eval|all]" >&2; exit 2 ;;
esac
