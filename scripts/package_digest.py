"""Hash local package files without importing or executing their contents."""

import hashlib
import os
import stat
import sys


def stamp(info):
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def digest_file(path):
    digest = hashlib.sha256()
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NONBLOCK), "rb") as stream:
        before = os.fstat(stream.fileno())
        if not stat.S_ISREG(before.st_mode):
            raise ValueError(f"Package source is not a regular file: {path}")
        for chunk in iter(lambda: stream.read(65536), b""):
            digest.update(chunk)
        if stamp(before) != stamp(os.fstat(stream.fileno())) or stamp(before) != stamp(os.stat(path)):
            raise ValueError(f"Package source changed during hashing: {path}")
    return digest.hexdigest()


if __name__ == "__main__":
    for path in sys.argv[1:]:
        print(digest_file(path))
