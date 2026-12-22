ARG VERSION=22

# OpenTelemetry auto-instrumentation, copied to /app/otel below. npm runs on the build host's
# platform, never emulated: under QEMU npm of the linux/arm64 image died now and then with
# "uncaught target signal 4 (Illegal instruction)". The packages are JavaScript only, the same
# tree on every platform; the step fails when one brings a native binary, or when register.js, which
# loads the instrumentation wherever the package keeps its entry point, does not load.
# npm's logs and Node's compile cache (/tmp/node-compile-cache) stay in this stage: they differ in
# every build, and the build is reproducible (the same sources and base give the same image:
# lib/patch.sh). OTEL=0 builds without the packages.
FROM --platform=$BUILDPLATFORM ghcr.io/brf-tech/runr/reqs/node:${VERSION}-slim AS otel
ARG OTEL=1
RUN mkdir -p /app/otel && cd /app/otel \
    && if [ "$OTEL" = "1" ]; then \
      npm init -y >/dev/null \
      && npm install --omit=dev --no-audit --no-fund @opentelemetry/api @opentelemetry/auto-instrumentations-node \
      && native="$(find . -type f \( -name '*.node' -o -name '*.so' -o -name '*.so.*' \))" \
      && { [ -z "$native" ] || { echo "native binaries, not for every platform: ${native}" >&2; exit 1; }; } \
      && echo "require('@opentelemetry/auto-instrumentations-node/register');" > register.js \
      && OTEL_SDK_DISABLED=true node --require ./register.js -e 0; \
    fi

FROM ghcr.io/brf-tech/runr/reqs/node:${VERSION}-slim

WORKDIR /app

# Loaded only when RunR switches tracing on for a project (RUNR_OTEL_AUTO=1 → entrypoint.sh adds
# it to NODE_OPTIONS; OTEL_NODE_ENABLED_INSTRUMENTATIONS limits it to the instrumentations RunR
# selects).
COPY --from=otel /app/otel ./otel

COPY server.js runner.js entrypoint.sh ./
RUN chmod +x entrypoint.sh

RUN mkdir -p /app/code

ENV RUNR_MODE=http
ENV RUNR_HANDLER=handler
ENV RUNR_FILENAME=main.js

EXPOSE 8080

ENTRYPOINT ["./entrypoint.sh"]
