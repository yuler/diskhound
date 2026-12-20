#!/usr/bin/env bash
set -euo pipefail

tasks=(
  "macos:dev"
  "macos:build"
  "macos:build:debug"
  "macos:test"
  "macos:clean"
  "macos:install"
  "macos:cli"
  "website:dev"
  "website:build"
  "website:clean"
  "build"
  "test"
  "clean"
)

if ! command -v gum >/dev/null 2>&1; then
  echo "error: gum is required for interactive menu. Install tools with: mise install" >&2
  exit 1
fi

choice="$(gum choose --header "Select a diskhound task:" "${tasks[@]}")"

if [[ -z "${choice}" ]]; then
  exit 0
fi

if [[ "${choice}" == "macos:cli" ]]; then
  args="$(gum input --placeholder "CLI args (e.g. status, history --hours 24)" || true)"
  # shellcheck disable=SC2086
  exec mise run macos:cli -- ${args}
fi

exec mise run "${choice}"
