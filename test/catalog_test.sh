#!/usr/bin/env bash
# Tests the built-in runtimes of RunR's catalog (runtimes/<id>/): every directory has its manifest
# (runtime.yaml, id = the directory) and a Dockerfile, every "@file" its build.files reference is
# next to it (the API inlines them when it bundles the catalog), the manifest names the image this
# repository publishes for it (versionDiscovery of exec-<id>, or for a WebAssembly runtime the
# exec-wasm-<lang>:<version> its versions list, the tag ci.sh wasm builds; for Blood the
# exec-blood:<version> of ci.sh blood, with the checksums of its archives), and every WebAssembly
# build image pins one and the same Spin CLI, whichever the pin is: the language bot moves it in all
# of them at once (ci/lang-bot.sh wasm-bump spin), and RunR's suites on the candidates (test-wasm,
# test-images) show whether RunR's Spin shim runs what it builds. The JSON Schema of the manifests
# is checked by the catalog job of the CI workflow.
#
#   bash test/catalog_test.sh
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }

SCRIPT_DIR="$here"
# shellcheck source=../lib/common.sh
source "$here/lib/common.sh"
# shellcheck source=../lib/build-wasm.sh
source "$here/lib/build-wasm.sh"
# shellcheck source=../lib/build-blood.sh
source "$here/lib/build-blood.sh"

# The Spin CLI of the WebAssembly build images: wasm-exec's pin (the toolchain image), which every
# other one has too
SPIN_VERSION="$(sed -n 's/^ARG SPIN_VERSION=//p' "$here/runtimes/wasm-exec/Dockerfile")"
[[ "$SPIN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "wasm-exec: no ARG SPIN_VERSION=X.Y.Z (${SPIN_VERSION:-none})"

count=0
for manifest in "$here"/runtimes/*/runtime.yaml; do
  dir="$(dirname "$manifest")"
  id="$(basename "$dir")"
  [ "$(sed -n 's/^id:[[:space:]]*//p' "$manifest")" = "$id" ] || fail "${id}: runtime.yaml has another id"
  [ -f "${dir}/Dockerfile" ] || fail "${id}: no Dockerfile"

  # "@file" references (build.files), each next to the manifest
  while IFS= read -r ref; do
    [ -f "${dir}/${ref}" ] || fail "${id}: build.files references @${ref}, which is not in runtimes/${id}"
  done < <(grep -oE '"@[^"]+"' "$manifest" | tr -d '"@')

  case "$id" in
    wasm-*)
      versions="$(wasm_runtime_versions "${id#wasm-}")"
      [ -n "$versions" ] || fail "${id}: no version"
      # every version: its image is exec-<id>:<version>, its Dockerfile (the version's own directory
      # or the runtime's) pins wasm-exec's Spin CLI
      for version in $versions; do
        grep -qE "^[[:space:]]+image:[[:space:]]*\"?ghcr\.io/brf-tech/runr/exec-${id}:${version}\"?[[:space:]]*$" "$manifest" \
          || fail "${id}: version ${version} is not ghcr.io/brf-tech/runr/exec-${id}:${version}"
        vdir="$(wasm_version_dir "${id#wasm-}" "$version")"
        [ "$(grep -c '^ARG SPIN_VERSION=' "${vdir}/Dockerfile")" = 1 ] && grep -qxF "ARG SPIN_VERSION=${SPIN_VERSION}" "${vdir}/Dockerfile" \
          || fail "${id} ${version}: the Dockerfile does not pin the Spin CLI of wasm-exec (${SPIN_VERSION}): $(grep '^ARG SPIN_VERSION=' "${vdir}/Dockerfile" || echo none)"
      done
      # a directory with a Dockerfile (a version's: 4.2/) belongs to a version of the manifest
      for vdir in "$dir"/*/; do
        [ -f "${vdir}Dockerfile" ] || continue
        [[ $'\n'"${versions}"$'\n' == *$'\n'"$(basename "$vdir")"$'\n'* ]] || fail "${id}: $(basename "$vdir")/ is not a version of runtime.yaml"
      done
      ;;
    blood)
      # every version: a full one, its image exec-blood:<version>, its archives' checksums; the
      # Dockerfile's default is the manifest's default version
      versions="$(blood_versions)"
      [ -n "$versions" ] || fail "${id}: no version"
      for version in $versions; do
        [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "${id}: ${version} is not a full version"
        grep -qE "^[[:space:]]+image:[[:space:]]*\"?ghcr\.io/brf-tech/runr/exec-blood:${version//./\\.}\"?[[:space:]]*$" "$manifest" \
          || fail "${id}: version ${version} is not ghcr.io/brf-tech/runr/exec-blood:${version}"
        for arch in x86_64 arm64; do
          grep -qE "^${version//./\\.} ${arch} [0-9a-f]{64}$" "${dir}/checksums" || fail "${id}: no checksum of ${version} for ${arch}"
        done
      done
      default="$(awk '/- version:/ { gsub(/"/, "", $3); v = $3 } /default: true/ { print v }' "$manifest")"
      grep -qxF "ARG BLOOD_VERSION=${default}" "${dir}/Dockerfile" || fail "${id}: the Dockerfile's version is not the default one (${default:-none})"
      ;;
    *)
      grep -qE "^[[:space:]]+repository:[[:space:]]*ghcr\.io/brf-tech/runr/exec-${id}[[:space:]]*$" "$manifest" \
        || fail "${id}: versionDiscovery does not read ghcr.io/brf-tech/runr/exec-${id}"
      ;;
  esac
  count=$((count + 1))
done
[ "$count" = 16 ] || fail "${count} runtimes in runtimes/, the catalog has 16"
echo "ok - catalog: ${count} runtimes, their files, images and one Spin CLI (${SPIN_VERSION}) in every WebAssembly image"
