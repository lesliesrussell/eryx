"""Exercise install/collision/uninstall in a disposable prefix containing spaces."""
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix="eryx installation ") as temporary:
    prefix = Path(temporary).resolve() / "prefix space"
    command = ["python3", str(ROOT / "scripts/install.py"), "--prefix", str(prefix)]
    subprocess.run(command, check=True)
    destination = prefix / "lib" / "eryx"
    assert (prefix / "bin" / "eryx").resolve() == destination / "eryx"
    for relative in ("examples/development.ss", "examples/tutorial.ss", "docs/RUNTIME.md", "CONTRIBUTING.md"):
        assert (destination / relative).is_file(), f"Missing installed file: {relative}"
    source = f'(import (chezscheme)) (define root {json.dumps(str(destination))}) (load (string-append root "/src/bootstrap.ss")) (display "INSTALLED-RUNTIME-OK")'
    result = subprocess.run(["chez", "-q"], input=source, text=True, capture_output=True, check=True)
    assert "INSTALLED-RUNTIME-OK" in result.stdout and not result.stderr, result.stderr
    assert subprocess.run(command, capture_output=True).returncode != 0
    subprocess.run(command + ["--uninstall"], check=True)
    assert not (prefix / "bin" / "eryx").exists() and not destination.exists()
print("Installed runtime, collision refusal and uninstall passed with spaces in prefix")
