#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DESIGN_DIR="${REPO_ROOT}/design"
MACOS_RES_DIR="${REPO_ROOT}/macos/Resources"
WEB_PUBLIC_DIR="${REPO_ROOT}/website/public"

APP_ICON_SRC="${DESIGN_DIR}/app-icon.png"
MENUBAR_SRC="${DESIGN_DIR}/menubar-template.png"
FAVICON_SRC="${DESIGN_DIR}/favicon.png"
LOGO_MARK_SRC="${DESIGN_DIR}/logo-mark.png"

log_step() {
  if command -v gum >/dev/null 2>&1; then
    gum style --foreground 42 --bold "==> $*"
  else
    echo "==> $*"
  fi
}

for src in "${APP_ICON_SRC}" "${MENUBAR_SRC}" "${FAVICON_SRC}" "${LOGO_MARK_SRC}"; do
  if [[ ! -f "${src}" ]]; then
    echo "error: missing master asset: ${src}" >&2
    exit 1
  fi
done

mkdir -p "${MACOS_RES_DIR}" "${WEB_PUBLIC_DIR}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

# 1. macOS AppIcon.icns (all Apple HIG PNG-in-ICNS slots: 16..1024px)
log_step "Generating macos/Resources/AppIcon.icns..."
ICONSET_DIR="${TMP_DIR}/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

for size in 16 32 64 128 256 512 1024; do
  sips -s format png -z "${size}" "${size}" "${APP_ICON_SRC}" --out "${ICONSET_DIR}/${size}.png" >/dev/null
done

python3 - "${MACOS_RES_DIR}/AppIcon.icns" "${ICONSET_DIR}" <<'PY'
import os
import struct
import sys

out_path = sys.argv[1]
iconset_dir = sys.argv[2]

# Standard Apple ICNS PNG chunk types (1x and Retina @2x)
SLOTS = [
    (b"icp4", 16),    # 16x16 @1x
    (b"ic11", 32),    # 16x16 @2x
    (b"icp5", 32),    # 32x32 @1x
    (b"ic12", 64),    # 32x32 @2x
    (b"icp6", 64),    # 64x64 @1x
    (b"ic07", 128),   # 128x128 @1x
    (b"ic13", 256),   # 128x128 @2x
    (b"ic08", 256),   # 256x256 @1x
    (b"ic14", 512),   # 256x256 @2x
    (b"ic09", 512),   # 512x512 @1x
    (b"ic10", 1024),  # 512x512 @2x
]

chunks = bytearray()
for fourcc, size in SLOTS:
    with open(os.path.join(iconset_dir, f"{size}.png"), "rb") as f:
        data = f.read()
    chunks.extend(fourcc)
    chunks.extend(struct.pack(">I", 8 + len(data)))
    chunks.extend(data)

with open(out_path, "wb") as f:
    f.write(b"icns")
    f.write(struct.pack(">I", 8 + len(chunks)))
    f.write(chunks)
PY

# 2. macOS Menu Bar Template Icons (18pt @1x / @2x)
log_step "Generating macos/Resources/MenuBarIcon*.png..."
sips -s format png -z 18 18 "${MENUBAR_SRC}" --out "${MACOS_RES_DIR}/MenuBarIcon.png" >/dev/null
sips -s format png -z 36 36 "${MENUBAR_SRC}" --out "${MACOS_RES_DIR}/MenuBarIcon@2x.png" >/dev/null

# 3. Website Favicons & Touch Icons
log_step "Generating website/public/ favicons..."
sips -s format png -z 16 16   "${FAVICON_SRC}" --out "${WEB_PUBLIC_DIR}/favicon-16x16.png" >/dev/null
sips -s format png -z 32 32   "${FAVICON_SRC}" --out "${WEB_PUBLIC_DIR}/favicon-32x32.png" >/dev/null
sips -s format png -z 48 48   "${FAVICON_SRC}" --out "${TMP_DIR}/favicon-48x48.png" >/dev/null
sips -s format png -z 180 180 "${FAVICON_SRC}" --out "${WEB_PUBLIC_DIR}/apple-touch-icon.png" >/dev/null
sips -s format png -z 256 256 "${LOGO_MARK_SRC}" --out "${WEB_PUBLIC_DIR}/logo-mark.png" >/dev/null
sips -s format png -z 256 256 "${APP_ICON_SRC}" --out "${WEB_PUBLIC_DIR}/app-icon.png" >/dev/null

# Pack multi-size PNG-in-ICO (16x16, 32x32, 48x48) using Python stdlib only
python3 - "${WEB_PUBLIC_DIR}/favicon.ico" \
  "${WEB_PUBLIC_DIR}/favicon-16x16.png" \
  "${WEB_PUBLIC_DIR}/favicon-32x32.png" \
  "${TMP_DIR}/favicon-48x48.png" <<'PY'
import struct
import sys

out_path = sys.argv[1]
png_paths = sys.argv[2:]
images = []
for path in png_paths:
    with open(path, "rb") as f:
        data = f.read()
    w, h = struct.unpack(">II", data[16:24])
    images.append((w, h, data))

header = struct.pack("<HHH", 0, 1, len(images))
offset = 6 + 16 * len(images)
entries = []
for w, h, data in images:
    bw = 0 if w >= 256 else w
    bh = 0 if h >= 256 else h
    entries.append(struct.pack("<BBBBHHII", bw, bh, 0, 0, 1, 32, len(data), offset))
    offset += len(data)

with open(out_path, "wb") as f:
    f.write(header)
    for entry in entries:
        f.write(entry)
    for _, _, data in images:
        f.write(data)
PY

log_step "Synced all assets from design/ -> macos/Resources/ and website/public/."
