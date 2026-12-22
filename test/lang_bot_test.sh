#!/usr/bin/env bash
# Tests ci/lang-bot.sh, the language bot's steps, without GitHub, PyPI or RunR: the weekly issue's
# rows are a JSON file as ci/weekly.sh rows writes it, PyPI, GitHub's release assets and ziglang.org answer from
# fixtures (WATCH_FIXTURES), RunR is a throwaway checkout with its catalog, main a bare git
# repository. Whatever this checkout pins (the bot moves the pins, its tests run on the moved
# ones), every bump goes from the pin it finds to the next release, and tested-versions and the
# lifecycle start from fixtures. Checks that:
#   - the plan tests the newest release of each language version (every runtime of RUNTIME_DEFS),
#     tool of a language image, ML runtime and WebAssembly toolchain with the RunR suites that
#     deploy its images, supersedes the older ones, skips an end-of-life notice, a row that is done,
#     a person's decision, one of a runtime it does not know and one that waits for a person unless
#     the run names it, marks the second chance of one an upstream outage stopped, and takes its
#     rows as testing (a superseded one superseded);
#   - an ML bump moves torch with the torchvision pip installs next to it (the newest whose torch
#     requirement admits it: an exact pin or a range), both built on the -gpu image's CUDA wheel
#     index (none: held, exit 4, nothing moves), and tensorflow's CPU and CUDA pins together;
#   - a toolchain bump moves its ARG in every WebAssembly Dockerfile that has it, with the SHA256
#     of its downloads, and the reqs mirror's base image of tinygo and rust; a download it cannot
#     check changes nothing;
#   - a tool bump moves Maven's ARG with the SHA-512 of its download, which must be the published
#     one, and the dependency plugin's ARG; nothing without a matching checksum;
#   - tested-versions gets one line per version, in order, the header kept;
#   - an archived version (past its end of life) gets its record in archived-versions, leaves
#     tested-versions and exec-php's fixed releases, and its end of life in the lifecycle;
#   - a lifecycle entry (deprecated today, its sunset 13 weeks later or the date given) goes into
#     versionDiscovery.lifecycle once per version;
#   - a candidate is pushed again when the registry refuses it (three times at most) and named by
#     its digest, the only form RunR's catalog of the e2e takes (a tag runs the published version's
#     newest patch);
#   - RunR's catalog offers the runtime at the candidate alone, the e2e check finds the candidate's
#     xaas cases (an ML runtime: its ML case) and their failures, and RunR's pins of a discovered
#     runtime are none; a runtime RunR's release does not have is exit 3 for both;
#   - an outage is an upstream server's 5xx on a line that failed (helm's chart, a download, a RUN
#     step's curl) or the e2e cluster's registry for every failed case of RunR's summary, never the
#     candidate's own answer, another local address or a case that failed on its own;
#   - landing: a green version, ML pin or toolchain is committed on top of main and pushed as a
#     fast-forward with the bot's identity and trailer, and one publish after the last landing
#     takes every image the landed tests touched (a tool's pin too, a new Bun minor with the
#     lifecycle of the one before), each row published, a suite RunR's release does not have yet
#     counts as skipped, a red one or one without a result needs attention with what failed in its
#     row (RunR's failed cases, never an empty log in its report), one an outage stopped is tested
#     by the next run (a second outage in a row asks a person), a version whose runtime changed on
#     main since the tested commit is left for the next run, a held ML release is held, a version
#     past its end of life is archived (its records on main, its row archived) and one whose
#     registry step fails asks a person, one near it deprecated (its sunset the end of life, its
#     row held until then);
#   - the five green toolchains of run 43020609005 (rust, spin, tinygo, wasm-tools, zig) on one
#     base all land, a patch whose lines moved made again on the new main; one made again with
#     other lines waits for the next run, and one the bot cannot land is reported while the others
#     land.
#
#   bash test/lang_bot_test.sh
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "skip: lang_bot_test needs jq"; exit 0; }
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=someone GIT_AUTHOR_EMAIL=someone@example.test GIT_COMMITTER_NAME=someone GIT_COMMITTER_EMAIL=someone@example.test

# a throwaway copy of this repository's files the bot reads and writes
repo="$tmp/repo"
mkdir -p "$repo"
cp -r "$here/ci" "$here/lib" "$repo/"
mkdir -p "$repo/runtimes"
for rt in python nodejs go php java dotnet ruby bun pytorch tensorflow wasm-exec wasm-go wasm-js wasm-python wasm-rust; do cp -r "$here/runtimes/$rt" "$repo/runtimes/"; done
bot="$repo/ci/lang-bot.sh"

# the pins of this checkout, whatever they are, and the next release of each, which the bumps move to
arg_in() { sed -n "s/^ARG $2=//p" "$here/runtimes/$1/Dockerfile" | head -n 1; }
next() { case "$1" in *.*) echo "${1%.*}.$((10#${1##*.} + 1))" ;; *) echo "$((10#$1 + 1))" ;; esac; }
spin_old="$(arg_in wasm-exec SPIN_VERSION)" tinygo_old="$(arg_in wasm-go TINYGO_VERSION)" zig_old="$(arg_in wasm-exec ZIG_VERSION)"
maven_old="$(arg_in java MAVEN_VERSION)" plugin_old="$(arg_in java MAVEN_DEPENDENCY_PLUGIN)"
torch_old="$(sed -n 's/^torch==//p' "$here/runtimes/pytorch/requirements-torch.txt")"
for v in "$spin_old" "$tinygo_old" "$zig_old" "$maven_old" "$plugin_old" "$torch_old"; do
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "a pin of this checkout is no release X.Y.Z: '${v}'"
done
spin_new="$(next "$spin_old")" tinygo_new="$(next "$tinygo_old")" zig_new="$(next "$zig_old")"
maven_new="$(next "$maven_old")" plugin_new="$(next "$plugin_old")" torch_new="$(next "$torch_old")"
# tested-versions and Bun's and PHP's manifests as the bot may find them: the header alone (Java:
# one version the test keeps), no lifecycle
tested_fixture() { grep '^#' "$here/runtimes/$1/tested-versions"; shift; [ "$#" = 0 ] || printf '%s\n' "$@"; }
no_lifecycle() { awk '/^versionDiscovery:/ { vd = 1 } vd && /^[^ #]/ && !/^versionDiscovery:/ { vd = 0 } vd && /^  lifecycle:/ { lc = 1; next } lc && /^    / { next } { lc = 0; print }' "$1"; }
tested_fixture python > "$repo/runtimes/python/tested-versions"
tested_fixture java "21.0 21.0.13" > "$repo/runtimes/java/tested-versions"
no_lifecycle "$here/runtimes/bun/runtime.yaml" > "$repo/runtimes/bun/runtime.yaml"
# PHP's manifest as it was before the bot deprecated 8.2 (the plan deprecates a version once)
no_lifecycle "$here/runtimes/php/runtime.yaml" > "$repo/runtimes/php/runtime.yaml"

# --- the plan ---------------------------------------------------------------------------------------
cat > "$tmp/rows.json" <<'EOF'
{"issue": 70, "week": "2026-W46", "rows": [
  {"key": "python-3.13.10", "title": "lang: python 3.13.10 released", "state": "new"},
  {"key": "python-3.13.9", "title": "lang: python 3.13.9 released", "state": "needs attention"},
  {"key": "python-3.16.0", "title": "lang: python 3.16.0 released", "state": "testing"},
  {"key": "nodejs-24.23.0", "title": "lang: nodejs 24.23.0 released", "state": "needs attention"},
  {"key": "pytorch-2.15.0", "title": "lang: pytorch 2.15.0 released", "state": "new"},
  {"key": "pytorch-2.14.1", "title": "lang: pytorch 2.14.1 released", "state": "held", "note": "held: no cu126 wheel"},
  {"key": "tinygo-0.43.0", "title": "lang: tinygo 0.43.0 released", "state": "new"},
  {"key": "python-3.10-eol", "title": "lang: python 3.10 end of life 2026-10-31", "state": "new"},
  {"key": "php-8.3.28", "title": "lang: php 8.3.28 released", "state": "published"},
  {"key": "python-3.16", "title": "lang: python 3.16 released", "state": "new"},
  {"key": "base-alpine-3.24", "title": "base: alpine 3.24 available", "state": "a person's decision"},
  {"key": "spin-4.2.0", "title": "lang: spin 4.2.0 released", "state": "new"},
  {"key": "spin-4.1.1", "title": "lang: spin 4.1.1 released", "state": "new"},
  {"key": "componentize-py-0.26.0", "title": "lang: componentize-py 0.26.0 released", "state": "new"},
  {"key": "cobol-3.5.0", "title": "lang: cobol 3.5.0 released", "state": "new"},
  {"key": "java-25.0.6", "title": "lang: java 25.0.6 released", "state": "new"},
  {"key": "maven-3.9.17", "title": "lang: maven 3.9.17 released", "state": "new"},
  {"key": "maven-3.9.18", "title": "lang: maven 3.9.18 released", "state": "new"},
  {"key": "bun-1.5.0", "title": "lang: bun 1.5.0 released", "state": "new"},
  {"key": "maven-dependency-plugin-3.12.0", "title": "lang: maven-dependency-plugin 3.12.0 released", "state": "new"},
  {"key": "maven-3.9", "title": "lang: maven 3.9 released", "state": "new"},
  {"key": "zig-0.17.1", "title": "lang: zig 0.17.1 released", "state": "upstream outage"},
  {"key": "ruby-4.0.9", "title": "lang: ruby 4.0.9 released", "state": "superseded"},
  {"key": "php-8.2-eol", "title": "lang: php 8.2 end of life 2026-12-31", "state": "held", "until": "2026-12-31"},
  {"key": "go-1.25-eol", "title": "lang: go 1.25 end of life 2026-11-11", "state": "held", "until": "2026-11-11"}
]}
EOF
export LANG_TODAY=2026-11-11
plan="$(bash "$bot" plan "$tmp/rows.json")"
[ "$(jq -c '[.tests[] | [.row, .kind, .runtime, .version, .full, .key]] | sort' <<<"$plan")" = '[["bun-1.5.0","language","bun","1.5","1.5.0","bun-1.5"],["componentize-py-0.26.0","wasm","componentize-py","0.26.0","0.26.0","wasm-componentize-py"],["java-25.0.6","language","java","25.0","25.0.6","java-25.0"],["maven-3.9.18","tool","maven","3.9.18","3.9.18","java-maven"],["maven-dependency-plugin-3.12.0","tool","maven-dependency-plugin","3.12.0","3.12.0","java-maven-dependency-plugin"],["python-3.13.10","language","python","3.13","3.13.10","python-3.13"],["python-3.16.0","language","python","3.16","3.16.0","python-3.16"],["pytorch-2.15.0","ml","pytorch","2.15","2.15.0","pytorch"],["spin-4.2.0","wasm","spin","4.2.0","4.2.0","wasm-spin"],["tinygo-0.43.0","wasm","tinygo","0.43.0","0.43.0","wasm-tinygo"],["zig-0.17.1","wasm","zig","0.17.1","0.17.1","wasm-zig"]]' ] \
  || fail "tests: $(jq -c .tests <<<"$plan")"
# the suites: the main e2e of a language and of a tool's image, its ML case, the WebAssembly suites
# that deploy the images of a toolchain (none for wasm-python's, which only the smoke test checks)
[ "$(jq -c '[.tests[] | [.key, .suites]]' <<<"$plan")" = '[["bun-1.5",["test"]],["java-25.0",["test"]],["java-maven",["test"]],["java-maven-dependency-plugin",["test"]],["python-3.13",["test"]],["python-3.16",["test"]],["pytorch",["test-ml"]],["wasm-componentize-py",[]],["wasm-spin",["test-wasm","test-images"]],["wasm-tinygo",["test-images"]],["wasm-zig",["test-images"]]]' ] \
  || fail "suites: $(jq -c '[.tests[] | [.key, .suites]]' <<<"$plan")"
# an upstream outage stopped zig the run before: it is tested again, as its second chance; a row
# a cancelled run left testing is tested
[ "$(jq -c '[.tests[] | select(.outage) | .row]' <<<"$plan")" = '["zig-0.17.1"]' ] || fail "the outage's second chance: $(jq -c .tests <<<"$plan")"
[ "$(jq -c '[.superseded[] | [.row, .by]] | sort' <<<"$plan")" = '[["maven-3.9.17","maven-3.9.18"],["python-3.13.9","python-3.13.10"],["spin-4.1.1","spin-4.2.0"]]' ] || fail "superseded: $(jq -c .superseded <<<"$plan")"
[ "$(jq -c .attention <<<"$plan")" = '[]' ] || fail "attention: $(jq -c .attention <<<"$plan")"
for r in nodejs-24.23.0 php-8.3.28 python-3.16 base-alpine-3.24 cobol-3.5.0 maven-3.9 go-1.25-eol pytorch-2.14.1 ruby-4.0.9; do
  jq -e --arg r "$r" '.skipped[] | select(.row == $r)' <<<"$plan" >/dev/null || fail "${r} not skipped: $plan"
done
[ "$(jq -r '.skipped[] | select(.row == "base-alpine-3.24") | .reason' <<<"$plan")" = "a person's decision: the bot does not test a base image's series" ] \
  && [ "$(jq -r '.skipped[] | select(.row == "pytorch-2.14.1") | .reason' <<<"$plan")" = "done already (held)" ] || fail "the reasons: $(jq -c .skipped <<<"$plan")"
# an end of life whose date is past is archived (python 3.10); one still ahead, or today's, is a
# notice for people until then, the version deprecated in the catalog once (php 8.2; go 1.25 has
# its lifecycle entry)
[ "$(jq -c .archive <<<"$plan")" = '[{"row":"python-3.10-eol","runtime":"python","version":"3.10","eol":"2026-10-31"}]' ] || fail "the archive: $(jq -c .archive <<<"$plan")"
[ "$(jq -c .deprecate <<<"$plan")" = '[{"row":"php-8.2-eol","runtime":"php","version":"8.2","eol":"2026-12-31"}]' ] || fail "the deprecation: $(jq -c .deprecate <<<"$plan")"
[ "$(jq -r '.skipped[] | select(.row == "go-1.25-eol") | .reason' <<<"$plan")" = "an end-of-life notice, for people until its date (deprecated in the catalog)" ] || fail "go 1.25: $(jq -c .skipped <<<"$plan")"
# the rows the plan takes, as updates of the weekly issue
[ "$(bash "$bot" plan-updates <(echo "$plan") https://example.test/run/8 | jq -c '[.[] | [.key, .state]] | sort')" = '[["bun-1.5.0","testing"],["componentize-py-0.26.0","testing"],["java-25.0.6","testing"],["maven-3.9.17","superseded"],["maven-3.9.18","testing"],["maven-dependency-plugin-3.12.0","testing"],["php-8.2-eol","testing"],["python-3.10-eol","testing"],["python-3.13.10","testing"],["python-3.13.9","superseded"],["python-3.16.0","testing"],["pytorch-2.15.0","testing"],["spin-4.1.1","superseded"],["spin-4.2.0","testing"],["tinygo-0.43.0","testing"],["zig-0.17.1","testing"]]' ] \
  || fail "plan-updates: $(bash "$bot" plan-updates <(echo "$plan") https://example.test/run/8)"
bash "$bot" plan-updates <(echo "$plan") https://example.test/run/8 | jq -e 'all(.[]; .run == "https://example.test/run/8") and (.[] | select(.key == "maven-3.9.17") | .note | contains("by `maven-3.9.18`"))' >/dev/null \
  || fail "plan-updates: the run and the superseding row"
plan="$(bash "$bot" plan "$tmp/rows.json" --only=nodejs-24.23.0)"
[ "$(jq -c '[.tests[].row]' <<<"$plan")" = '["nodejs-24.23.0"]' ] && [ "$(jq -c .retrigger <<<"$plan")" = '["nodejs-24.23.0"]' ] && [ "$(jq -c '[.archive, .deprecate]' <<<"$plan")" = '[[],[]]' ] || fail "--only: $plan"
[ "$(bash "$bot" plan "$tmp/rows.json" --only=python-3.10-eol | jq -c '[.archive[].row]')" = '["python-3.10-eol"]' ] || fail "--only of an end of life"
# a plain list of rows is a plan's input too
[ "$(jq '.rows' "$tmp/rows.json" | bash "$bot" plan /dev/stdin | jq -c '[.tests[].row] | length')" = 11 ] || fail "a list of rows"
unset LANG_TODAY
bash "$bot" plan "$tmp/rows.json" --only='1;x' >/dev/null 2>&1 && fail "--only takes row keys only"
bash "$bot" plan "$tmp/rows.json" --only='Ruby-4.0.10' >/dev/null 2>&1 && fail "--only takes lowercase keys"
echo "ok - the plan: the newest release per language version (Java, .NET, Ruby, Bun too), tool, ML runtime and toolchain with its RunR suites, the older superseded, a past end of life archived, an end of life ahead, done rows, a person's decision, unknown and held rows skipped; its rows testing"

# --- ML bump ----------------------------------------------------------------------------------------
export WATCH_FIXTURES="$tmp/fixtures"
mkdir -p "$WATCH_FIXTURES"
fx() { printf '%s\n' "$2" > "${WATCH_FIXTURES}/${1//[^A-Za-z0-9._-]/_}"; }
# torchvision pinned torch exactly up to 0.29.0 (torch==2.14.0), and names a range since 0.29.1
# (torch>=2.14.0: torch's stable ABI); a pre-release and torchaudio's requirement do not count
fx https://pypi.org/pypi/torchvision/json '{"releases": {"0.29.1": [], "0.30.0": [], "0.30.1": [], "0.31.0": [], "0.31.1": [], "0.31.2rc1": []}}'
fx https://pypi.org/pypi/torchvision/0.31.2rc1/json '{"info": {"requires_dist": ["torch>=2.16.0"]}}'
fx https://pypi.org/pypi/torchvision/0.31.1/json '{"info": {"requires_dist": ["numpy", "torch>=2.16.0,<3"]}}'
fx https://pypi.org/pypi/torchvision/0.31.0/json '{"info": {"requires_dist": ["numpy", "torchaudio==2.18.0", "torch>=2.16.0,<2.18", "scipy; extra == \"scipy\""]}}'
fx https://pypi.org/pypi/torchvision/0.30.1/json '{"info": {"requires_dist": ["numpy", "torch (==2.15.1)"]}}'
fx https://pypi.org/pypi/torchvision/0.30.0/json '{"info": {"requires_dist": ["numpy", "torch==2.15.0"]}}'
fx https://pypi.org/pypi/torchvision/0.29.1/json '{"info": {"requires_dist": ["torch==2.14.1"]}}'
# the -gpu image's CUDA wheel index (Dockerfile.gpu) has these builds, as PyTorch's simple index
# lists them: no torch 2.16.0, no torchvision 0.31.1 (as torchvision 0.29.2 has no cu126 build)
cuda_index="$(grep -oE 'https://download\.pytorch\.org/whl/cu[0-9]+' "$here/runtimes/pytorch/Dockerfile.gpu" | head -n 1)"
cu="${cuda_index##*/}"
[ -n "$cu" ] || fail "no CUDA wheel index in runtimes/pytorch/Dockerfile.gpu"
wheel_links() { local w; for w in "$@"; do printf '<a href="/whl/%s/%s-cp312-cp312-manylinux_2_28_x86_64.whl">%s</a><br/>\n' "$cu" "${w/+/%2B}" "$w"; done; }
fx "${cuda_index}/torch/" "$(wheel_links "torch-2.15.0+${cu}" "torch-2.15.1+${cu}" "torch-2.17.2+${cu}" "torch-2.18.0+${cu}" "torch-3.0.0+${cu}")"
fx "${cuda_index}/torchvision/" "$(wheel_links "torchvision-0.30.0+${cu}" "torchvision-0.30.1+${cu}" "torchvision-0.31.0+${cu}")"
torch_pins() { grep -E '^torch(vision)?==' "$repo/runtimes/pytorch/requirements-torch.txt" | tr '\n' ' '; }
out="$(bash "$bot" ml-bump pytorch 2.15.0)" || fail "ml-bump pytorch: ${out}"
[ "$out|$(torch_pins)" = "torch 2.15.0, torchvision 0.30.0|torch==2.15.0 torchvision==0.30.0 " ] || fail "the torch pins (an exact pin): ${out} $(torch_pins)"
out="$(bash "$bot" ml-bump pytorch 2.15.1)" || fail "ml-bump pytorch 2.15.1: ${out}"
[ "$(torch_pins)" = "torch==2.15.1 torchvision==0.30.1 " ] || fail "the torch pins (torch (==X)): $(torch_pins)"
# 0.31.1 admits 2.17.2 too, but has no build for the -gpu image: 0.31.0
out="$(bash "$bot" ml-bump pytorch 2.17.2)" || fail "ml-bump pytorch 2.17.2: ${out}"
[ "$(torch_pins)" = "torch==2.17.2 torchvision==0.31.0 " ] || fail "the torch pins (a range): $(torch_pins)"
# nothing moves: no torchvision admits torch 3.0.0; the one that admits 2.18.0 has no build for the
# -gpu image; torch 2.16.0 has none itself
# (held, exit 4: nobody is asked, the CPU and GPU images stay on their pin together; exit 2: a
# torch no torchvision admits)
for v in 3.0.0 2.18.0 2.16.0; do
  rc=0; out="$(bash "$bot" ml-bump pytorch "$v" 2>&1)" || rc=$?
  [ "$rc" = "$([ "$v" = 3.0.0 ] && echo 2 || echo 4)" ] && [ "$(torch_pins)" = "torch==2.17.2 torchvision==0.31.0 " ] || fail "torch ${v}: exit ${rc}, $(torch_pins), ${out}"
  case "$v" in
    3.0.0) grep -qF 'no torchvision release on PyPI admits torch 3.0.0' <<<"$out" ;;
    2.18.0) grep -qxF "held: no ${cu} wheel of a torchvision that admits torch 2.18.0 (0.31.1; ${cuda_index}/torchvision/, the -gpu image's index); CPU and GPU stay on torch 2.17.2" <<<"$out" ;;
    2.16.0) grep -qxF "held: no ${cu} wheel of torch 2.16.0 (${cuda_index}/torch/, the -gpu image's index); CPU and GPU stay on torch 2.17.2" <<<"$out" ;;
  esac || fail "torch ${v}: ${out}"
done
bash "$bot" ml-bump tensorflow 2.22.0 >/dev/null || fail "ml-bump tensorflow"
grep -qxF 'tensorflow-cpu==2.22.0' "$repo/runtimes/tensorflow/requirements-cpu.txt" && grep -qxF 'tensorflow[and-cuda]==2.22.0' "$repo/runtimes/tensorflow/requirements-cuda.txt" \
  || fail "the tensorflow pins"
bash "$bot" ml-bump python 3.16.0 >/dev/null 2>&1 && fail "ml-bump of a language"
echo "ok - an ML bump: torch with the newest torchvision whose torch requirement admits it (an exact pin or a range), both built for the -gpu image's CUDA, tensorflow's CPU and CUDA pins together"

# --- WebAssembly toolchain bump ---------------------------------------------------------------------
sum() { printf '%s\n' "$1" | sha256sum | cut -d' ' -f1; }
arg_of() { sed -n "s/^ARG $2=//p" "$repo/runtimes/$1/Dockerfile"; }
# spin: every image has it; the checksums of its release assets
spin_asset() { echo "https://github.com/spinframework/spin/releases/download/v$1/spin-v$1-static-linux-$2.tar.gz"; }
fx "$(spin_asset "$spin_new" amd64)" 'spin amd64'
fx "$(spin_asset "$spin_new" aarch64)" 'spin arm64'
out="$(bash "$bot" wasm-bump spin "$spin_new")" || fail "wasm-bump spin: ${out}"
[ "$out" = "{\"pin\":\"spin ${spin_new} (was ${spin_old})\",\"images\":[\"wasm-exec\",\"wasm-go\",\"wasm-js\",\"wasm-python\",\"wasm-rust\"],\"mirror\":[]}" ] || fail "wasm-bump spin: ${out}"
for img in wasm-exec wasm-go wasm-js wasm-python wasm-rust; do
  [ "$(arg_of "$img" SPIN_VERSION)|$(arg_of "$img" SPIN_SHA256_AMD64)|$(arg_of "$img" SPIN_SHA256_ARM64)" = "${spin_new}|$(sum 'spin amd64')|$(sum 'spin arm64')" ] \
    || fail "spin in ${img}: $(grep '^ARG SPIN' "$repo/runtimes/$img/Dockerfile")"
done
# the versions with a directory of their own (runtimes/wasm-<lang>/4.2/) move with them, their
# image named once
for img in wasm-js wasm-rust; do
  [ "$(sed -n 's/^ARG SPIN_VERSION=//p' "$repo/runtimes/$img/4.2/Dockerfile")|$(sed -n 's/^ARG SPIN_SHA256_ARM64=//p' "$repo/runtimes/$img/4.2/Dockerfile")" = "${spin_new}|$(sum 'spin arm64')" ] \
    || fail "spin in ${img} 4.2: $(grep '^ARG SPIN' "$repo/runtimes/$img/4.2/Dockerfile")"
done
# zig: wasm-exec alone; the checksums of ziglang.org's index
fx https://ziglang.org/download/index.json "{\"${zig_new}\": {\"x86_64-linux\": {\"shasum\": \"$(printf 'a%.0s' {1..64})\"}, \"aarch64-linux\": {\"shasum\": \"$(printf 'b%.0s' {1..64})\"}}}"
out="$(bash "$bot" wasm-bump zig "$zig_new")" || fail "wasm-bump zig: ${out}"
[ "$(jq -c '[.pin, .images]' <<<"$out")" = "[\"zig ${zig_new} (was ${zig_old})\",[\"wasm-exec\"]]" ] && [ "$(arg_of wasm-exec ZIG_VERSION)|$(arg_of wasm-exec ZIG_SHA256_AMD64)" = "${zig_new}|$(printf 'a%.0s' {1..64})" ] \
  || fail "zig: ${out} $(grep '^ARG ZIG' "$repo/runtimes/wasm-exec/Dockerfile")"
# tinygo and rust: their base image follows in the reqs mirror, the old line goes, others stay
out="$(bash "$bot" wasm-bump tinygo "$tinygo_new")" || fail "wasm-bump tinygo: ${out}"
[ "$out" = "{\"pin\":\"tinygo ${tinygo_new} (was ${tinygo_old})\",\"images\":[\"wasm-exec\",\"wasm-go\"],\"mirror\":[\"tinygo:${tinygo_new}\"]}" ] || fail "wasm-bump tinygo: ${out}"
grep -qxF "  \"tinygo:${tinygo_new}|tinygo/tinygo:${tinygo_new}\"" "$repo/lib/mirror.sh" && ! grep -qF "\"tinygo:${tinygo_old}|" "$repo/lib/mirror.sh" \
  || fail "tinygo's mirror line: $(grep tinygo "$repo/lib/mirror.sh")"
old_rust="$(arg_of wasm-rust RUST_VERSION)"
new_rust="$(next "$old_rust")"
out="$(bash "$bot" wasm-bump rust "$new_rust")" || fail "wasm-bump rust: ${out}"
[ "$(jq -c '[.images, .mirror]' <<<"$out")" = "[[\"wasm-rust\"],[\"rust:${new_rust}-slim-trixie\"]]" ] || fail "wasm-bump rust: ${out}"
[ "$(sed -n 's/^ARG RUST_VERSION=//p' "$repo/runtimes/wasm-rust/4.2/Dockerfile")" = "$new_rust" ] \
  || fail "rust in wasm-rust 4.2: $(grep '^ARG RUST' "$repo/runtimes/wasm-rust/4.2/Dockerfile")"
grep -qxF "  \"rust:${new_rust}-slim-trixie|rust:${new_rust}-slim-trixie\"" "$repo/lib/mirror.sh" && ! grep -qF "\"rust:${old_rust}-slim-trixie|" "$repo/lib/mirror.sh" \
  || fail "rust's mirror line: $(grep 'rust:' "$repo/lib/mirror.sh")"
[ "$(grep -c '"rust:' "$repo/lib/mirror.sh")" = "$(grep -c '"rust:' "$here/lib/mirror.sh")" ] || fail "rust's other mirror lines changed"
# spin-sdk and componentize-py: the SDK's PyPI page names the componentize-py its bindings are
# generated with. Another minor is held (exit 4, nothing moves), a patch of it moves, a new SDK
# brings the one it names; without the page nothing moves (exit 2)
sdk_old="$(arg_of wasm-python SPIN_SDK_VERSION)" cpy_old="$(arg_of wasm-python COMPONENTIZE_PY_VERSION)"
cpy_minor="$(cut -d. -f1,2 <<<"$cpy_old")" cpy_next="$(cut -d. -f1 <<<"$cpy_old").$(($(cut -d. -f2 <<<"$cpy_old") + 1)).0"
sdk_page() { jq -nc --arg d "Install: pip install componentize-py==$1 spin-sdk==5.0.0 mypy==1.8.0" '{info: {description: $d}}'; }
before="$(sha256sum < "$repo/runtimes/wasm-python/Dockerfile")"
rc=0; bash "$bot" wasm-bump componentize-py "$cpy_next" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "componentize-py without the SDK's page: exit ${rc}"
fx "https://pypi.org/pypi/spin-sdk/${sdk_old}/json" "$(sdk_page "$cpy_old")"
rc=0; out="$(bash "$bot" wasm-bump componentize-py "$cpy_next" 2>&1)" || rc=$?
[ "$rc" = 4 ] && [[ "$out" == "held: spin-sdk ${sdk_old} is built with componentize-py ${cpy_old} "* ]] && [ "$(sha256sum < "$repo/runtimes/wasm-python/Dockerfile")" = "$before" ] \
  || fail "componentize-py ${cpy_next}: exit ${rc}, ${out}"
out="$(bash "$bot" wasm-bump componentize-py "${cpy_minor}.99")" || fail "a patch of componentize-py: ${out}"
[ "$(jq -c '[.pin, .images]' <<<"$out")" = "[\"componentize-py ${cpy_minor}.99 (was ${cpy_old})\",[\"wasm-python\"]]" ] || fail "a patch of componentize-py: ${out}"
sdk_new="$(next "$sdk_old")"
fx "https://pypi.org/pypi/spin-sdk/${sdk_new}/json" "$(sdk_page "$cpy_next")"
out="$(bash "$bot" wasm-bump spin-sdk "$sdk_new")" || fail "wasm-bump spin-sdk: ${out}"
[ "$(jq -r .pin <<<"$out")|$(arg_of wasm-python SPIN_SDK_VERSION)|$(arg_of wasm-python COMPONENTIZE_PY_VERSION)" = "spin-sdk ${sdk_new} (was ${sdk_old}), componentize-py ${cpy_next} (was ${cpy_minor}.99)|${sdk_new}|${cpy_next}" ] \
  || fail "spin-sdk with its componentize-py: ${out}"
# a download it cannot check (no fixture) changes nothing; a tool it does not know is refused
before="$(cat "$repo"/runtimes/wasm-*/Dockerfile | sha256sum)"
rc=0; bash "$bot" wasm-bump wasi-sdk 35 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] && [ "$(cat "$repo"/runtimes/wasm-*/Dockerfile | sha256sum)" = "$before" ] || fail "wasi-sdk without its checksums: exit ${rc}"
bash "$bot" wasm-bump python 3.16.0 >/dev/null 2>&1 && fail "wasm-bump of a language"
echo "ok - a toolchain bump: its ARG in every image that has it with the checksums of its downloads, the mirrored base image of tinygo and rust, nothing without a checksum; componentize-py held while the pinned spin-sdk names another minor, moved with a new spin-sdk"

# --- a tool of a language image ---------------------------------------------------------------------
sha512() { printf '%s\n' "$1" | sha512sum | cut -d' ' -f1; }
maven() { echo "https://repo.maven.apache.org/maven2/org/apache/maven/apache-maven/$1/apache-maven-$1-bin.tar.gz"; }
fx "$(maven "$maven_new")" "maven ${maven_new}"
fx "$(maven "$maven_new").sha512" "$(sha512 "maven ${maven_new}")"
out="$(bash "$bot" tool-bump maven "$maven_new")" || fail "tool-bump maven: ${out}"
[ "$out" = "{\"pin\":\"maven ${maven_new} (was ${maven_old})\",\"image\":\"java\",\"images\":[\"java\"]}" ] || fail "tool-bump maven: ${out}"
[ "$(arg_of java MAVEN_VERSION)|$(arg_of java MAVEN_SHA512)" = "${maven_new}|$(sha512 "maven ${maven_new}")" ] \
  || fail "maven in exec-java: $(grep '^ARG MAVEN' "$repo/runtimes/java/Dockerfile")"
# the dependency plugin: no download of its own (Maven checks what it fetches)
out="$(bash "$bot" tool-bump maven-dependency-plugin "$plugin_new")" || fail "tool-bump maven-dependency-plugin: ${out}"
[ "$(jq -r .pin <<<"$out")|$(arg_of java MAVEN_DEPENDENCY_PLUGIN)" = "maven-dependency-plugin ${plugin_new} (was ${plugin_old})|${plugin_new}" ] \
  || fail "the dependency plugin: ${out} $(grep '^ARG MAVEN_DEPENDENCY' "$repo/runtimes/java/Dockerfile")"
# a download whose SHA-512 is not the published one, or without one, changes nothing
bad1="$(next "$maven_new")" bad2="$(next "$(next "$maven_new")")" bad3="$(next "$(next "$(next "$maven_new")")")"
fx "$(maven "$bad1")" "maven ${bad1}"
fx "$(maven "$bad1").sha512" "$(sha512 'something else')"
fx "$(maven "$bad2")" "maven ${bad2}"
before="$(sha256sum < "$repo/runtimes/java/Dockerfile")"
for v in "$bad1" "$bad2" "$bad3"; do
  rc=0; bash "$bot" tool-bump maven "$v" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] && [ "$(sha256sum < "$repo/runtimes/java/Dockerfile")" = "$before" ] || fail "maven ${v} without its published checksum: exit ${rc}"
done
bash "$bot" tool-bump spin "$spin_new" >/dev/null 2>&1 && fail "tool-bump of a WebAssembly toolchain"
bash "$bot" tool-bump maven 3.10 >/dev/null 2>&1 && fail "tool-bump of a version that is no release"
echo "ok - a tool bump: Maven's ARG with the SHA-512 of its download, the published one; the dependency plugin's ARG; nothing without a matching checksum"

# --- tested-versions --------------------------------------------------------------------------------
f="$repo/runtimes/python/tested-versions"
bash "$bot" tested python 3.16 3.16.0
bash "$bot" tested python 3.13 3.13.9
bash "$bot" tested python 3.13 3.13.10
[ "$(grep -v '^#' "$f" | tr '\n' '|')" = '3.13 3.13.10|3.16 3.16.0|' ] || fail "tested-versions: $(cat "$f")"
[ "$(grep -c '^#' "$f")" = "$(grep -c '^#' "$here/runtimes/python/tested-versions")" ] || fail "the header changed"
bash "$bot" tested python 3.13 3.14.1 2>/dev/null && fail "a release of another version"
bash "$bot" tested pytorch 2.15 2.15.0 2>/dev/null && fail "tested-versions of an ML runtime"
bash "$bot" tested java 25.0 25.0.6 || fail "tested-versions of java"
grep -qxF '25.0 25.0.6' "$repo/runtimes/java/tested-versions" && grep -qxF '21.0 21.0.13' "$repo/runtimes/java/tested-versions" \
  || fail "java's tested-versions: $(cat "$repo/runtimes/java/tested-versions")"
echo "ok - tested-versions: one line per version, in order, the header kept"

# --- lifecycle: Bun supports only its newest release --------------------------------------------------
y="$repo/runtimes/bun/runtime.yaml"
out="$(LANG_TODAY=2026-11-07 bash "$bot" lifecycle bun 1.4)" || fail "lifecycle: ${out}"
[ "$out" = "1.4: deprecated 2026-11-07, sunset 2027-02-06" ] || fail "lifecycle: ${out}"
LANG_TODAY=2026-12-01 bash "$bot" lifecycle bun 1.5 >/dev/null || fail "lifecycle of a second version"
rc=0; LANG_TODAY=2027-01-01 bash "$bot" lifecycle bun 1.4 >/dev/null || rc=$?
[ "$rc" = 3 ] || fail "a version with its lifecycle already: exit ${rc}"
[ "$(sed -n '/^versionDiscovery:/,/^[^ ]/p' "$y" | sed '$d')" = 'versionDiscovery:
  repository: ghcr.io/brf-tech/runr/exec-bun
  image: "ghcr.io/brf-tech/runr/exec-bun:{version}"
  eol: bun
  lifecycle:
    "1.4": {deprecated: "2026-11-07", sunset: "2027-02-06"}
    "1.5": {deprecated: "2026-12-01", sunset: "2027-03-02"}' ] || fail "the lifecycle: $(cat "$y")"
[ "$(sed '/^versionDiscovery:/,/^[^ ]/d' "$y")" = "$(sed '/^versionDiscovery:/,/^[^ ]/d' "$here/runtimes/bun/runtime.yaml")" ] || fail "the rest of the manifest changed"
if python3 -c 'import yaml' 2>/dev/null; then
  python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); assert d["versionDiscovery"]["lifecycle"] == {"1.4": {"deprecated": "2026-11-07", "sunset": "2027-02-06"}, "1.5": {"deprecated": "2026-12-01", "sunset": "2027-03-02"}}, d' "$y" \
    || fail "the lifecycle does not read as RunR reads it"
fi
# a version near its end of life: deprecated today, its sunset the end of life
cp "$y" "$tmp/bun.yaml"
out="$(LANG_TODAY=2026-11-28 bash "$bot" lifecycle bun 1.6 2026-12-31)" || fail "lifecycle with a sunset: ${out}"
[ "$out" = "1.6: deprecated 2026-11-28, sunset 2026-12-31" ] && grep -qxF '    "1.6": {deprecated: "2026-11-28", sunset: "2026-12-31"}' "$y" || fail "lifecycle with a sunset: ${out} $(cat "$y")"
cp "$tmp/bun.yaml" "$y"
bash "$bot" lifecycle bun 1.6 2026-12 >/dev/null 2>&1 && fail "a sunset that is no date"
bash "$bot" lifecycle wasm-rust 4.1 >/dev/null 2>&1 && fail "a lifecycle entry without versionDiscovery"
bash "$bot" lifecycle bun 1 >/dev/null 2>&1 && fail "a lifecycle entry of a version that is no X.Y"
echo "ok - lifecycle: deprecated today, the sunset 13 weeks later (or the date given), once per version, in versionDiscovery.lifecycle"

# --- archive: a version past its end of life --------------------------------------------------------
digest_of() { printf 'sha256:%064d' "$1"; }
arch="$repo/runtimes/python/archived-versions"
printf '3.10 3.10.19\n' >> "$repo/runtimes/python/tested-versions"
# the fixture without the real manifest's lifecycle entries (python 3.10 was archived on 2026-11-11)
awk '/^  lifecycle:$/ { skip = 1; next } skip && /^    / { next } { skip = 0; print }' "$repo/runtimes/python/runtime.yaml" > "$repo/py.yaml" \
  && mv "$repo/py.yaml" "$repo/runtimes/python/runtime.yaml"
manifest_before="$(cat "$repo/runtimes/python/runtime.yaml")"
out="$(bash "$bot" archive python 3.10 2026-10-01 "$(digest_of 1)")" || fail "archive: ${out}"
[ "$out" = "python 3.10: archived ($(digest_of 1), end of life 2026-10-01)" ] || fail "archive: ${out}"
[ "$(grep -v '^#' "$arch")" = "3.10 2026-10-01 $(digest_of 1)" ] && grep -q '^# ' "$arch" || fail "archived-versions: $(cat "$arch")"
[ "$(grep -v '^#' "$repo/runtimes/python/tested-versions" | paste -sd '|' -)" = "3.13 3.13.10|3.16 3.16.0" ] || fail "tested-versions: $(cat "$repo/runtimes/python/tested-versions")"
# RunR reads the end of life from the manifest: versionDiscovery.lifecycle, the rest unchanged
[ "$(sed -n '/^  lifecycle:/,/^[^ ]/p' "$repo/runtimes/python/runtime.yaml" | sed -n 2p)" = '    "3.10": {eol: "2026-10-01"}' ] || fail "the lifecycle: $(cat "$repo/runtimes/python/runtime.yaml")"
[ "$(sed '/^  lifecycle:/,/^    "3.10"/d' "$repo/runtimes/python/runtime.yaml")" = "$manifest_before" ] || fail "the rest of python's manifest changed"
# again: the same records
before="$(cat "$arch" "$repo/runtimes/python/runtime.yaml" "$repo/runtimes/python/tested-versions" | sha256sum)"
bash "$bot" archive python 3.10 2026-10-01 "$(digest_of 1)" >/dev/null || fail "archive again"
[ "$(cat "$arch" "$repo/runtimes/python/runtime.yaml" "$repo/runtimes/python/tested-versions" | sha256sum)" = "$before" ] || fail "archive again changed the records"
# a version with a lifecycle entry already (bun 1.4, deprecated with a sunset) keeps it, with its end of life
bash "$bot" archive bun 1.4 2027-02-06 "$(digest_of 2)" >/dev/null || fail "archive bun"
grep -qxF '    "1.4": {deprecated: "2026-11-07", sunset: "2027-02-06", eol: "2027-02-06"}' "$repo/runtimes/bun/runtime.yaml" || fail "bun's lifecycle: $(cat "$repo/runtimes/bun/runtime.yaml")"
# exec-php's fixed releases lose the archived branch, the others stay
bash "$bot" archive php 8.2 2026-12-31 "$(digest_of 3)" >/dev/null || fail "archive php"
fixed="$(sed -n 's/^ARG PHP_FIXED_RELEASES="\(.*\)"$/\1/p' "$here/runtimes/php/Dockerfile")"
[ "$(grep '^ARG PHP_FIXED_RELEASES=' "$repo/runtimes/php/Dockerfile")" = "ARG PHP_FIXED_RELEASES=\"$(tr ' ' '\n' <<<"$fixed" | grep -v '^8\.2\.' | paste -sd ' ' -)\"" ] \
  || fail "php's fixed releases: $(grep FIXED "$repo/runtimes/php/Dockerfile")"
if python3 -c 'import yaml' 2>/dev/null; then
  python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); assert d["versionDiscovery"]["lifecycle"] == {"3.10": {"eol": "2026-10-01"}}, d' "$repo/runtimes/python/runtime.yaml" \
    && python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); assert d["versionDiscovery"]["lifecycle"]["1.4"] == {"deprecated": "2026-11-07", "sunset": "2027-02-06", "eol": "2027-02-06"}, d' "$repo/runtimes/bun/runtime.yaml" \
    || fail "the lifecycle does not read as RunR reads it"
fi
# the build and the watch leave it out
(SCRIPT_DIR="$repo"; source "$repo/lib/common.sh"; is_archived python 3.10 && ! is_archived python 3.13 && [ "$(archived_versions python)" = 3.10 ]) || fail "is_archived"
bash "$bot" archive python 3.10 2026-10-01 sha256:nope >/dev/null 2>&1 && fail "archive without a digest"
bash "$bot" archive pytorch 2.14 2026-10-01 "$(digest_of 1)" >/dev/null 2>&1 && fail "archive of an ML runtime"
bash "$bot" archive python 3 2026-10-01 "$(digest_of 1)" >/dev/null 2>&1 && fail "archive of a version that is no X.Y"
echo "ok - archive: the record in archived-versions, out of tested-versions and of the fixed releases, the end of life in versionDiscovery.lifecycle; the same again changes nothing"

# --- RunR: the catalog, the e2e check, the pins -----------------------------------------------------
runr="$tmp/runr"
mkdir -p "$runr/api/resources/runtimes" "$runr/runtime/lib" "$runr/api/config"
cat > "$runr/api/resources/runtimes/builtin.json" <<'EOF'
{"_comment": "bundled", "runtimes": {
  "python": {"id": "python", "versionDiscovery": {"repository": "ghcr.io/brf-tech/runr/exec-python", "image": "ghcr.io/brf-tech/runr/exec-python:{version}", "eol": "python"}},
  "nodejs": {"id": "nodejs", "versionDiscovery": {"repository": "ghcr.io/brf-tech/runr/exec-nodejs", "image": "x", "eol": "nodejs"}},
  "wasm-rust": {"id": "wasm-rust", "versions": [{"version": "4.1", "image": "ghcr.io/brf-tech/runr/exec-wasm-rust:4.1", "default": true}]}}}
EOF
printf 'APP_KEY=\n' > "$runr/api/.env.docker"
echo 'WASM_RUNTIME_VERSION="${WASM_RUNTIME_VERSION:-4.1}"' > "$runr/runtime/lib/runtime-images.sh"
# the candidate by its digest: RunR runs a tag as the published version's newest patch (its digest
# from the patch feed, in the candidates' repository: MANIFEST_UNKNOWN, runs 43823418468 and
# 45137748730), a reference by digest as it is
cand_digest="sha256:$(printf '%064d' 7)"
bash "$bot" catalog "$runr" python 3.16 "ghcr.io/brf-tech/runr/candidates/exec-python@${cand_digest}" || fail "catalog"
[ "$(jq -c '.runtimes.python | {versionDiscovery, versions}' "$runr/api/resources/runtimes/builtin.json")" = "{\"versionDiscovery\":null,\"versions\":[{\"version\":\"3.16\",\"image\":\"ghcr.io/brf-tech/runr/candidates/exec-python@${cand_digest}\",\"default\":true}]}" ] \
  || fail "the catalog: $(jq -c .runtimes.python "$runr/api/resources/runtimes/builtin.json")"
jq -e '.runtimes.nodejs.versionDiscovery' "$runr/api/resources/runtimes/builtin.json" >/dev/null || fail "another runtime changed"
grep -qxF 'EXECUTOR_RUNTIMES=python' "$runr/api/.env.docker" || fail "EXECUTOR_RUNTIMES: $(cat "$runr/api/.env.docker")"
# the Python version RunR's cluster migration case names (3.12 up to RunR 0.7.18: run 49315459029) is
# offered next to a Python candidate of another version, as published, never the default
migration="$runr/api/app/Console/Commands/Concerns/E2eTestMigrationTrait.php"
mkdir -p "${migration%/*}"
echo "            ['service_type' => 'xaas', 'runtime' => 'python', 'runtime_version' => '3.12', 'trigger_type' => 'http']," > "$migration"
python_versions() { jq -c '[.runtimes.python.versions[] | [.version, .image, .default]]' "$runr/api/resources/runtimes/builtin.json"; }
for v in 3.16 3.12; do
  bash "$bot" catalog "$runr" python "$v" "ghcr.io/brf-tech/runr/candidates/exec-python@${cand_digest}" || fail "catalog python ${v}"
  want="[\"${v}\",\"ghcr.io/brf-tech/runr/candidates/exec-python@${cand_digest}\",true]"
  [ "$v" = 3.12 ] || want="${want},[\"3.12\",\"ghcr.io/brf-tech/runr/exec-python:3.12\",false]"
  [ "$(python_versions)" = "[${want}]" ] || fail "python ${v} next to the migration case's: $(python_versions)"
done
# a RunR whose case names no version: the candidate alone
echo "            ['service_type' => 'xaas', 'runtime' => 'python', 'trigger_type' => 'http']," > "$migration"
bash "$bot" catalog "$runr" python 3.16 "ghcr.io/brf-tech/runr/candidates/exec-python@${cand_digest}" || fail "catalog"
[ "$(python_versions)" = "[[\"3.16\",\"ghcr.io/brf-tech/runr/candidates/exec-python@${cand_digest}\",true]]" ] || fail "no version in the migration case: $(python_versions)"
cp "$runr/api/resources/runtimes/builtin.json" "$tmp/builtin.json"
for ref in ghcr.io/brf-tech/runr/candidates/exec-nodejs:24.23.0 "ghcr.io/brf-tech/runr/candidates/exec-nodejs:24.23.0@sha256:1234"; do
  rc=0; out="$(bash "$bot" catalog "$runr" nodejs 24.23 "$ref" 2>&1)" || rc=$?
  [ "$rc" = 1 ] && grep -qF 'the candidate is named by its digest' <<<"$out" && cmp -s "$tmp/builtin.json" "$runr/api/resources/runtimes/builtin.json" \
    || fail "a candidate by tag (${ref}): exit ${rc}, ${out}"
done
bash "$bot" catalog "$runr" nodejs 24.23 "ghcr.io/brf-tech/runr/candidates/exec-nodejs@${cand_digest}" || fail "catalog nodejs"
grep -qxF 'EXECUTOR_RUNTIMES=python,nodejs' "$runr/api/.env.docker" || fail "another runtime keeps Python for the rt-* cases: $(cat "$runr/api/.env.docker")"
cp "$tmp/builtin.json" "$runr/api/resources/runtimes/builtin.json"
rc=0; bash "$bot" catalog "$runr" ruby 3.4 "x@${cand_digest}" 2>/dev/null || rc=$?
[ "$rc" = 3 ] || fail "a runtime the catalog does not have: exit ${rc}"
cat > "$tmp/results.md" <<'EOF'
## Results

| Test | Version | Deploy | Ready | Verify | Time |
|------|---------|--------|-------|--------|------|
| xaas-python-3.16-http | ✓ | ✓ | ✓ | ✓ | 20s |
| xaas-python-3.16-schedule | ✓ | ✓ | ✓ | ✓ | 20s |
| xaas-python-3.16-queue | ✓ | ✓ | ✓ | ✓ | 20s |
| faas-python-3.16-http | ✓ | ✓ | ✓ | ✓ | 60s |
| ml-pytorch-2.15-http | ✓ | ✓ | ✓ | ✓ | 90s |
EOF
bash "$bot" check-e2e "$tmp/results.md" python 3.16 >/dev/null || fail "check-e2e: the candidate's cases passed"
bash "$bot" check-e2e "$tmp/results.md" python 3.15 >/dev/null 2>&1 && fail "check-e2e: another version passed"
bash "$bot" check-e2e "$tmp/results.md" pytorch 2.15 --ml >/dev/null || fail "check-e2e --ml: the ML case passed"
bash "$bot" check-e2e "$tmp/results.md" tensorflow 2.22 --ml >/dev/null 2>&1 && fail "check-e2e --ml: no ML case of tensorflow passed"
cp "$tmp/results.md" "$tmp/results-ok.md"
printf '\n## Failures\n\n- **faas-python-3.16-http** [ready]: timed out\n- **ml-pytorch-2.15-http** [verify]: HTTP 500\n' >> "$tmp/results.md"
bash "$bot" check-e2e "$tmp/results.md" python 3.16 >/dev/null 2>&1 && fail "check-e2e: a failure passed"
bash "$bot" check-e2e "$tmp/results.md" pytorch 2.15 --ml >/dev/null 2>&1 && fail "check-e2e --ml: a failure passed"
[ "$(bash "$bot" runr-pins "$runr" nodejs)" = discovered ] || fail "runr-pins of a discovered runtime"
rc=0; bash "$bot" runr-pins "$runr" wasm-rust >/dev/null || rc=$?
[ "$rc" = 2 ] || fail "runr-pins of a pinned runtime: exit ${rc}"
rc=0; bash "$bot" runr-pins "$runr" ruby >/dev/null || rc=$?
[ "$rc" = 3 ] || fail "runr-pins of a runtime RunR's release does not have: exit ${rc}"
echo "ok - RunR: the catalog offers the candidate alone, by its digest (never a tag), next to Python's the version RunR's migration case names, the e2e check finds its cases (an ML runtime's ML case) and failures, a discovered runtime has no pins"

# --- the candidate's push ---------------------------------------------------------------------------
# docker and crane on PATH answer as the registry did: GHCR refused the first push of a new package
# (run 45137748730, exec-bun: "denied"), the next one went through
fakebin="$tmp/fakebin"
mkdir -p "$fakebin"
printf '%s\n' '#!/usr/bin/env bash' 'echo "docker $*" >> "$PUSH_LOG"' \
  'n="$(grep -c "^docker push" "$PUSH_LOG")"' '[ "$n" -gt "${PUSH_DENIALS:-0}" ] || { echo denied >&2; exit 1; }' 'echo "$3"' > "$fakebin/docker"
printf '%s\n' '#!/usr/bin/env bash' 'echo "crane $*" >> "$PUSH_LOG"' '[ "$1" = digest ] && echo "sha256:$(printf %064d 5)"' > "$fakebin/crane"
chmod +x "$fakebin/docker" "$fakebin/crane"
push() { PATH="$fakebin:$PATH" PUSH_LOG="$tmp/push.log" LANG_PUSH_PAUSE=0 bash "$bot" push "$@"; }
: > "$tmp/push.log"
out="$(PUSH_DENIALS=1 push ghcr.io/brf-tech/runr/candidates/exec-bun:1.4.5 2>"$tmp/push.err")" || fail "push after a denial: $(cat "$tmp/push.err")"
[ "$out" = "ghcr.io/brf-tech/runr/candidates/exec-bun@sha256:$(printf '%064d' 5)" ] && [ "$(grep -c '^docker push -q ghcr.io/brf-tech/runr/candidates/exec-bun:1.4.5$' "$tmp/push.log")" = 2 ] \
  && grep -qF 'the push was refused (attempt 1 of 3)' "$tmp/push.err" || fail "push: ${out} $(cat "$tmp/push.log" "$tmp/push.err")"
: > "$tmp/push.log"
rc=0; PUSH_DENIALS=3 push ghcr.io/brf-tech/runr/candidates/exec-bun:1.4.5 >/dev/null 2>"$tmp/push.err" || rc=$?
[ "$rc" = 1 ] && [ "$(grep -c '^docker push' "$tmp/push.log")" = 3 ] && ! grep -q '^crane' "$tmp/push.log" && grep -qF 'refused the push 3 times' "$tmp/push.err" \
  || fail "three denials: exit ${rc} $(cat "$tmp/push.log" "$tmp/push.err")"
# a registry with a port: the tag goes, the port stays
[ "$(push localhost:5000/runr/candidates/exec-go:1.27.4 2>/dev/null)" = "localhost:5000/runr/candidates/exec-go@sha256:$(printf '%064d' 5)" ] || fail "push with a port"
push localhost:5000/runr/candidates/exec-go >/dev/null 2>&1 && fail "push without a tag"
echo "ok - the candidate's push: again after GHCR refused it (three times at most), named by its digest"

# --- the candidate's pull ---------------------------------------------------------------------------
# GHCR's file server reset the connection in the middle of a layer (run 47786162863, tinygo 0.45.0)
printf '%s\n' '#!/usr/bin/env bash' 'echo "docker $*" >> "$PULL_LOG"' \
  '[ "$(grep -c "^docker pull" "$PULL_LOG")" -gt "${PULL_RESETS:-0}" ] || { echo "failed to copy: read: connection reset by peer" >&2; exit 1; }' 'echo "$3"' > "$fakebin/docker"
candidate=ghcr.io/brf-tech/runr/candidates/exec-wasm-go:4.1-tinygo-0.45.0
for resets in 0 2 3; do
  : > "$tmp/pull.log"
  rc=0; PATH="$fakebin:$PATH" PULL_LOG="$tmp/pull.log" PULL_RESETS="$resets" LANG_PULL_PAUSE=0 bash "$bot" pull "$candidate" >/dev/null 2>"$tmp/pull.err" || rc=$?
  want="0 $((resets + 1))"; [ "$resets" -lt 3 ] || want="1 3"
  [ "${rc} $(grep -cxF "docker pull -q ${candidate}" "$tmp/pull.log")" = "$want" ] || fail "${resets} broken pulls: exit ${rc} $(cat "$tmp/pull.log" "$tmp/pull.err")"
done
grep -qF 'the pull failed 3 times' "$tmp/pull.err" || fail "three broken pulls: $(cat "$tmp/pull.err")"
grep -qF 'lang-bot.sh pull "$candidate"' "$here/.github/workflows/lang-test.yml" || fail "lang-test.yml pulls a candidate without the retry"
echo "ok - the candidate's pull: again after the download broke off, three times at most"

# --- an upstream outage -------------------------------------------------------------------------------
# what the run of 2026-11-09 showed: helm's chart from GitHub in RunR's e2e, wasi-sdk in a RUN step
cat > "$tmp/outage.log" <<'EOF'
  [installing] zot_install...
  Registry setup error: Zot Helm install failed: Error: failed to fetch https://github.com/project-zot/helm-charts/releases/download/zot-0.1.130/zot-0.1.130.tgz : 504 Gateway Timeout
EOF
[ "$(bash "$bot" upstream "$tmp/outage.log")" = "$(sed -n 2p "$tmp/outage.log")" ] || fail "helm's 504 is no outage"
printf '#10 16.33 /tmp/spin.tar.gz: OK\n#10 28.19 curl: (22) The requested URL returned error: 504\n' > "$tmp/outage.log"
bash "$bot" upstream "$tmp/outage.log" >/dev/null || fail "a RUN step's curl 504 is no outage"
printf 'ERROR: failed to solve: unexpected status from HEAD request to https://ghcr.io/v2/brf-tech/runr/reqs/rust/manifests/1.99.1: 503 Service Unavailable\n' > "$tmp/outage.log"
bash "$bot" upstream "$tmp/outage.log" >/dev/null || fail "a registry's 503 is no outage"
# the candidate's own answers, local addresses, digests and curl outside a RUN step are none
cat > "$tmp/outage.log" <<'EOF'
- **ml-pytorch-2.15-http** [verify]: HTTP 500
- **xaas-python-3.16-http** [ready]: error: 503 Service Unavailable
Error: failed to call http://172.18.0.5/fn: 502 Bad Gateway
Error: failed to call https://127.0.0.1:8443/fn: 502 Bad Gateway
Error: failed to call https://10.96.0.1/api: 503
Error: failed to push https://zot.runr-e2e.svc/v2/x: 503
Error: failed to call https://fn.127.0.0.1.nip.io/: 504
ERROR: failed to push ghcr.io/x@sha256:ee7421c3504dfc5d009f71 https://ghcr.io/v2/x: unauthorized
  | curl: (22) The requested URL returned error: 503
https://github.com/x/y/releases/download/v1/z.tar.gz: no answer after its retries, the release asset through the GitHub API instead
EOF
out="$(bash "$bot" upstream "$tmp/outage.log")" && fail "not an outage: ${out}"
bash "$bot" upstream "$tmp/no-such.log" >/dev/null && fail "a log that is not there"
# the registry inside RunR's Kind cluster (run 43020609005, maven 3.10.0): every failed case of the
# e2e's summary failed on it, so the suite is an outage; one case that failed on its own is none
flake='  ✗ xaas-java-25.0-http [version]: Build failed: error building image: unable to complete operation after 0 attempts, last error: GET http://10.96.189.218:5000/v2/ghcr.io/brf-tech/runr/candidates/exec-java/manifests/sha256:c50468b110658e86979291c0595d1f11aecab266c833bac54abf120115b96754: MANIFEST_UNKNOWN: synchronization failed'
summary() { printf '  ✗ [1/9] xaas-java-25.0-http — build: Build failed\n  ✓ [2/9] xaas-java-25.0-schedule (29.3s)\n\n  Passed: 20/21  Failed: 1\n\n── Failures ──\n'; printf '%s\n' "$@"; printf '\n── Slowest ──\n  1. rt-c-http  44.1s\n'; }
summary "$flake" > "$tmp/outage.log"
[ "$(bash "$bot" upstream "$tmp/outage.log")" = "$flake" ] || fail "the e2e cluster's registry is no outage: $(bash "$bot" upstream "$tmp/outage.log")"
summary "$flake" '  ✗ xaas-java-25.0-schedule [build]: Build failed: Main.java:3: error: cannot find symbol' > "$tmp/outage.log"
out="$(bash "$bot" upstream "$tmp/outage.log")" && fail "a compile error next to the registry's flake: ${out}"
summary '  ✗ xaas-java-25.0-http [verify]: HTTP 500 from http://10.96.2.210/fn' > "$tmp/outage.log"
out="$(bash "$bot" upstream "$tmp/outage.log")" && fail "the candidate's own answer: ${out}"
summary '  ✗ xaas-java-25.0-http [version]: Build failed: GET http://10.96.189.218:5000/v2/x/manifests/y: UNAUTHORIZED: authentication required' > "$tmp/outage.log"
out="$(bash "$bot" upstream "$tmp/outage.log")" && fail "a registry that refuses: ${out}"
# the summary decides: an upstream 5xx earlier in the log does not make a failed case an outage
{ echo 'Error: failed to fetch https://github.com/x/y.tgz : 504 Gateway Timeout'; summary '  ✗ faas-java-25.0-http [ready]: timed out'; } > "$tmp/outage.log"
out="$(bash "$bot" upstream "$tmp/outage.log")" && fail "a failed case next to an earlier 504: ${out}"
echo "ok - an outage: an upstream server's 5xx on a line that failed, the e2e cluster's registry for every failed case; never the candidate's answer, a local address or a case that failed on its own"

# --- landing ----------------------------------------------------------------------------------------
# the bot's identity on main (lang-test.yml): Burak's, its commits marked by their trailer
bot_name="Burak Faruk ŞAHİN" bot_email="19393636+brkfun@users.noreply.github.com"
bot_id="${bot_name} <${bot_email}>"
origin="$tmp/origin.git"
git init -q --bare -b main "$origin"
work="$tmp/work"
git init -q -b main "$work"
mkdir -p "$work/runtimes"
for rt in python bun java php pytorch wasm-exec wasm-go wasm-rust; do cp -r "$here/runtimes/$rt" "$work/runtimes/"; done
cp -r "$here/ci" "$here/lib" "$work/"
tested_fixture python > "$work/runtimes/python/tested-versions"
tested_fixture bun "1.4 1.4.4" > "$work/runtimes/bun/tested-versions"
no_lifecycle "$here/runtimes/bun/runtime.yaml" > "$work/runtimes/bun/runtime.yaml"
no_lifecycle "$here/runtimes/php/runtime.yaml" > "$work/runtimes/php/runtime.yaml"
(cd "$work" && git add -A && git commit -q -m base && git remote add origin "$origin" && git push -q origin main)
tested="$(git -C "$work" rev-parse HEAD)"
dir="$tmp/lang"
mkdir -p "$dir/results" "$dir/pins"
# maven: the second chance after an upstream outage, green; zig: an upstream outage in the build;
# rust: its second one in a row, in RunR's suite; wasm-tools: a red build whose step printed nothing
cat > "$dir/tests.json" <<EOF
[{"row": "python-3.16.0", "kind": "language", "runtime": "python", "version": "3.16", "full": "3.16.0", "key": "python-3.16", "suites": ["test"]},
 {"row": "python-3.13.10", "kind": "language", "runtime": "python", "version": "3.13", "full": "3.13.10", "key": "python-3.13", "suites": ["test"]},
 {"row": "nodejs-24.23.0", "kind": "language", "runtime": "nodejs", "version": "24.23", "full": "24.23.0", "key": "nodejs-24.23", "suites": ["test"]},
 {"row": "pytorch-${torch_new}", "kind": "ml", "runtime": "pytorch", "version": "${torch_new%.*}", "full": "${torch_new}", "key": "pytorch", "suites": ["test-ml"]},
 {"row": "tinygo-${tinygo_new}", "kind": "wasm", "runtime": "tinygo", "version": "${tinygo_new}", "full": "${tinygo_new}", "key": "wasm-tinygo", "suites": ["test-images"]},
 {"row": "bun-1.5.0", "kind": "language", "runtime": "bun", "version": "1.5", "full": "1.5.0", "key": "bun-1.5", "suites": ["test"]},
 {"row": "maven-${maven_new}", "kind": "tool", "runtime": "maven", "version": "${maven_new}", "full": "${maven_new}", "key": "java-maven", "suites": ["test"], "outage": true},
 {"row": "zig-${zig_new}", "kind": "wasm", "runtime": "zig", "version": "${zig_new}", "full": "${zig_new}", "key": "wasm-zig", "suites": ["test-images"], "outage": false},
 {"row": "rust-1.99.1", "kind": "wasm", "runtime": "rust", "version": "1.99.1", "full": "1.99.1", "key": "wasm-rust", "suites": ["test-wasm"], "outage": true},
 {"row": "wasm-tools-1.263.0", "kind": "wasm", "runtime": "wasm-tools", "version": "1.263.0", "full": "1.263.0", "key": "wasm-wasm-tools", "suites": ["test-images"]},
 {"row": "pytorch-2.16.0", "kind": "ml", "runtime": "pytorch", "version": "2.16", "full": "2.16.0", "key": "pytorch-held", "suites": ["test-ml"]}]
EOF
# python 3.10 past its end of life, archived; go 1.25, whose registry step fails
cat > "$dir/archive.json" <<'EOF'
[{"row": "python-3.10-eol", "runtime": "python", "version": "3.10", "eol": "2026-10-01"},
 {"row": "go-1.25-eol", "runtime": "go", "version": "1.25", "eol": "2026-08-19"}]
EOF
# php 8.2: its end of life near, deprecated (the manifest without a lifecycle entry of it)
echo '[{"row": "php-8.2-eol", "runtime": "php", "version": "8.2", "eol": "2026-12-31"}]' > "$dir/deprecate.json"
# the registry's side (eol_archive_image of lib/eol.sh, tested by test/eol_test.sh): the digest the
# floating tag named, kept as eol-<version>
cat > "$tmp/archive-image" <<'EOF'
#!/usr/bin/env bash
[ "$1" = python ] || { echo "the registry refused exec-$1:$2" >&2; exit 1; }
printf 'sha256:%064d\n' 7
EOF
chmod +x "$tmp/archive-image"
result() { mkdir -p "$dir/results/lang-result-$1"; echo "$2" > "$dir/results/lang-result-$1/status"; echo "$tested" > "$dir/results/lang-result-$1/sha"; echo "the end of the $1 log" > "$dir/results/lang-result-$1/tail.txt"; }
result python-3.16-build success
echo "ghcr.io/brf-tech/runr/candidates/exec-python@sha256:$(printf '%064d' 3)" > "$dir/results/lang-result-python-3.16-build/image"
printf '3.13\n3.15\n' > "$dir/results/lang-result-python-3.16-build/published"
result python-3.16-e2e-test success
result python-3.13-build success
result python-3.13-e2e-test failure
printf '%s\n' '── Failures ──' '  ✗ xaas-python-3.13-http [ready]: Timeout (300s)' '  ✗ faas-python-3.13-http [version]: Build failed: error building image' '' '── Slowest ──' \
  >> "$dir/results/lang-result-python-3.13-e2e-test/tail.txt"
# nodejs: built, but its e2e reported nothing (the job was cancelled)
result nodejs-24.23-build success
result pytorch-build success
(cd "$work" && sed -i "s/^torch==.*/torch==${torch_new}/" runtimes/pytorch/requirements-torch.txt && git diff > "$dir/results/lang-result-pytorch-build/pin.patch" && git checkout -q -- .)
echo "torch ${torch_new}, torchvision 0.30.0" > "$dir/results/lang-result-pytorch-build/pin"
# RunR's last release before its ML case: the suite is skipped, the build decides
mkdir -p "$dir/results/lang-result-pytorch-e2e-test-ml"
echo skipped > "$dir/results/lang-result-pytorch-e2e-test-ml/status"
echo "RunR v0.6.7 has no ML case yet (test:e2e --ml): it comes with its next release" > "$dir/results/lang-result-pytorch-e2e-test-ml/reason"
# tinygo: the build job's bump, as lang-test.yml runs it
result wasm-tinygo-build success
(cd "$work" && bash ci/lang-bot.sh wasm-bump tinygo "$tinygo_new" > "$tmp/bump.json" && git diff > "$dir/results/lang-result-wasm-tinygo-build/pin.patch" && git checkout -q -- .)
jq -r .pin "$tmp/bump.json" > "$dir/results/lang-result-wasm-tinygo-build/pin"
jq -r '.images | join(" ")' "$tmp/bump.json" > "$dir/results/lang-result-wasm-tinygo-build/images"
result wasm-tinygo-e2e-test-images success
# bun 1.5: a new minor (1.4 is published) of a release RunR's last release does not offer yet
result bun-1.5-build success
echo "ghcr.io/brf-tech/runr/candidates/exec-bun@sha256:$(printf '%064d' 4)" > "$dir/results/lang-result-bun-1.5-build/image"
printf '1.4\n' > "$dir/results/lang-result-bun-1.5-build/published"
mkdir -p "$dir/results/lang-result-bun-1.5-e2e-test"
echo skipped > "$dir/results/lang-result-bun-1.5-e2e-test/status"
echo "RunR v0.6.7 has no bun runtime yet: it comes with its next release" > "$dir/results/lang-result-bun-1.5-e2e-test/reason"
# maven: the build job's bump, as lang-test.yml runs it
result java-maven-build success
(cd "$work" && bash ci/lang-bot.sh tool-bump maven "$maven_new" > "$tmp/bump.json" && git diff > "$dir/results/lang-result-java-maven-build/pin.patch" && git checkout -q -- .)
jq -r .pin "$tmp/bump.json" > "$dir/results/lang-result-java-maven-build/pin"
jq -r '.images | join(" ")' "$tmp/bump.json" > "$dir/results/lang-result-java-maven-build/images"
result java-maven-e2e-test success
# zig: wasi-sdk's download gave 504 in the build (lang-bot.sh upstream found it); no e2e ran
result wasm-zig-build failure
echo "#10 28.19 download failed: https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-34/wasi-sdk-34.0-x86_64-linux.tar.gz (HTTP 504)" > "$dir/results/lang-result-wasm-zig-build/upstream"
result wasm-zig-e2e-test-images failure
# rust: helm's chart gave 504 in RunR's e2e, which ran once more and hit it again; the run before
# was an outage too
result wasm-rust-build success
echo wasm-rust > "$dir/results/lang-result-wasm-rust-build/images"
result wasm-rust-e2e-test-wasm failure
echo "Error: failed to fetch https://github.com/project-zot/helm-charts/releases/download/zot-0.1.130/zot-0.1.130.tgz : 504 Gateway Timeout" \
  | tee "$dir/results/lang-result-wasm-rust-e2e-test-wasm/upstream" > "$dir/results/lang-result-wasm-rust-e2e-test-wasm/retried"
# wasm-tools: a red build whose failed step printed nothing into the log
result wasm-wasm-tools-build failure
: > "$dir/results/lang-result-wasm-wasm-tools-build/tail.txt"
# pytorch 2.16.0: its bump held it (no wheel for the -gpu image's CUDA); its e2e skipped
result pytorch-held-build held
echo "held: no cu126 wheel of torch 2.16.0 (https://download.pytorch.org/whl/cu126/torch/, the -gpu image's index); CPU and GPU stay on torch ${torch_old}" > "$dir/results/lang-result-pytorch-held-build/held"
mkdir -p "$dir/results/lang-result-pytorch-held-e2e-test-ml"
echo skipped > "$dir/results/lang-result-pytorch-held-e2e-test-ml/status"
echo "RunR v0.6.7 has no bun runtime yet: its next release brings it and discovers its versions in the registry, nothing to move" > "$dir/pins/bun"
echo "a tool inside the image, which RunR v0.6.7 does not pin: nothing to move" > "$dir/pins/maven"
echo "pins no version of python: it discovers them in the registry, nothing to move" > "$dir/pins/python"
echo "the images keep their version, which RunR v0.6.7 pins (WASM_RUNTIME_VERSION): nothing to move" > "$dir/pins/tinygo"
(cd "$work" && LANG_TODAY=2026-11-07 LANG_BOT_NAME="$bot_name" LANG_BOT_EMAIL="$bot_email" LANG_ARCHIVE_IMAGE="$tmp/archive-image" bash ci/lang-bot.sh land "$dir" https://example.test/run/9) > "$tmp/out" 2>&1 \
  || fail "land: $(cat "$tmp/out")"
log="$(git --git-dir="$origin" log --format='%an <%ae>|%cn <%ce>|%s' main)"
[ "$(head -n 8 <<<"$log")" = "${bot_id}|${bot_id}|chore(php): php 8.2 deprecated, end of life 2026-12-31
${bot_id}|${bot_id}|chore(python): python 3.10 archived, end of life 2026-10-01
${bot_id}|${bot_id}|fix(java): maven ${maven_new} (was ${maven_old})
${bot_id}|${bot_id}|feat(bun): bun 1.5 (1.5.0)
${bot_id}|${bot_id}|fix(wasm): tinygo ${tinygo_new} (was ${tinygo_old})
${bot_id}|${bot_id}|fix(pytorch): torch ${torch_new}, torchvision 0.30.0
${bot_id}|${bot_id}|feat(python): python 3.16 (3.16.0)
someone <someone@example.test>|someone <someone@example.test>|base" ] || fail "main: ${log}"
# each of the bot's commits says it is the bot's: RunR-Lang-Bot: <name> <version>
[ "$(git --git-dir="$origin" log -7 --format='%(trailers:key=RunR-Lang-Bot,valueonly,separator=%x2C)' main | grep -v '^$')" = "php 8.2
python 3.10
maven ${maven_new}
bun 1.5.0
tinygo ${tinygo_new}
pytorch ${torch_new}
python 3.16.0" ] || fail "the trailers: $(git --git-dir="$origin" log -5 --format=%B main)"
[ "$(git --git-dir="$origin" show main:runtimes/python/tested-versions | grep -v '^#')" = "3.16 3.16.0" ] || fail "main's tested-versions"
# python 3.10: archived on main (the record, its end of life for RunR)
[ "$(git --git-dir="$origin" show main:runtimes/python/archived-versions | grep -v '^#')" = "3.10 2026-10-01 $(printf 'sha256:%064d' 7)" ] \
  && git --git-dir="$origin" show main:runtimes/python/runtime.yaml | grep -qxF '    "3.10": {eol: "2026-10-01"}' || fail "main's python 3.10 archive"
git --git-dir="$origin" show main:runtimes/pytorch/requirements-torch.txt | grep -qxF "torch==${torch_new}" || fail "main's torch pin"
git --git-dir="$origin" show main:runtimes/wasm-go/Dockerfile | grep -qxF "ARG TINYGO_VERSION=${tinygo_new}" && git --git-dir="$origin" show main:lib/mirror.sh | grep -qF "\"tinygo:${tinygo_new}|tinygo/tinygo:${tinygo_new}\"" \
  || fail "main's tinygo"
git --git-dir="$origin" log -1 --format=%b --grep='^fix(wasm)' main | grep -qF "RunR's e2e (test-images) on the candidate images" \
  || fail "the toolchain commit: $(git --git-dir="$origin" log -1 --format=%b --grep='^fix(wasm)' main)"
# bun 1.5: tested, and 1.4 deprecated with a sunset 13 weeks later
[ "$(git --git-dir="$origin" show main:runtimes/bun/tested-versions | grep -v '^#')" = "1.4 1.4.4
1.5 1.5.0" ] || fail "main's bun tested-versions: $(git --git-dir="$origin" show main:runtimes/bun/tested-versions)"
git --git-dir="$origin" show main:runtimes/bun/runtime.yaml | grep -qxF '    "1.4": {deprecated: "2026-11-07", sunset: "2027-02-06"}' \
  || fail "main's bun lifecycle: $(git --git-dir="$origin" show main:runtimes/bun/runtime.yaml)"
git --git-dir="$origin" log -1 --format=%b --grep='^feat(bun)' main | tr '\n' ' ' | grep -qF 'versionDiscovery.lifecycle deprecates 1.4: deprecated 2026-11-07, sunset 2027-02-06' \
  || fail "the bun commit: $(git --git-dir="$origin" log -1 --format=%b --grep='^feat(bun)' main)"
# maven: the pin and its checksum
git --git-dir="$origin" show main:runtimes/java/Dockerfile | grep -qxF "ARG MAVEN_VERSION=${maven_new}" \
  && git --git-dir="$origin" show main:runtimes/java/Dockerfile | grep -qxF "ARG MAVEN_SHA512=$(sha512 "maven ${maven_new}")" || fail "main's maven"
[ "$(git --git-dir="$origin" for-each-ref --format='%(refname)')" = refs/heads/main ] || fail "other refs pushed"
actions="$(cat "$dir/actions")"
# row KEY STATE: the action of a row (its note after it)
has_row() { grep -qF "$(printf 'row\t%s\t%s\t' "$1" "$2")" <<<"$actions"; }
note_of() { awk -F '\t' -v k="$1" '$1 == "row" && $2 == k { print $4 }' <<<"$actions"; }
has_row python-3.16.0 published && [[ "$(note_of python-3.16.0)" == "main $(git --git-dir="$origin" rev-parse main~6 | cut -c1-12); the publish workflow publishes python" ]] \
  || fail "green: ${actions}"
# the actions are rows and the one publish, nothing for an issue of its own
[ -z "$(grep -vE "$(printf '^(row|publish)\t')" <<<"$actions")" ] || fail "other actions: ${actions}"
# one publish, the last action, for main as the run left it: every image the landed tests touched,
# once, in the order they landed (python, pytorch, tinygo's wasm-exec and wasm-go, bun, maven's java,
# the deprecated php's catalog)
[ "$(grep -c "$(printf '^publish\t')" <<<"$actions")" = 1 ] && [ "$(tail -n 1 <<<"$actions")" = "$(printf 'publish\tpython,pytorch,wasm-exec,wasm-go,bun,java,php')" ] \
  || fail "one publish of the landed images: ${actions}"
# python 3.13: red, its row names RunR's failed cases, its report has the end of the log
has_row python-3.13.10 "needs attention" && [ "$(note_of python-3.13.10)" = "e2e-test: failed: xaas-python-3.13-http [ready], faas-python-3.13-http [version]" ] || fail "red: ${actions}"
grep -qF 'the end of the python-3.13-e2e-test log' "$dir/comments/python-3.13.10.md" || fail "red: the log: $(cat "$dir/comments/python-3.13.10.md")"
grep -qF 'nothing to move' "$dir/comments/python-3.16.0.md" || fail "green: RunR's pins: $(cat "$dir/comments/python-3.16.0.md")"
has_row nodejs-24.23.0 "needs attention" && [ "$(note_of nodejs-24.23.0)" = "e2e-test: no log (the job did not get that far)" ] \
  && grep -qF 'test` on the candidate: no result' "$dir/comments/nodejs-24.23.0.md" || fail "no e2e result: ${actions} $(cat "$dir/comments/nodejs-24.23.0.md" 2>/dev/null)"
grep -qF 'test-ml` on the candidate: skipped (RunR v0.6.7 has no ML case yet' "$dir/comments/pytorch-${torch_new}.md" || fail "ml: the skipped suite: $(cat "$dir/comments/pytorch-${torch_new}.md")"
has_row "tinygo-${tinygo_new}" published || fail "wasm: ${actions}"
grep -qF 'test-images` on the candidate: success' "$dir/comments/tinygo-${tinygo_new}.md" && grep -qF 'WASM_RUNTIME_VERSION' "$dir/comments/tinygo-${tinygo_new}.md" || fail "wasm: the report: $(cat "$dir/comments/tinygo-${tinygo_new}.md")"
has_row bun-1.5.0 published && [[ "$(note_of bun-1.5.0)" == *"; deprecates 1.4: deprecated 2026-11-07, sunset 2027-02-06" ]] || fail "bun: ${actions}"
grep -qF 'test` on the candidate: skipped (RunR v0.6.7 has no bun runtime yet' "$dir/comments/bun-1.5.0.md" && grep -qF 'deprecates 1.4: deprecated 2026-11-07, sunset 2027-02-06' "$dir/comments/bun-1.5.0.md" \
  || fail "bun: the report: $(cat "$dir/comments/bun-1.5.0.md")"
# maven passed on its second chance
has_row "maven-${maven_new}" published || fail "maven: ${actions}"
# python 3.10: archived, its row says where; go 1.25: its registry refused, a person looks
has_row python-3.10-eol archived && [[ "$(note_of python-3.10-eol)" == "ghcr.io/brf-tech/runr/exec-python:eol-3.10 (sha256:000000000000…), the floating tag gone; main "* ]] \
  && grep -qF '**Archived: python 3.10** (end of life 2026-10-01)' "$dir/comments/python-3.10-eol.md" && grep -qF "exec-python:eol-3.10" "$dir/comments/python-3.10-eol.md" \
  || fail "the archive's row: ${actions} $(cat "$dir/comments/python-3.10-eol.md")"
has_row go-1.25-eol "needs attention" && grep -qF 'the bot could not archive go 1.25' "$dir/comments/go-1.25-eol.md" \
  && grep -qF 'the registry refused exec-go:1.25' "$dir/comments/go-1.25-eol.md" || fail "a failed archive: ${actions} $(cat "$dir/comments/go-1.25-eol.md" 2>/dev/null)"
# pytorch 2.16.0: held with its reason, nobody asked
has_row pytorch-2.16.0 held && [[ "$(note_of pytorch-2.16.0)" == "held: no cu126 wheel of torch 2.16.0 "* ]] \
  && grep -qF "**Held: pytorch 2.16.0** — held: no cu126 wheel of torch 2.16.0" "$dir/comments/pytorch-2.16.0.md" && grep -qF "CPU and GPU stay on torch ${torch_old}" "$dir/comments/pytorch-2.16.0.md" \
  || fail "the held one: ${actions} $(cat "$dir/comments/pytorch-2.16.0.md" 2>/dev/null)"
# zig: an outage, nobody is asked; the next run tests it again
has_row "zig-${zig_new}" "upstream outage" && [[ "$(note_of "zig-${zig_new}")" == "an outage, the next run tests it again: build: #10 28.19 download failed: https://github.com/WebAssembly/wasi-sdk/"* ]] \
  || fail "the outage: ${actions}"
grep -qF '**Outage: zig' "$dir/comments/zig-${zig_new}.md" && grep -qF 'wasi-sdk-34.0-x86_64-linux.tar.gz (HTTP 504)' "$dir/comments/zig-${zig_new}.md" \
  && grep -qF 'test-images` on the candidate: not run (the build failed)' "$dir/comments/zig-${zig_new}.md" || fail "the outage's report: $(cat "$dir/comments/zig-${zig_new}.md")"
# rust: the second outage in a row asks a person
has_row rust-1.99.1 "needs attention" && [[ "$(note_of rust-1.99.1)" == "an outage the second run in a row: e2e-test-wasm: "* ]] || fail "a second outage: ${actions}"
grep -qF 'the second run in a row' "$dir/comments/rust-1.99.1.md" && grep -qF 'test-wasm` on the candidate: failure (run once more after an outage) (an outage)' "$dir/comments/rust-1.99.1.md" \
  || fail "a second outage's report: $(cat "$dir/comments/rust-1.99.1.md")"
# wasm-tools: red, its row and its report say the log is empty instead of an empty block
has_row wasm-tools-1.263.0 "needs attention" && [ "$(note_of wasm-tools-1.263.0)" = "build: the log is empty" ] \
  && grep -qF 'the log is empty' "$dir/comments/wasm-tools-1.263.0.md" || fail "an empty log: ${actions} $(cat "$dir/comments/wasm-tools-1.263.0.md")"
# php 8.2: deprecated on main, its sunset the end of life; its row held until then
git --git-dir="$origin" show main:runtimes/php/runtime.yaml | grep -qxF '    "8.2": {deprecated: "2026-11-07", sunset: "2026-12-31"}' \
  || fail "main's php lifecycle: $(git --git-dir="$origin" show main:runtimes/php/runtime.yaml | sed -n '/^versionDiscovery/,/^handler/p')"
has_row php-8.2-eol held && [[ "$(note_of php-8.2-eol)" == "deprecated in the catalog from 2026-11-07, sunset 2026-12-31; main "*"; the bot archives the version after its end of life" ]] \
  && grep -qF '**Deprecated: php 8.2** (end of life 2026-12-31)' "$dir/comments/php-8.2-eol.md" || fail "the deprecation: ${actions} $(cat "$dir/comments/php-8.2-eol.md" 2>/dev/null)"
# a row's note is one line
[ "$(grep -c "$(printf '^row\t')" <<<"$actions")" = 14 ] || fail "14 rows: ${actions}"
for c in "$dir"/comments/*.md; do
  if awk 'prev == "```" && $0 == "```" { found = 1 } { prev = $0 } END { exit !found }' "$c"; then fail "an empty block in $(basename "$c"): $(cat "$c")"; fi
done
echo "ok - landing: green versions, tool and ML pins and toolchains on main as fast-forwards with the bot's identity and their publish, their rows published, a new Bun minor deprecating the one before, a suite or runtime RunR has not yet skipped, a red one or one without a result needs attention with what failed (never an empty log), an upstream outage tested again by the next run, the second in a row needs attention"

# main changed the runtime since the tested commit: left for the next run
(cd "$work" && git fetch -q origin && git checkout -q --detach origin/main && echo "# changed" >> runtimes/python/Dockerfile && git commit -q -am "python: a change" && git push -q origin HEAD:refs/heads/main)
echo '[]' > "$dir/archive.json"
# php 8.2 deprecated already (main has its lifecycle entry): its row held, nothing committed
echo '[{"row": "php-8.2-eol", "runtime": "php", "version": "8.2", "eol": "2026-12-31"}]' > "$dir/deprecate.json"
cat > "$dir/tests.json" <<'EOF'
[{"row": "python-3.17.0", "kind": "language", "runtime": "python", "version": "3.17", "full": "3.17.0", "key": "python-3.17", "suites": ["test"]}]
EOF
result python-3.17-build success
result python-3.17-e2e-test success
before="$(git --git-dir="$origin" rev-parse main)"
(cd "$work" && LANG_BOT_NAME=b LANG_BOT_EMAIL=b@example.test bash ci/lang-bot.sh land "$dir" https://example.test/run/10) > "$tmp/out" 2>&1 || fail "land: $(cat "$tmp/out")"
[ "$(git --git-dir="$origin" rev-parse main)" = "$before" ] || fail "committed on a main whose runtime changed"
grep -qF 'main changed `runtimes/python/`' "$dir/comments/python-3.17.0.md" && grep -qF "$(printf 'row\tpython-3.17.0\tnew\tpassed on ')" "$dir/actions" \
  || fail "the report: $(cat "$dir/comments/python-3.17.0.md" "$dir/actions")"
grep -q "$(printf '^publish\t')" "$dir/actions" && fail "a publish with nothing landed: $(cat "$dir/actions")"
grep -qF "$(printf 'row\tphp-8.2-eol\theld\tdeprecated in the catalog already')" "$dir/actions" || fail "deprecated again: $(cat "$dir/actions")"
echo "ok - a version whose runtime changed on main since the tested commit is left for the next run"

# --- several green toolchains of one run, all on one base (run 43020609005) -----------------------
# rust, spin, tinygo, wasm-tools and zig, each bumped on the same main by its build job: they land
# one after the other; a patch the landings before it moved the lines around (tinygo's mirror line
# after rust's, zig's ARGs after wasm-tools') is made again on the new main and committed when it
# changes the same lines
wt_old="$(arg_in wasm-exec WASM_TOOLS_VERSION)" wt_new="$(next "$(arg_in wasm-exec WASM_TOOLS_VERSION)")"
wt_asset() { echo "https://github.com/bytecodealliance/wasm-tools/releases/download/v$1/wasm-tools-$1-$2-linux.tar.gz"; }
fx "$(wt_asset "$wt_new" x86_64)" 'wasm-tools amd64'
fx "$(wt_asset "$wt_new" aarch64)" 'wasm-tools arm64'
# zig's checksums of this release alone (never the checkout's: its patch changes them, so the
# landing of wasm-tools moves the lines after them)
zig_index="{\"${zig_new}\": {\"x86_64-linux\": {\"shasum\": \"$(sum "zig ${zig_new} amd64")\"}, \"aarch64-linux\": {\"shasum\": \"$(sum "zig ${zig_new} arm64")\"}}}"
fx https://ziglang.org/download/index.json "$zig_index"
# combo NAME [EXTRA_TEST_JSON] — a main with the WebAssembly images ($tmp/NAME.git), the five bumps
# made on it as the build jobs make them, their results green ($tmp/NAME-lang); EXTRA_TEST_JSON goes
# after the third
combo() {
  corigin="$tmp/$1.git" cwork="$tmp/$1" cdir="$tmp/$1-lang"
  git init -q --bare -b main "$corigin"
  git init -q -b main "$cwork"
  mkdir -p "$cwork/runtimes" "$cdir/results" "$cdir/pins"
  for rt in wasm-exec wasm-go wasm-js wasm-python wasm-rust; do cp -r "$here/runtimes/$rt" "$cwork/runtimes/"; done
  cp -r "$here/ci" "$here/lib" "$cwork/"
  (cd "$cwork" && git add -A && git commit -q -m base && git remote add origin "$corigin" && git push -q origin main)
  ctested="$(git -C "$cwork" rev-parse HEAD)"
  local spec tool ver suite key r n=0
  : > "$cdir/tests.lines"
  for spec in "rust ${new_rust} test-wasm" "spin ${spin_new} test-wasm" "tinygo ${tinygo_new} test-images" \
    "wasm-tools ${wt_new} test-images" "zig ${zig_new} test-images"; do
    read -r tool ver suite <<<"$spec"
    key="wasm-${tool}" r="$cdir/results/lang-result-wasm-${tool}-build"
    mkdir -p "$r" "$cdir/results/lang-result-${key}-e2e-${suite}"
    (cd "$cwork" && bash ci/lang-bot.sh wasm-bump "$tool" "$ver" > "$r/bump.json" && git diff > "$r/pin.patch" && git checkout -q -- .)
    jq -r .pin "$r/bump.json" > "$r/pin"
    jq -r '.images | join(" ")' "$r/bump.json" > "$r/images"
    echo success > "$r/status"; echo "$ctested" > "$r/sha"; echo "the end of the log" > "$r/tail.txt"
    echo success > "$cdir/results/lang-result-${key}-e2e-${suite}/status"
    jq -nc --arg r "$tool" --arg v "$ver" --arg k "$key" --arg s "$suite" \
      '{row: "\($r)-\($v)", kind: "wasm", runtime: $r, version: $v, full: $v, key: $k, suites: [$s]}' >> "$cdir/tests.lines"
    n=$((n + 1))
    if [ "$n" = 3 ] && [ -n "${2:-}" ]; then echo "$2" >> "$cdir/tests.lines"; fi
  done
  jq -s . "$cdir/tests.lines" > "$cdir/tests.json"
}
# what main should hold: the five bumps one after the other on the base
combo combo
cp -r "$cwork" "$tmp/combo-ref"
for spec in "rust ${new_rust}" "spin ${spin_new}" "tinygo ${tinygo_new}" "wasm-tools ${wt_new}" "zig ${zig_new}"; do
  read -r tool ver <<<"$spec"
  (cd "$tmp/combo-ref" && bash ci/lang-bot.sh wasm-bump "$tool" "$ver" >/dev/null) || fail "the reference's ${tool} bump"
done
(cd "$cwork" && LANG_BOT_NAME="$bot_name" LANG_BOT_EMAIL="$bot_email" bash ci/lang-bot.sh land "$cdir" https://example.test/run/11) > "$tmp/out" 2>&1 \
  || fail "land of the five: $(cat "$tmp/out")"
[ "$(git --git-dir="$corigin" log --format='%s' main)" = "fix(wasm): zig ${zig_new} (was ${zig_old})
fix(wasm): wasm-tools ${wt_new} (was ${wt_old})
fix(wasm): tinygo ${tinygo_new} (was ${tinygo_old})
fix(wasm): spin ${spin_new} (was ${spin_old})
fix(wasm): rust ${new_rust} (was ${old_rust})
base" ] || fail "the five on main: $(git --git-dir="$corigin" log --format='%s' main) $(cat "$tmp/out")"
for f in runtimes/wasm-exec/Dockerfile runtimes/wasm-go/Dockerfile runtimes/wasm-js/Dockerfile runtimes/wasm-python/Dockerfile runtimes/wasm-rust/Dockerfile lib/mirror.sh; do
  [ "$(git --git-dir="$corigin" show "main:$f")" = "$(cat "$tmp/combo-ref/$f")" ] || fail "main's ${f} is not the five bumps: $(git --git-dir="$corigin" diff "$ctested" main -- "$f")"
done
actions="$(cat "$cdir/actions")"
for r in "rust-${new_rust}" "spin-${spin_new}" "tinygo-${tinygo_new}" "wasm-tools-${wt_new}" "zig-${zig_new}"; do
  grep -qF "$(printf 'row\t%s\tpublished\t' "$r")" <<<"$actions" || fail "${r} not published: ${actions}"
done
grep -qF 'made again on main' "$cdir/comments/tinygo-${tinygo_new}.md" && git --git-dir="$corigin" log -1 --format=%B --grep="^fix(wasm): tinygo" main | tr '\n' ' ' | grep -qF 'Made again on main' \
  || fail "tinygo was not made again after rust's mirror line: $(cat "$cdir/comments/tinygo-${tinygo_new}.md")"
[ "$(git --git-dir="$corigin" log -5 --format='%an <%ae>|%(trailers:key=RunR-Lang-Bot,valueonly,separator=%x2C)' main | grep -c "^${bot_id}|[a-z-]* [0-9.]*$")" = 5 ] \
  || fail "the five commits' identity and trailer: $(git --git-dir="$corigin" log -5 --format='%an <%ae>|%B' main)"
# one publish for the five (run 43047649717 dispatched five of the same commit): their images once
[ "$(grep -c "$(printf '^publish\t')" <<<"$actions")" = 1 ] && [ "$(tail -n 1 <<<"$actions")" = "$(printf 'publish\twasm-rust,wasm-exec,wasm-go,wasm-js,wasm-python')" ] \
  || fail "one publish of the five: ${actions}"
echo "ok - five green toolchains of one base land one after the other, those whose lines moved made again on the new main: main holds the five bumps, published once"

# made again, zig's checksums are other ones (its index changed since the build): not committed, the
# next run tests it; a test the bot cannot land (its result has no tested commit) is reported and the
# others still land
combo combo2 '{"row": "spin-sdk-9.9.9", "kind": "wasm", "runtime": "spin-sdk", "version": "9.9.9", "full": "9.9.9", "key": "wasm-broken", "suites": []}'
mkdir -p "$cdir/results/lang-result-wasm-broken-build"
echo success > "$cdir/results/lang-result-wasm-broken-build/status"
echo wasm-python > "$cdir/results/lang-result-wasm-broken-build/images"
fx https://ziglang.org/download/index.json "{\"${zig_new}\": {\"x86_64-linux\": {\"shasum\": \"$(printf 'c%.0s' {1..64})\"}, \"aarch64-linux\": {\"shasum\": \"$(printf 'd%.0s' {1..64})\"}}}"
(cd "$cwork" && LANG_BOT_NAME="$bot_name" LANG_BOT_EMAIL="$bot_email" bash ci/lang-bot.sh land "$cdir" https://example.test/run/12) > "$tmp/out" 2>&1 \
  || fail "land with a broken one: $(cat "$tmp/out")"
fx https://ziglang.org/download/index.json "$zig_index"
[ "$(git --git-dir="$corigin" log --format='%s' main | head -n 4 | sed 's/ .*//' | paste -sd ' ' -)" = "fix(wasm): fix(wasm): fix(wasm): fix(wasm):" ] \
  && ! git --git-dir="$corigin" log --format='%s' main | grep -qF 'zig' || fail "zig with other checksums was committed: $(git --git-dir="$corigin" log --format='%s' main)"
actions="$(cat "$cdir/actions")"
grep -qF 'is not the change the bot tested' "$cdir/comments/zig-${zig_new}.md" && grep -qF "$(printf 'row\tzig-%s\tnew\tpassed, but made again' "$zig_new")" <<<"$actions" \
  || fail "zig made again otherwise: ${actions} $(cat "$cdir/comments/zig-${zig_new}.md" 2>/dev/null)"
grep -qF "$(printf 'row\tspin-sdk-9.9.9\tneeds attention\tthe bot could not land it')" <<<"$actions" && grep -qF 'the bot could not land spin-sdk 9.9.9' "$cdir/comments/spin-sdk-9.9.9.md" \
  || fail "the broken one: ${actions} $(cat "$cdir/comments/spin-sdk-9.9.9.md" 2>/dev/null)"
for r in "rust-${new_rust}" "spin-${spin_new}" "tinygo-${tinygo_new}" "wasm-tools-${wt_new}"; do grep -qF "$(printf 'row\t%s\tpublished\t' "$r")" <<<"$actions" || fail "${r} after the broken one: ${actions}"; done
# the one publish: the images of the four that landed (zig's wasm-exec through tinygo's and spin's)
[ "$(grep -c "$(printf '^publish\t')" <<<"$actions")" = 1 ] && [ "$(tail -n 1 <<<"$actions")" = "$(printf 'publish\twasm-rust,wasm-exec,wasm-go,wasm-js,wasm-python')" ] \
  || fail "one publish of the four: ${actions}"
[ -z "$(git -C "$cwork" status --porcelain)" ] || fail "the checkout is left dirty: $(git -C "$cwork" status --porcelain)"
echo "ok - a bump made again with other lines waits for the next run; a test the bot cannot land is reported, the others still land"
