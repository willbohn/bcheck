#!/usr/bin/env bash
# One timed workload for bench/run.sh. Uses CORPUS and BCHECK from the environment.
set -euo pipefail

name=${1:?workload name}
CORPUS=${CORPUS:?CORPUS is required}
BCHECK=${BCHECK:?BCHECK is required}
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

mapfile -t JSON_FILES < <(find "$CORPUS/mixed" -type f -name '*.json' | sort)
mapfile -t TOML_FILES < <(find "$CORPUS/mixed" -type f -name '*.toml' | sort)
mapfile -t YAML_FILES < <(find "$CORPUS/mixed/deploy" -type f -name '*.yaml' | sort)
mapfile -t MD_FILES < <(find "$CORPUS/mixed/docs" -type f -name '*.md' | sort)
mapfile -t GHA_FILES < <(find "$CORPUS/mixed/.github/workflows" -type f -name '*.yml' | sort)
mapfile -t DOCKER_FILES < <(find "$CORPUS/mixed/docker" -type f -name 'Dockerfile' | sort)

run_prettier() {
  prettier --check --ignore-path /dev/null "${JSON_FILES[@]}"
}
run_taplo() {
  taplo fmt --check "${TOML_FILES[@]}"
}
run_yamllint() {
  yamllint -f parsable "${YAML_FILES[@]}"
}
run_markdown() {
  if command -v markdownlint-cli2 >/dev/null 2>&1; then
    markdownlint-cli2 --no-globs "${MD_FILES[@]}"
  else
    markdownlint "${MD_FILES[@]}"
  fi
}
run_actionlint() {
  actionlint "${GHA_FILES[@]}"
}
run_hadolint() {
  hadolint "${DOCKER_FILES[@]}"
}

case "$name" in
  bcheck-mixed)
    exec "$BCHECK" check --format compact "$CORPUS/mixed"
    ;;
  bcheck-json)
    exec "$BCHECK" check --format compact "$CORPUS/mixed/packages"
    ;;
  bcheck-toml)
    exec "$BCHECK" check --format compact "$CORPUS/mixed/crates"
    ;;
  bcheck-yaml)
    exec "$BCHECK" check --format compact "$CORPUS/mixed/deploy"
    ;;
  bcheck-markdown)
    exec "$BCHECK" check --format compact "$CORPUS/mixed/docs"
    ;;
  bcheck-gha)
    exec "$BCHECK" check --format compact "$CORPUS/mixed/.github/workflows"
    ;;
  bcheck-docker)
    exec "$BCHECK" check --format compact "$CORPUS/mixed/docker"
    ;;
  prettier-json)
    run_prettier
    ;;
  taplo-toml)
    run_taplo
    ;;
  yamllint-yaml)
    run_yamllint
    ;;
  markdownlint-md)
    run_markdown
    ;;
  actionlint-gha)
    run_actionlint
    ;;
  hadolint-docker)
    run_hadolint
    ;;
  combined)
    ran=0
    set +e
    if command -v prettier >/dev/null 2>&1; then
      run_prettier >/dev/null 2>&1
      ran=1
    fi
    if command -v taplo >/dev/null 2>&1; then
      run_taplo >/dev/null 2>&1
      ran=1
    fi
    if command -v yamllint >/dev/null 2>&1; then
      run_yamllint >/dev/null 2>&1
      ran=1
    fi
    if command -v markdownlint-cli2 >/dev/null 2>&1 || command -v markdownlint >/dev/null 2>&1; then
      run_markdown >/dev/null 2>&1
      ran=1
    fi
    if command -v actionlint >/dev/null 2>&1; then
      run_actionlint >/dev/null 2>&1
      ran=1
    fi
    if command -v hadolint >/dev/null 2>&1; then
      run_hadolint >/dev/null 2>&1
      ran=1
    fi
    set -e
    if [[ "$ran" -eq 0 ]]; then
      exit 127
    fi
    exit 0
    ;;
  *)
    echo "unknown workload: $name" >&2
    exit 2
    ;;
esac
