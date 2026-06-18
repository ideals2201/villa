# syntax=docker/dockerfile:1.7

# ---- Build toolchain --------------------------------------------------------
# Published to ghcr as the CI builder image (deps layer caches independently
# of the source tree). Build deps live in scripts/install_build_deps.sh — the
# single source of truth shared with scripts/ec2_setup.sh.
FROM ubuntu:26.04 AS build-deps
ARG DEBIAN_FRONTEND=noninteractive

# Link the published ghcr image to the repo so repo admins manage it
# (vs. needing org-owner access to package settings).
LABEL org.opencontainers.image.source="https://github.com/ScrollPrize/villa"
LABEL org.opencontainers.image.description="volume-cartographer CI builder (Ubuntu 26.04 resolute)"
LABEL org.opencontainers.image.licenses="GPL-3.0"

# The BuildKit cache mount keeps apt layer caching across builds.
COPY scripts/install_build_deps.sh /tmp/install_build_deps.sh
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    bash /tmp/install_build_deps.sh \
 && rm -f /tmp/install_build_deps.sh

# ---- Compile + install ------------------------------------------------------
FROM build-deps AS build
COPY . /src
WORKDIR /src
RUN cmake --preset ci-release-gcc \
 && cmake --build --preset ci-release-gcc \
 # Lay the tree out as /usr/local/{bin,lib}. The apps resolve their internal
 # shared libs via the install RPATH ($ORIGIN/../lib, set in CMakeLists.txt).
 && cmake --install build/ci-release-gcc --prefix /usr/local --component vc_runtime \
 # Derive the runtime apt package list from the binaries we just installed,
 # for the slim runtime stage below (see scripts/collect_runtime_deps.sh).
 && bash scripts/collect_runtime_deps.sh > /runtime-packages.txt

# ---- Runtime image ----------------------------------------------------------
# Slim final image: the VC3D install tree over a clean Ubuntu base with only
# the runtime shared libraries the binaries actually link against. No
# compilers, headers, build tooling, or source tree.
FROM ubuntu:26.04 AS runtime
ARG DEBIAN_FRONTEND=noninteractive

LABEL org.opencontainers.image.source="https://github.com/ScrollPrize/villa"
LABEL org.opencontainers.image.description="volume-cartographer runtime (Ubuntu 26.04 resolute)"
LABEL org.opencontainers.image.licenses="GPL-3.0"

# Runtime shared libraries. The bulk of the list is computed at build time
# from the installed binaries so it can never drift from the build deps; the
# curated extras cover what ldd can't see — ca-certificates + jq for the
# S3 entrypoint (the aws CLI is copied in below, bundled with its own python).
COPY --from=build /runtime-packages.txt /tmp/runtime-packages.txt
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update -y \
 && apt-get install -y --no-install-recommends \
      ca-certificates jq \
      $(cat /tmp/runtime-packages.txt) \
 && rm -f /tmp/runtime-packages.txt

# VC3D install tree: executables (incl. the aws CLI symlink) + the internal
# vc_* shared libs they resolve via the $ORIGIN/../lib RPATH baked at build
# time, plus the self-contained aws CLI v2 install (its own bundled python).
COPY --from=build /usr/local/bin     /usr/local/bin
COPY --from=build /usr/local/lib     /usr/local/lib
COPY --from=build /usr/local/aws-cli /usr/local/aws-cli
# Drop the build-only flang compiler symlink that install_build_deps.sh leaves
# in /usr/local/bin — it dangles here (its /usr/bin/flang-21 target is gone).
RUN rm -f /usr/local/bin/flang

RUN install -m 0755 /dev/stdin /usr/local/bin/vc3d <<'BASH'
#!/usr/bin/env bash
set -euo pipefail
exec env OMP_NUM_THREADS=8 OMP_WAIT_POLICY=PASSIVE OMP_NESTED=FALSE nice ionice VC3D "$@"
BASH

COPY docker_s3_entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENV WANDB_ENTITY="vesuvius-challenge"
