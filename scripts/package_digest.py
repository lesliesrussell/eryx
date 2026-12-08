"""Hash local package files without importing or executing their contents."""
import hashlib
import sys

for path in sys.argv[1:]:
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for chunk in iter(lambda: stream.read(65536), b""):
            digest.update(chunk)
    print(digest.hexdigest())
