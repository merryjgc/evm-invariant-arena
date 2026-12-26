# Reproducible offline sandbox image for `evm-invariant-arena` (`v0.4.2`).
# Multi-arch (linux/amd64 & linux/arm64): bundles pinned Foundry stable (`forge`, `solc 0.8.24`
# pre-cached & world-readable) plus Python 3.11 (Debian Bookworm) + Halmos 0.2.6 + Z3 4.15.4.0
# so isolated grading runs 100% offline (`network.allow = []`, zero egress).
# Built & published via `.github/workflows/publish-arena-image.yml` to GHCR (`ghcr.io/<handle>/evm-invariant-arena:0.4.2`).

FROM ghcr.io/foundry-rs/foundry:stable AS foundry

FROM python:3.11-slim-bookworm

ENV DEBIAN_FRONTEND=noninteractive \
    NO_COLOR=1 \
    TERM=dumb \
    PYTHONUNBUFFERED=1 \
    PATH="/usr/local/bin:/root/.local/bin:${PATH}"

COPY --from=foundry /usr/local/bin/forge /usr/local/bin/forge
COPY --from=foundry /usr/local/bin/cast /usr/local/bin/cast
COPY --from=foundry /usr/local/bin/anvil /usr/local/bin/anvil

# Install Halmos 0.2.6 runtime dependencies explicitly with glibc-2.36-compatible z3-solver 4.15.4.0
# and rich <14 before installing halmos --no-deps (avoids pip ResolutionImpossible on z3-solver==4.12.6.0).
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends ca-certificates git libudev1 \
    && rm -rf /var/lib/apt/lists/* \
    && pip install --no-cache-dir \
        "sortedcontainers>=2.4.0" \
        "toml>=0.10.2" \
        "eth_hash[pysha3]>=0.7.0" \
        "xxhash>=3.5.0" \
        "psutil>=6.1.0" \
        "rich>=13.9.4,<14.0.0" \
        "z3-solver==4.15.4.0" \
    && pip install --no-cache-dir --no-deps "halmos==0.2.6"

# Pre-warm solc 0.8.24 compiler cache inside the image under XDG_DATA_HOME=/opt (`/opt/svm`)
# so svm-rs resolves the cached binary offline under BOTH root and any non-root agent_user.
ENV XDG_DATA_HOME=/opt
RUN mkdir -p /tmp/warmup/src /opt/svm \
    && printf '[profile.default]\nsrc = "src"\nsolc_version = "0.8.24"\nevm_version = "paris"\n' > /tmp/warmup/foundry.toml \
    && printf '// SPDX-License-Identifier: MIT\npragma solidity 0.8.24;\ncontract Warmup { uint256 public x = 1; }\n' > /tmp/warmup/src/Warmup.sol \
    && cd /tmp/warmup && forge build && cd / && rm -rf /tmp/warmup \
    && if [ -d /root/.svm ] && [ ! -L /root/.svm ]; then cp -a /root/.svm/. /opt/svm/ && rm -rf /root/.svm; fi \
    && ln -sfn /opt/svm /root/.svm \
    && test -x /opt/svm/0.8.24/solc-0.8.24 \
    && chmod -R a+rX /opt/svm \
    && forge --version && halmos --version

ENV FOUNDRY_OFFLINE=true

WORKDIR /app
RUN mkdir -p /app/output /tests && chmod -R a+rwx /app /tests
