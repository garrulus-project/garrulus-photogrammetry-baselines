# garrulus/eval + pycolmap 4.2.1 (hash-pinned wheel; numpy etc. from the eval conda lock, so --no-deps).
# Used for GCP-constrained bundle adjustment of COLMAP/GLOMAP models. The wheel is fetched by `./build.sh colmap-py`.
FROM garrulus/eval:2026.11
COPY --chown=$MAMBA_USER:$MAMBA_USER pip-requirements.txt pycolmap-4.2.1-cp312-cp312-manylinux_2_28_x86_64.whl /tmp/spec/
RUN cd /tmp/spec && micromamba run -n base python -m pip install --no-deps --no-cache-dir --no-index --require-hashes \
        -r pip-requirements.txt --find-links /tmp/spec && rm -r /tmp/spec && \
    micromamba run -n base python -c "import pycolmap; assert pycolmap.__version__ == '4.2.1'"
