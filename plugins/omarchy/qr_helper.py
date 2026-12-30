#!/usr/bin/env python3
"""Render a QR code matrix as JSON rows of 0/1 for QML Canvas rendering.

Uses `qrencode` if installed, falling back to Python's `qrcode` library.
"""

import json
import shutil
import subprocess
import sys


def from_qrencode(text: str):
    exe = shutil.which("qrencode")
    if not exe:
        return None
    proc = subprocess.run(
        [exe, "-t", "ASCII", "-m", "1", "-o", "-", text],
        capture_output=True,
        text=True,
        timeout=5,
    )
    if proc.returncode != 0:
        return None
    rows = []
    for line in proc.stdout.splitlines():
        if not line:
            continue
        # qrencode ASCII uses '##' for dark modules and '  ' for light modules
        row = [1 if line[i : i + 2] == "##" else 0 for i in range(0, len(line), 2)]
        if row:
            rows.append(row)
    return rows if rows else None


def from_python_qrcode(text: str):
    try:
        import qrcode  # type: ignore
    except ImportError:
        return None
    qr = qrcode.QRCode(border=1)
    qr.add_data(text)
    qr.make(fit=True)
    return [[1 if cell else 0 for cell in row] for row in qr.get_matrix()]


def main() -> int:
    if len(sys.argv) < 2 or not sys.argv[1].strip():
        print(json.dumps({"ok": False, "error": "empty_input"}))
        return 1
    text = sys.argv[1].strip()
    rows = from_qrencode(text) or from_python_qrcode(text)
    if not rows:
        print(json.dumps({"ok": False, "error": "no_qr_backend"}))
        return 0
    print(json.dumps({"ok": True, "rows": rows}, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
