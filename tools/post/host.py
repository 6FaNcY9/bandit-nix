#!/usr/bin/env python3
"""Native messaging host: relays JSON between a Unix socket and the Thunderbird extension.

Thunderbird starts it and ends it by closing stdin. Socket side: one JSON object per line.
"""

import contextlib
import itertools
import json
import os
import socket
import struct
import sys
import threading

# Thunderbird closes the connection when a host sends more than this.
MAX_TO_EXTENSION = 1024 * 1024

waiting = {}  # our request number -> (client socket, the client's own id)
numbers = itertools.count(1)
lock = threading.Lock()  # guards stdout and waiting
SEND_TIMEOUT = 5  # seconds; a client that does not read must not hold up the others


def socket_path():
    return os.environ.get("TB_BRUECKE_SOCKET") or os.path.join(
        os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"), "thunderbird-bruecke.sock"
    )


def answer(client, message):
    try:
        client.sendall(json.dumps(message).encode() + b"\n")
    except OSError:
        with contextlib.suppress(OSError):
            client.shutdown(socket.SHUT_RDWR)  # gone, or not reading: serve() ends


def serve(client):
    with client, client.makefile("rb") as lines:
        for line in lines:
            try:
                request = json.loads(line)
                own_id, cmd, args = request["id"], request["cmd"], request["args"]
            except (ValueError, KeyError, TypeError):
                return
            number = next(numbers)
            data = json.dumps({"id": number, "cmd": cmd, "args": args}).encode()
            if len(data) > MAX_TO_EXTENSION:
                answer(client, {"id": own_id, "ok": False, "error": "Der Auftrag ist zu groß (über 1 MB)."})
                continue
            with lock:
                waiting[number] = (client, own_id)
                sys.stdout.buffer.write(struct.pack("=I", len(data)) + data)
                sys.stdout.buffer.flush()


def listen(path):
    server = socket.socket(socket.AF_UNIX)
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.connect(path)
        sys.exit(f"another host already listens on {path}")
    except FileNotFoundError:
        pass
    except ConnectionRefusedError:
        os.unlink(path)  # left over from an earlier run
    old = os.umask(0o177)
    server.bind(path)
    os.umask(old)
    server.listen()
    return server


def accept(server):
    while True:
        client, _ = server.accept()
        client.setsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, struct.pack("ll", SEND_TIMEOUT, 0))
        threading.Thread(target=serve, args=(client,), daemon=True).start()


def main():
    threading.Thread(target=accept, args=(listen(socket_path()),), daemon=True).start()
    stdin = sys.stdin.buffer
    while len(head := stdin.read(4)) == 4:
        message = json.loads(stdin.read(struct.unpack("=I", head)[0]))
        with lock:
            client, message["id"] = waiting.pop(message["id"])
        answer(client, message)


if __name__ == "__main__":
    main()
