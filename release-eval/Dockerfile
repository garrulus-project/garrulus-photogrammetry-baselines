# Runtime for the benchmark release evaluator (code mounted read-only at a pinned commit, not baked in).
FROM mambaorg/micromamba@sha256:c3897a06f87c1c13f038188b3665a8c4162da62eac5109ae6a939d1e290dcefa
COPY --chown=$MAMBA_USER:$MAMBA_USER conda-lock.txt /tmp/spec/
RUN micromamba install -y -n base -f /tmp/spec/conda-lock.txt && micromamba clean -a -y
RUN printf 'export PROJ_NETWORK=OFF\n' > /opt/conda/etc/conda/activate.d/zz-garrulus-proj-network.sh
ENV PROJ_NETWORK=OFF
