FROM nvidia/cuda:12.8.1-devel-ubuntu24.04@sha256:520292dbb4f755fd360766059e62956e9379485d9e073bbd2f6e3c20c270ed66 AS builder

# Env variables
ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONPATH="$PYTHONPATH:/code/SuperBuild/install/local/lib/python3.12/dist-packages:/code/SuperBuild/install/lib/python3.12/dist-packages:/code/SuperBuild/install/bin/opensfm" \
    LD_LIBRARY_PATH="$LD_LIBRARY_PATH:/code/SuperBuild/install/lib"

# Prepare directories
WORKDIR /code

# Copy everything
COPY . ./

# Run the build
# git is redirected to local mirrors of all pinned dependencies (tools/mirror_deps.py,
# odm/deps.lock.json). The mirrors are bind-mounted for this step only and do not
# end up in the image. git is not installed yet, so the config file is written directly.
# PIP_CONSTRAINT pins every Python package to the version in the official 3.6.2 image
# (odm/pip-constraints.txt); unpinned transitive deps otherwise resolve to newer
# releases (e.g. python-dateutil 4.0.0 without six, which opendm/photo.py imports).
RUN --mount=type=bind,from=gitmirrors,target=/gitmirrors \
    --mount=type=bind,from=odmextra,target=/odmextra \
    export PIP_CONSTRAINT=/odmextra/pip-constraints.txt && \
    printf '[url "file:///gitmirrors/github.com/"]\n\tinsteadOf = https://github.com/\n[url "file:///gitmirrors/gitlab.com/"]\n\tinsteadOf = https://gitlab.com/\n[protocol "file"]\n\tallow = always\n[safe]\n\tdirectory = *\n' > /root/.gitconfig && \
    PORTABLE_INSTALL=YES GPU_INSTALL=YES bash configure.sh install && \
    rm /root/.gitconfig

# Run the tests
ENV PATH="/code/venv/bin:$PATH"
RUN bash test.sh

# Clean Superbuild
RUN bash configure.sh clean

### END Builder

### Use a second image for the final asset to reduce the number and
# size of the layers.
FROM nvidia/cuda:12.8.1-runtime-ubuntu24.04@sha256:ebef3c171eeef0298e4eb2e4be843105edf3b8b0ac45e0b43acee358e8046867

ARG GIT_COMMIT=unknown
ARG BUILD_DATE=unknown
ARG IMAGE_VERSION=unknown
LABEL org.opencontainers.image.revision="$GIT_COMMIT" \
      org.opencontainers.image.source="https://github.com/OpenDroneMap/ODM" \
      org.opencontainers.image.version="$IMAGE_VERSION" \
      org.opencontainers.image.created="$BUILD_DATE" \
      org.opencontainers.image.title="OpenDroneMap" \
      org.opencontainers.image.description="Command line toolkit for processing aerial drone imagery" \
      org.opencontainers.image.url="https://www.opendronemap.org" \
      org.opencontainers.image.documentation="https://docs.opendronemap.org" \
      org.opencontainers.image.licenses="AGPL-3.0-only" \
      org.opencontainers.image.vendor="OpenDroneMap"

# Env variables
ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONPATH="$PYTHONPATH:/code/SuperBuild/install/local/lib/python3.12/dist-packages:/code/SuperBuild/install/lib/python3.12/dist-packages:/code/SuperBuild/install/bin/opensfm" \
    LD_LIBRARY_PATH="$LD_LIBRARY_PATH:/code/SuperBuild/install/lib" \
    PDAL_DRIVER_PATH="/code/SuperBuild/install/bin"

WORKDIR /code

# Copy everything we built from the builder
COPY --from=builder /code /code

ENV PATH="/code/venv/bin:$PATH"

RUN apt-get update -y \
 && apt-get install -y ffmpeg libtbbmalloc2
# Install shared libraries that we depend on via APT, but *not*
# the -dev packages to save space!
# Also run a smoke test on ODM and OpenSfM
RUN bash configure.sh installruntimedepsonly \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* \
  && bash run.sh --help \
  && bash -c "eval $(python3 /code/opendm/context.py) && python3 -c 'from opensfm import io, pymap'"

# Entry point
ENTRYPOINT ["python3", "/code/run.py"]
