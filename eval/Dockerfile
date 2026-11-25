# Evaluation / geodesy image: GDAL, PDAL, PROJ (+ GCG2016 quasigeoid), pyproj, rasterio, py4dgeo.
# Built only from the explicit lock (eval/conda-lock.txt, URL + md5 per package) and
# hash-pinned PyPI wheels; the base image is pinned by digest. Build: ./build.sh eval
FROM mambaorg/micromamba@sha256:c3897a06f87c1c13f038188b3665a8c4162da62eac5109ae6a939d1e290dcefa

COPY --chown=$MAMBA_USER:$MAMBA_USER conda-lock.txt pip-requirements.txt /tmp/spec/
RUN micromamba install -y -n base -f /tmp/spec/conda-lock.txt && \
    micromamba run -n base python -m pip install --no-deps --no-cache-dir --require-hashes \
        -r /tmp/spec/pip-requirements.txt && \
    micromamba clean -a -y

# GCG2016 (BKG, CC-BY 4.0) from the PROJ CDN, vendored in eval/grids with its sha256.
# It goes into share/proj because conda's proj4-activate.sh resets PROJ_DATA to that directory.
COPY --chown=$MAMBA_USER:$MAMBA_USER grids/ /tmp/grids/
RUN cd /tmp/grids && sha256sum -c SHA256SUMS && \
    cp de_bkg_gcg2016.tif de_bkg_README.txt /opt/conda/share/proj/ && rm -r /tmp/grids
# proj4-activate.sh also sets PROJ_NETWORK=ON (no proj-data package). Activation scripts run in
# name order, so this one runs last: no network grid fetching; a missing grid must fail.
RUN printf 'export PROJ_NETWORK=OFF\n' > /opt/conda/etc/conda/activate.d/zz-garrulus-proj-network.sh
ENV PROJ_NETWORK=OFF \
    MPLBACKEND=Agg
