# Build image of the blood runtime (ghcr.io/brf-tech/runr/exec-blood:<version>): the Blood compiler
# and what it links with (Clang, LLD, musl). runr-build compiles a function into one static program;
# the function's own image is Alpine with that program (runtime.yaml, build.runImage).
#
#   ./ci.sh blood          every version of runtime.yaml, smoke-tested without a network
#
# A new version: its archives' checksums in `checksums`, its entry in runtime.yaml, this default.
ARG BLOOD_VERSION=0.0.22

FROM ghcr.io/brf-tech/runr/reqs/curl:latest AS blood
ARG BLOOD_VERSION
ARG TARGETARCH
COPY checksums /tmp/checksums
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) arch=x86_64 ;; \
      arm64) arch=arm64 ;; \
      *) echo "unsupported architecture ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    sum="$(awk -v v="$BLOOD_VERSION" -v a="$arch" '$1 == v && $2 == a { print $3 }' /tmp/checksums)"; \
    [ -n "$sum" ] || { echo "no checksum of Blood ${BLOOD_VERSION} for ${arch} in checksums" >&2; exit 1; }; \
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 --connect-timeout 30 -o /tmp/blood.tar.gz \
      "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/blood-${BLOOD_VERSION}-linux-${arch}.tar.gz"; \
    echo "${sum}  /tmp/blood.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/blood; \
    tar -xzf /tmp/blood.tar.gz -C /tmp/blood; \
    rm /tmp/blood.tar.gz

FROM ghcr.io/brf-tech/runr/reqs/debian:trixie-slim
ARG BLOOD_VERSION
RUN apt-get update \
    && apt-get install -y --no-install-recommends clang lld musl-dev \
    && rm -rf /var/lib/apt/lists/*

# The compiler finds its standard library (std-store) next to itself
COPY --from=blood /tmp/blood /opt/blood
COPY --chmod=0755 runr-build runr-start /opt/runr/bin/
COPY runr.blood /opt/runr/blood/

# Builds never leave the machine: no packages, no other toolchain. Programs run on every x86-64 CPU
# (the default needs one of 2013 or later).
ENV PATH=/opt/runr/bin:/opt/blood:${PATH} \
    HOME=/home/runr \
    BLOOD_VERSION=${BLOOD_VERSION} \
    BLOOD_OFFLINE=1 \
    BLOOD_TOOLCHAIN_AUTO=0 \
    BLOOD_CPU=generic

# Functions build as runr (10001), not root. /build is the function build's working directory (RunR
# copies the code to /build/code, the output goes to /build/out)
RUN echo 'runr:x:10001:' >> /etc/group \
    && echo 'runr:x:10001:10001:RunR function:/home/runr:/usr/sbin/nologin' >> /etc/passwd \
    && mkdir -p /home/runr /build/code /build/out /app/code \
    && chown -R 10001:10001 /home/runr /build
USER 10001:10001

# The compiled standard library in the compiler's cache (80 MB): without it every function build
# makes it first (46 s on one CPU instead of 5)
RUN mkdir /tmp/warm \
    && printf 'namespace app\npub fn handler(event: std.json.Value, context: runr.Context) -> str { "warm" }\n' > /tmp/warm/main.blood \
    && runr-build /tmp/warm /tmp/warm/out \
    && [ "$(RUNR_MODE=schedule /tmp/warm/out/handler)" = warm ] \
    && rm -r /tmp/warm

WORKDIR /app

ENV RUNR_MODE=http

EXPOSE 8080

ENTRYPOINT ["/opt/runr/bin/runr-start"]
