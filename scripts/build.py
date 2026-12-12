#!/usr/bin/env python3
"""Compile in isolation, publishing the manifest after both objects are ready."""
import os
from pathlib import Path
import subprocess
import shutil
import tempfile

root = Path(__file__).resolve().parents[1]
build = root / "build"
build.mkdir(exist_ok=True)
scheme = os.environ.get("ERYX_CHEZ") or shutil.which("chez") or shutil.which("chezscheme")
if not scheme:
    raise SystemExit("Install Chez Scheme or set ERYX_CHEZ to its executable.")
# Invalidate readiness before publishing. An interrupted build is refused by the
# launcher, and can always be recovered by rerunning this command.
with tempfile.TemporaryDirectory(prefix=".compile-", dir=build) as temporary:
    temporary = Path(temporary)
    subprocess.run([scheme, "--script", "scripts/build.ss", str(temporary)], cwd=root, env=dict(os.environ, ERYX_ROOT=str(root)), check=True)
    launcher = (root / "eryx").read_text()
    launcher = launcher.replace('"$(dirname -- "$ERYX_LAUNCHER")" && pwd', '"$(dirname -- "$ERYX_LAUNCHER")/.." && pwd')
    launcher = launcher.replace('/src/main.ss', '/scripts/run-compiled.ss')
    (temporary / "eryx").write_text(launcher)
    (temporary / "eryx").chmod(0o755)
    (build / "manifest.scm").unlink(missing_ok=True)
    for name in ("runtime.so", "eryx.so", "eryx", "manifest.scm"):
        os.replace(temporary / name, build / name)
print(f"Run {build / 'eryx'}; source launcher remains {root / 'eryx'}")
