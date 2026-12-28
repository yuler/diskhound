#!/usr/bin/env python3
"""Unix-socket NDJSON event bridge for the Diskhound Omarchy Shell plugin.

Connects to diskhound daemon.sock, verifies liveness with ping, and streams
daemon broadcast events (tick, alert, spike, config_reloaded) as single-line
JSON messages on stdout:
  {"kind": "daemon", "connected": true}
  {"kind": "daemon", "connected": false, "error": "..."}
  {"kind": "event", "event": {...}}
"""

import json
import os
import signal
import socket
import sys
import time

MAX_LINE_BYTES = 256 * 1024

_running = True


def _handle_signal(signum, frame):
    global _running
    _running = False
    sys.exit(0)


def resolve_socket_path() -> str:
    env_runtime = os.environ.get("DISKHOUND_RUNTIME_DIR", "").strip()
    if env_runtime:
        return os.path.join(os.path.expanduser(env_runtime), "daemon.sock")

    xdg_runtime = os.environ.get("XDG_RUNTIME_DIR", "").strip()
    if xdg_runtime:
        return os.path.join(os.path.expanduser(xdg_runtime), "diskhound", "daemon.sock")

    return f"/tmp/diskhound-{os.geteuid()}/daemon.sock"


def emit(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def watch_loop() -> None:
    sock_path = resolve_socket_path()
    was_connected = None
    last_error = None
    backoff = 1.0

    while _running:
        sock = None
        try:
            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            sock.settimeout(5.0)
            sock.connect(sock_path)
            sock.sendall(b'{"cmd":"ping"}\n')
            sock.settimeout(None)

            fp = sock.makefile("rb")
            first = fp.readline(MAX_LINE_BYTES)
            if not first:
                raise ConnectionResetError("daemon closed connection")

            emit({"kind": "daemon", "connected": True})
            was_connected = True
            last_error = None
            backoff = 1.0

            while _running:
                raw = fp.readline(MAX_LINE_BYTES)
                if not raw:
                    break
                line = raw.decode("utf-8", errors="replace").strip()
                if not line:
                    continue
                try:
                    payload = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if isinstance(payload, dict) and payload.get("event") not in (None, "pong"):
                    emit({"kind": "event", "event": payload})
        except (FileNotFoundError, ConnectionRefusedError, BrokenPipeError, ConnectionResetError, OSError) as exc:
            err = "daemon_not_running"
            if was_connected is not False or last_error != err:
                emit({"kind": "daemon", "connected": False, "error": err, "detail": str(exc)})
                was_connected = False
                last_error = err
            time.sleep(backoff)
            backoff = min(backoff * 1.5, 5.0)
        except Exception as exc:
            err = str(exc) or "unknown_error"
            if was_connected is not False or last_error != err:
                emit({"kind": "daemon", "connected": False, "error": err})
                was_connected = False
                last_error = err
            time.sleep(backoff)
            backoff = min(backoff * 1.5, 5.0)
        finally:
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass


def main() -> int:
    signal.signal(signal.SIGTERM, _handle_signal)
    signal.signal(signal.SIGINT, _handle_signal)
    watch_loop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
