# garrulus-photogrammetry-baselines

Source patches and Docker build files for the pinned photogrammetry engine images used in the Garrulus
photogrammetry benchmark:

| Image | What | Built from |
|---|---|---|
| `garrulus/odm:3.6.2-gpu-cuda12.8` | OpenDroneMap ODM 3.6.2, GPU build, on the `nvidia/cuda:12.8.1` base | ODM tag `v3.6.2` @ `47f41f1f2d09f7c15dff33dd3c15ab29c8a97d45` + `odm/` |
| `garrulus/colmap:4.2.1-cuda12.8` | COLMAP 4.2.1 (incl. the GLOMAP global SfM as `colmap global_mapper`), CUDA architecture 86 | COLMAP tag `4.2.1` @ `bd1fcf654d2dd8fefa1466999c190a246f83f4b9` + `colmap/` |
| `garrulus/colmap:4.2.1-cuda12.8-p1` | as above + `colmap/p1-tri-max-extra-param.patch` | same tag + patch |
| `garrulus/colmap:4.2.1-cuda12.8-sm708086` | as `garrulus/colmap:4.2.1-cuda12.8`, recompiled for CUDA architectures 70;80;86 | same tag |
| `garrulus/eval:2026.11` | evaluation / geodesy image: GDAL, PDAL, PROJ (+ GCG2016 grid), pyproj, rasterio, py4dgeo | `eval/` (explicit conda lock + hash-pinned wheel) |
| `garrulus/colmap-py:4.2.1` | `garrulus/eval` + pycolmap 4.2.1 (PyPI wheel, sha256-pinned) | `colmap/colmap-py/` |
| `garrulus/release-eval:2026.11` | Python runtime for the benchmark release evaluator (code mounted at run time) | `release-eval/` (explicit conda lock) |

`images.lock.yaml` records, per image, the image id and manifest digest of the images used for the benchmark runs,
the upstream tag and commit, the base image digests and the deviations from upstream. The benchmark release
repository pins this repository by tag `baselines-v1.0` and its commit.

## Why the patches exist

| File | Change |
|---|---|
| `odm/upstream.diff` (diff of ODM's `gpu.Dockerfile` -> `odm/gpu-cuda12.8.Dockerfile`) | Both `FROM` lines use `nvidia/cuda` 12.8.1 (devel/runtime, ubuntu24.04, pinned by digest) instead of 12.9.1, so the image runs on drivers that support at most CUDA 12.8. The build step redirects `https://github.com/` and `https://gitlab.com/` to local git mirrors bind-mounted for that step only, and sets `PIP_CONSTRAINT=odm/pip-constraints.txt`. |
| `odm/source.patch` (ODM `SuperBuild/cmake/External-Ceres.cmake`) | Ceres 2.0.0 is downloaded from the GitHub tag archive `ceres-solver/ceres-solver/archive/refs/tags/2.0.0.tar.gz`, pinned by `URL_HASH SHA256=2ab0348e...`, instead of `http://ceres-solver.org/ceres-solver-2.0.0.tar.gz`, because that host did not resolve. ODM's own `ceres.patch` is still applied. |
| `odm/pip-constraints.txt` | Pins the Python packages that ODM leaves unpinned to the versions in the official `opendronemap/odm:3.6.2-gpu` image (otherwise e.g. python-dateutil 4.0.0 without `six` is resolved, which `opendm/photo.py` imports). Packages ODM pins itself are left out. |
| `odm/deps.lock.json` + `tools/mirror_deps.py` | Every git dependency of the ODM SuperBuild (incl. submodules and the dependencies' own nested fetches) with the commit it was built from. Several are referenced upstream by branch or tag name rather than commit; the mirrors freeze those at the recorded commits. |
| `colmap/upstream.diff` (diff of COLMAP's `docker/Dockerfile` -> `colmap/Dockerfile-cuda12.8`) | Both `FROM` lines use `nvidia/cuda` 12.8.1 (devel/runtime, ubuntu24.04, pinned by digest) instead of `${NVIDIA_CUDA_VERSION}` = 12.9.1. Nothing else. The build passes `CUDA_ARCHITECTURES=86`. |
| `colmap/p1-tri-max-extra-param.patch` (COLMAP `src/colmap/controllers/option_manager.cc`) | Registers the CLI/ini option `GlobalMapper.tri_max_extra_param`, bound to the existing `global_mapper->mapper.retriangulation.max_extra_param`. Two added lines; the default stays unchanged (1). Only `colmap global_mapper --help` changes, by that one line (compare `evidence/colmap-4.2.1_global_mapper.txt` and `evidence/colmap-4.2.1-p1_global_mapper.txt`). |
| `colmap/Dockerfile-cuda12.8-multiarch` | Starts from the builder stage of `Dockerfile-cuda12.8` (`CUDA_ARCHITECTURES=86`) and rebuilds in a new build directory with `CMAKE_CUDA_ARCHITECTURES=70;80;86`, same other CMake options; the runtime stage is unchanged. |

## Build

Requirements: git, Docker with BuildKit (`docker build --build-context`, `RUN --mount`), Python 3 (for
`tools/mirror_deps.py` and `pip download`), network access to GitHub/GitLab, Docker Hub, the Ubuntu archive,
conda-forge and PyPI.

```sh
git clone <this repository> && cd garrulus-photogrammetry-baselines
git checkout baselines-v1.0
./build.sh colmap            # garrulus/colmap:4.2.1-cuda12.8
./build.sh colmap-p1         # garrulus/colmap:4.2.1-cuda12.8-p1
./build.sh colmap-multiarch  # garrulus/colmap:4.2.1-cuda12.8-sm708086 (also tags garrulus/colmap-builder:4.2.1-cuda12.8-sm86)
./build.sh odm               # garrulus/odm:3.6.2-gpu-cuda12.8
./build.sh eval              # garrulus/eval:2026.11
./build.sh colmap-py         # garrulus/colmap-py:4.2.1 (needs garrulus/eval)
./build.sh release-eval      # garrulus/release-eval:2026.11
./build.sh                   # = all: colmap, odm, eval, colmap-py
```

`build.sh` clones the upstream tags into `work/src/` (override with `BASELINES_WORK`), checks that `HEAD` is the
expected commit and that the COLMAP tree is clean, and writes build logs to `work/logs/`. For ODM it

1. mirrors all git dependencies into `work/git-mirrors/` with `tools/mirror_deps.py --pin odm/deps.lock.json`,
   which moves each branch/tag named in the lock to the recorded commit (and fails if a commit is no longer
   available upstream), regenerates the lock and requires it to equal `odm/deps.lock.json`;
2. applies `odm/source.patch` and requires the working tree to equal tag + patch;
3. builds with the mirrors and `odm/` as extra build contexts. The image's build step also runs ODM's `test.sh`.

For `colmap-py` it downloads the pycolmap 4.2.1 wheel from PyPI into `colmap/colmap-py/` and checks its sha256;
the Dockerfile installs it with `--require-hashes`.

For `colmap-multiarch`, the builder stage reproduces the original builder image id
(`sha256:888b188c34af...`) only from a build cache that still holds the original build. Elsewhere `build.sh` warns and
continues; `BASELINES_STRICT_BUILDER_ID=1` makes it fail instead.

To update a lock deliberately: `eval/resolve.sh`, `release-eval/resolve.sh` (conda), or
`tools/mirror_deps.py <odm-src> --mirrors <dir> --lock odm/deps.lock.json` without `--pin` (current upstream heads).

## Verify

A rebuild is not expected to reproduce the recorded image ids bit for bit: the ODM build sets the
`org.opencontainers.image.created` label from the build time, and the apt packages in the Dockerfiles are not
version-pinned. The ids in `images.lock.yaml` identify the images the benchmark used.

```sh
# image id of a local (built, pulled or `docker load`ed) image; compare with image_id in images.lock.yaml
docker image inspect --format '{{.Id}}' garrulus/odm:3.6.2-gpu-cuda12.8

# a `docker save` archive; compare with archive_sha256
sha256sum garrulus_odm_3.6.2-gpu-cuda12.8.tar

# base images are referenced by digest in the Dockerfiles; resolve them explicitly with
docker pull nvidia/cuda:12.8.1-devel-ubuntu24.04@sha256:520292dbb4f755fd360766059e62956e9379485d9e073bbd2f6e3c20c270ed66

# upstream sources: build.sh refuses a checkout whose HEAD is not the pinned commit
git -C work/src/odm-3.6.2 rev-parse HEAD      # 47f41f1f2d09f7c15dff33dd3c15ab29c8a97d45
git -C work/src/colmap-4.2.1 rev-parse HEAD   # bd1fcf654d2dd8fefa1466999c190a246f83f4b9

# the GCG2016 grid of the eval image (also checked during the build)
(cd eval/grids && sha256sum -c SHA256SUMS)
```

Functional checks: compare `colmap <command> --help` / `run.sh --help` output of a built image with `evidence/`
(the `colmap-4.2.1_*` files are from the official `colmap/colmap` image, the `colmap-4.2.1-p1_*` files from
`garrulus/colmap:4.2.1-cuda12.8-p1`), and `pip freeze --all` inside the ODM image with
`evidence/odm-3.6.2-cuda12.8-ours-pip-freeze.txt` (it differs from the official image's freeze only in `pip`).
In the `colmap-*` files the glog timestamp prefix of the log lines is replaced by `I<time>`; everything else is
verbatim.

## Layout and licences

```
build.sh, images.lock.yaml    EUPL-1.2
odm/                          AGPL-3.0-only (ODM-derived)
colmap/, colmap/colmap-py/    BSD-3-Clause (COLMAP-derived)
eval/, release-eval/          EUPL-1.2 (eval/grids: CC-BY-4.0, BKG)
tools/                        EUPL-1.2
evidence/                     tool output for reference
```

See [LICENSES.md](LICENSES.md).
