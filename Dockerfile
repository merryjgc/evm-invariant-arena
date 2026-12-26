# Reproducible offline sandbox image for `evm-invariant-arena` (`v0.4.2`).
# Multi-arch (linux/amd64 & linux/arm64): bundles pinned Foundry stable (`forge`, `solc 0.8.24`
# pre-cached & world-readable) plus Python 3.12 (Debian Trixie, glibc 2.41) + Halmos 0.2.6 + Z3 5.5.0.0
# so isolated grading runs 100% offline (`network.allow = []`, zero egress) with fast Z3 5.x solving.
# Built & published via `.github/workflows/publish-arena-image.yml` to GHCR (`ghcr.io/<handle>/evm-invariant-arena:0.4.2`).

FROM ghcr.io/foundry-rs/foundry:stable AS foundry

FROM python:3.12-slim-trixie

ENV DEBIAN_FRONTEND=noninteractive \
    NO_COLOR=1 \
    TERM=dumb \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/halmos-venv/bin:/usr/local/bin:/root/.local/bin:${PATH}"

COPY --from=foundry /usr/local/bin/forge /usr/local/bin/forge
COPY --from=foundry /usr/local/bin/cast /usr/local/bin/cast
COPY --from=foundry /usr/local/bin/anvil /usr/local/bin/anvil

# Install Halmos 0.2.6 inside a dedicated venv (/opt/halmos-venv) because halmos.config.find_z3_path()
# resolves the `z3` binary strictly relative to a virtual environment (sys.prefix != sys.base_prefix).
# Debian Trixie (glibc 2.41) unlocks fast prebuilt Z3 5.5.0.0 wheels on both linux/amd64 and linux/arm64.
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends ca-certificates git libudev1 \
    && rm -rf /var/lib/apt/lists/* \
    && python3 -m venv /opt/halmos-venv \
    && /opt/halmos-venv/bin/pip install --no-cache-dir \
        "sortedcontainers>=2.4.0" \
        "toml>=0.10.2" \
        "eth_hash[pysha3]>=0.7.0" \
        "xxhash>=3.5.0" \
        "psutil>=6.1.0" \
        "rich>=13.9.4,<14.0.0" \
        "z3-solver==5.5.0.0" \
    && /opt/halmos-venv/bin/pip install --no-cache-dir --no-deps "halmos==0.2.6" \
    && if [ ! -x /opt/halmos-venv/bin/z3 ]; then \
         Z3_BIN="$(find /opt/halmos-venv -type f -name z3 | head -n 1)"; \
         test -n "${Z3_BIN}" && chmod +x "${Z3_BIN}" && ln -sfn "${Z3_BIN}" /opt/halmos-venv/bin/z3; \
       fi \
    && /opt/halmos-venv/bin/python -c "from halmos.config import find_z3_path; p = find_z3_path(); print('HALMOS_Z3_PATH=', p); assert p is not None and p.is_file()" \
    && /opt/halmos-venv/bin/z3 --version \
    && chmod -R a+rX /opt/halmos-venv

# Pre-warm solc 0.8.24 compiler cache inside the image under XDG_DATA_HOME=/opt (`/opt/svm`)
# and prove live Z3 counterexample solving in Halmos on BOTH linux/amd64 and linux/arm64.
ENV XDG_DATA_HOME=/opt
RUN mkdir -p /tmp/warmup/src /tmp/warmup/test /opt/svm \
    && printf '[profile.default]\nsrc = "src"\nsolc_version = "0.8.24"\nevm_version = "paris"\nast = true\nbuild_info = true\n' > /tmp/warmup/foundry.toml \
    && printf '// SPDX-License-Identifier: MIT\npragma solidity 0.8.24;\ncontract Warmup { function check_z3_alive(uint256 x) public pure { assert(x != 42); } }\n' > /tmp/warmup/test/Warmup.t.sol \
    && cd /tmp/warmup && forge build \
    && (halmos --no-status --contract Warmup --solver-timeout-assertion 15000 2>&1 | tee /tmp/halmos_warmup.log || true) \
    && sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' /tmp/halmos_warmup.log | grep -q '^\[FAIL\] check_z3_alive(' \
    && ! grep -q 'Traceback (most recent call last):' /tmp/halmos_warmup.log \
    && cd / && rm -rf /tmp/warmup /tmp/halmos_warmup.log \
    && if [ -d /root/.svm ] && [ ! -L /root/.svm ]; then cp -a /root/.svm/. /opt/svm/ && rm -rf /root/.svm; fi \
    && ln -sfn /opt/svm /root/.svm \
    && test -x /opt/svm/0.8.24/solc-0.8.24 \
    && chmod -R a+rX /opt/svm \
    && forge --version && halmos --version

ENV FOUNDRY_OFFLINE=true

WORKDIR /app
RUN mkdir -p /app/output /tests && chmod -R a+rwx /app /tests
