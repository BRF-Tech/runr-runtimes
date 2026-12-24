# cmd_build_blood — the build image of the Blood runtime (runtimes/blood):
# ghcr.io/brf-tech/runr/exec-blood:<version> for every version of its runtime.yaml. Blood publishes no
# image and is before 1.0, so there is nothing to discover: a version is Blood's full version, added by
# hand (README.md) with the checksums of its archives (runtimes/blood/checksums).
#
#   ci.sh blood                local single-platform build of every version, each smoke-tested
#   ci.sh blood --push         build + smoke test, then a multi-arch build + push (PLATFORMS)

# blood_versions — every `- version: "X.Y.Z"` of the runtime's runtime.yaml, one per line
blood_versions() {
  sed -nE 's/^[[:space:]]*-[[:space:]]*version:[[:space:]]*"?([^" ]+)"?[[:space:]]*$/\1/p' "$(runtime_dir blood)/runtime.yaml"
}

cmd_build_blood() {
  build_options "ci.sh blood" "$@" || return 1
  local push="$_push" smoke="$_smoke" dir versions version tag built=()
  if [ "${#_args[@]}" -gt 0 ]; then
    echo -e "${RED}unknown argument: ${_args[0]} (--push, --no-smoke)${NC}"
    return 1
  fi
  dir="$(runtime_dir blood)"
  versions="$(blood_versions)"
  if [ -z "$versions" ]; then
    echo -e "${RED}blood: no version in ${dir}/runtime.yaml${NC}"
    return 1
  fi

  echo -e "${BOLD}── Blood runtime build image ──${NC}"
  for version in $versions; do
    tag="${REGISTRY}/exec-blood:${version}"
    echo "==> Building ${tag}"
    do_build "$tag" "$dir" 0 --build-arg "BLOOD_VERSION=${version}" || return 1
    if [ "$smoke" = "1" ]; then
      runtime_smoke "$tag" blood "$version" || return 1
    fi
    built+=("${tag}|${dir}|--build-arg|BLOOD_VERSION=${version}")
    echo ""
  done

  if [ "$push" = "1" ]; then
    push_built "${built[@]}" || return 1
  fi
  echo -e "${GREEN}Done.${NC}"
}
