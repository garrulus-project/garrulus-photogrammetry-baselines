# Licences

This repository contains files under different licences. Each folder's licence applies to every file in it
unless a row below says otherwise.

| Path | Licence | Licence text | Why |
|---|---|---|---|
| `odm/` | AGPL-3.0-only | [`odm/LICENSE`](odm/LICENSE) | Patches and build files derived from OpenDroneMap ODM 3.6.2, which is AGPL-3.0 (the image label `org.opencontainers.image.licenses="AGPL-3.0-only"` in ODM's own `gpu.Dockerfile`, kept in `odm/gpu-cuda12.8.Dockerfile`). |
| `colmap/` (incl. `colmap/colmap-py/`) | BSD-3-Clause | [`colmap/LICENSE`](colmap/LICENSE) | Dockerfiles and patches derived from COLMAP 4.2.1 (BSD-3-Clause). Upstream-derived content: copyright ETH Zurich and UNC Chapel Hill; changes by the Garrulus project contributors under the same licence. |
| `eval/`, `release-eval/`, `tools/`, `evidence/`, `build.sh`, `images.lock.yaml`, `README.md`, `LICENSES.md`, `.gitignore` | EUPL-1.2 | [`LICENSE`](LICENSE) | Files written by the Garrulus project that are not derived from ODM or COLMAP. |
| `eval/grids/de_bkg_gcg2016.tif`, `eval/grids/de_bkg_README.txt` | CC-BY-4.0 | see `eval/grids/de_bkg_README.txt` | GCG2016 quasigeoid grid, (c) Bundesamt für Kartographie und Geodäsie (BKG), as distributed by the PROJ data CDN; included unchanged. |
| `evidence/*.txt` | (tool output) | n/a | `--help` / `pip freeze` output (glog timestamps replaced by `I<time>`) of the ODM and COLMAP images; included for reference, no additional licence is claimed. |

Notes:

- `odm/deps.lock.json` and `odm/pip-constraints.txt` live in `odm/` because the ODM build reads them from there
  (`--build-context odmextra=odm`); they list dependency URLs, commits and versions.
- The images built from these files contain third-party software under its own licences (ODM, COLMAP, the NVIDIA CUDA
  base images, Ubuntu and conda-forge packages, PyPI wheels). This repository does not redistribute those images.
