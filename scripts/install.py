#!/usr/bin/env python3
"""Install an isolated Eryx tree; never replace an existing installation implicitly."""
import argparse
import os
from pathlib import Path
import shutil
import tempfile


def install(prefix):
    source = Path(__file__).resolve().parent.parent
    destination = prefix / "lib" / "eryx"
    launcher = prefix / "bin" / "eryx"
    if destination.exists() or destination.is_symlink() or launcher.exists() or launcher.is_symlink():
        raise SystemExit("Eryx destination already exists; uninstall or choose another prefix")
    destination.parent.mkdir(parents=True, exist_ok=True)
    launcher.parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(tempfile.mkdtemp(prefix=".eryx-", dir=destination.parent))
    try:
        for name in ("src", "scripts", "examples", "docs"):
            shutil.copytree(source / name, temporary / name, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        for name in ("eryx", "README.md", "LICENSE", "CONTRIBUTING.md"):
            shutil.copy2(source / name, temporary / name)
        (temporary / ".eryx-install").write_text("eryx-install-v1\n")
        temporary.rename(destination)
        try:
            launcher.symlink_to(destination / "eryx")
        except BaseException:
            shutil.rmtree(destination)
            raise
    finally:
        if temporary.exists():
            shutil.rmtree(temporary)
    print(f"Installed {launcher}")


def uninstall(prefix):
    destination = prefix / "lib" / "eryx"
    launcher = prefix / "bin" / "eryx"
    marker = destination / ".eryx-install"
    if destination.is_symlink() or not marker.is_file() or marker.read_text() != "eryx-install-v1\n":
        raise SystemExit("Refusing to remove an unrecognized installation")
    if not launcher.is_symlink() or os.readlink(launcher) != str(destination / "eryx"):
        raise SystemExit("Refusing to remove a changed launcher")
    launcher.unlink()
    shutil.rmtree(destination)
    print(f"Removed Eryx from {prefix}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prefix", type=Path, default=Path.home() / ".local")
    parser.add_argument("--uninstall", action="store_true")
    args = parser.parse_args()
    (uninstall if args.uninstall else install)(args.prefix.expanduser().absolute())
