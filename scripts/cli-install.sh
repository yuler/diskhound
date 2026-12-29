#!/usr/bin/env bash
# Build/download and switch ~/.local/bin/diskhound between local and prod binaries.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/scripts/lib/ui.sh"

REPO="${DISKHOUND_RELEASE_REPO:-yuler/diskhound}"
CLI_DIR="${ROOT_DIR}/cli"
MACOS_DIR="${ROOT_DIR}/macos"
BIN_NAME="diskhound"
LINK_DIR="${DISKHOUND_BIN_DIR:-${HOME}/.local/bin}"
LINK_PATH="${LINK_DIR}/${BIN_NAME}"
PROD_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/diskhound/prod"
PROD_BIN="${PROD_DIR}/${BIN_NAME}"

usage() {
  cat <<'EOF'
Usage: scripts/cli-install.sh <mode> [options]

Modes:
  local [--release]                    Build local CLI (debug by default) and symlink ~/.local/bin/diskhound
  prod [--update] [--version <tag>]    Download/cache production CLI from GitHub Releases and symlink ~/.local/bin/diskhound
  status                               Show active mode (local vs prod), target path, and version
EOF
}

cmd_local() {
  local config="debug"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --release) config="release"; shift ;;
      --debug) config="debug"; shift ;;
      -h|--help) usage; exit 0 ;;
      *) ui_err "Unknown argument for local: $1"; exit 1 ;;
    esac
  done

  cd "$CLI_DIR"
  if [[ "$config" == "release" ]]; then
    ui_spin "Building diskhound CLI (release)..." cargo build --release
    build_dir="${CLI_DIR}/target/release"
  else
    ui_spin "Building diskhound CLI (debug)..." cargo build
    build_dir="${CLI_DIR}/target/debug"
  fi

  local bin_path="${build_dir}/${BIN_NAME}"
  if [[ ! -x "$bin_path" ]]; then
    ui_err "Expected CLI binary not found at ${bin_path}"
    exit 1
  fi

  mkdir -p "$LINK_DIR"
  ln -sfn "$bin_path" "$LINK_PATH"
  ui_ok "Linked ${LINK_PATH} -> ${bin_path} (local ${config})"
}

resolve_tag() {
  local requested="$1"
  if [[ -n "$requested" ]]; then
    [[ "$requested" == v* ]] && printf '%s\n' "$requested" || printf 'v%s\n' "$requested"
    return
  fi
  if command -v gh >/dev/null 2>&1; then
    gh release view -R "$REPO" --json tagName --jq '.tagName'
  else
    curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])'
  fi
}

download_asset() {
  local tag="$1"
  local pattern="$2"
  local dest="$3"
  if command -v gh >/dev/null 2>&1; then
    gh release download "$tag" -R "$REPO" -p "$pattern" -D "$dest" --clobber
  else
    curl -fsSL -o "${dest}/${pattern}" \
      "https://github.com/${REPO}/releases/download/${tag}/${pattern}"
  fi
}

cmd_prod() {
  local force_update=0
  local requested_version=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --update) force_update=1; shift ;;
      --version)
        requested_version="${2:?missing value for --version}"
        force_update=1
        shift 2
        ;;
      -h|--help) usage; exit 0 ;;
      *) ui_err "Unknown argument for prod: $1"; exit 1 ;;
    esac
  done

  if [[ -x "$PROD_BIN" && "$force_update" -eq 0 ]]; then
    mkdir -p "$LINK_DIR"
    ln -sfn "$PROD_BIN" "$LINK_PATH"
    ui_ok "Linked ${LINK_PATH} -> ${PROD_BIN} (prod cached)"
    return 0
  fi

  ui_step "Resolving production CLI release from ${REPO}..."
  local release_tag
  release_tag="$(resolve_tag "$requested_version")"
  if [[ -z "$release_tag" ]]; then
    ui_err "No published release found for ${REPO}."
    exit 1
  fi
  local version="${release_tag#v}"
  local archive="diskhound-cli-${version}.tar.gz"

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir:-}"' EXIT

  ui_spin "Downloading ${archive} (${release_tag})..." download_asset "$release_tag" "$archive" "$tmp_dir"

  if ! download_asset "$release_tag" "SHA256SUMS" "$tmp_dir"; then
    ui_err "Could not download SHA256SUMS for ${release_tag}; refusing to install an unverified CLI."
    exit 1
  fi
  local expected actual
  expected="$(awk -v name="$archive" '$2 == name || $2 == "./" name { print $1; exit }' "$tmp_dir/SHA256SUMS")"
  if [[ -z "$expected" ]]; then
    ui_err "SHA256SUMS for ${release_tag} has no entry for ${archive}; refusing to install an unverified CLI."
    exit 1
  fi
  ui_step "Verifying SHA-256 checksum..."
  actual="$(shasum -a 256 "$tmp_dir/$archive" | awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    ui_err "Checksum mismatch for ${archive} (expected ${expected}, got ${actual})"
    exit 1
  fi

  mkdir -p "$PROD_DIR"
  tar -xzf "$tmp_dir/$archive" -C "$tmp_dir"
  if [[ ! -f "$tmp_dir/$BIN_NAME" ]]; then
    ui_err "Expected ${BIN_NAME} inside ${archive}"
    exit 1
  fi
  install -m 755 "$tmp_dir/$BIN_NAME" "$PROD_BIN"

  mkdir -p "$LINK_DIR"
  ln -sfn "$PROD_BIN" "$LINK_PATH"
  ui_ok "Installed ${release_tag} to ${PROD_BIN} and linked ${LINK_PATH}"
}

cmd_status() {
  if [[ ! -e "$LINK_PATH" && ! -L "$LINK_PATH" ]]; then
    ui_warn "${LINK_PATH} is not installed."
    printf '  mode    : not installed\n'
    printf '  path    : %s\n' "$LINK_PATH"
    return 0
  fi

  local mode="custom"
  local target="$LINK_PATH"
  if [[ -L "$LINK_PATH" ]]; then
    target="$(readlink "$LINK_PATH")"
    if [[ "$target" == "$PROD_BIN" ]]; then
      mode="prod (cached)"
    elif [[ "$target" == "${CLI_DIR}/target/release/"* || "$target" == "${MACOS_DIR}/.build/"*"/release/"* ]]; then
      mode="local (release)"
    elif [[ "$target" == "${CLI_DIR}/target/debug/"* || "$target" == "${MACOS_DIR}/.build/"*"/debug/"* ]]; then
      mode="local (debug)"
    elif [[ "$target" == "${ROOT_DIR}/"* ]]; then
      mode="local"
    fi
  else
    mode="custom (file)"
  fi

  local ver="unknown"
  if [[ -x "$LINK_PATH" ]]; then
    ver="$("$LINK_PATH" --version 2>/dev/null | head -n 1 || true)"
    [[ -z "$ver" ]] && ver="unknown"
  fi

  printf '  mode    : %s\n' "$mode"
  printf '  link    : %s\n' "$LINK_PATH"
  printf '  target  : %s\n' "$target"
  printf '  version : %s\n' "$ver"
}

mode="${1:-local}"
if [[ $# -gt 0 ]]; then
  shift
fi

case "$mode" in
  local) cmd_local "$@" ;;
  prod) cmd_prod "$@" ;;
  status) cmd_status "$@" ;;
  -h|--help) usage ;;
  *)
    ui_err "Unknown mode: $mode"
    usage >&2
    exit 1
    ;;
esac
