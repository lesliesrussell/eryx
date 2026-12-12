"""Publish editor state snapshots using the same lock and fork policy as Eryx."""

import fcntl
import json
import os
from pathlib import Path
import signal
import sys
import tempfile

from lsp_transport import publish, scheme


def apply(path, previous, text, instance, parent):
    path = Path(path)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock_path = path.with_name(f".{path.name}.eryx-lock")
    fd = os.open(lock_path, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "wb") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            disk = path.read_bytes()
        except FileNotFoundError:
            disk = None
        expected = previous.encode("utf-8") if previous is not False else None
        if text is False:
            if disk is not None and disk == expected:
                os.kill(parent, 0)
                path.unlink()
            return str(path), disk is None or disk == expected
        data = text.encode("utf-8")
        if disk != expected and disk != data:
            fork = path.with_name(f"{path.name}.instance-{instance}")
            return apply(fork, False, text, instance, parent)
        if disk != data:
            fd, temporary = tempfile.mkstemp(prefix=f"{path.name}.eryx-", suffix=".tmp", dir=path.parent)
            try:
                with os.fdopen(fd, "wb") as stream:
                    stream.write(data)
                    stream.flush()
                os.kill(parent, 0)
                os.replace(temporary, path)
            finally:
                Path(temporary).unlink(missing_ok=True)
        return str(path), True


def main():
    source, destination = map(Path, sys.argv[1:])
    request = json.loads(source.read_text(encoding="utf-8"))
    signal.alarm(15)
    results = []
    for path, previous, text in request["rows"]:
        try:
            actual, applied = apply(path, previous, text, request["instance"], request["parent"])
            results.append([actual, applied, False])
        except OSError as exc:
            results.append([path, False, str(exc)])
    publish(destination, scheme(results))


if __name__ == "__main__":
    main()
