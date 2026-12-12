"""Run meaningful existing checks against compiled top-level bindings."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
environment = dict(os.environ, ERYX_ROOT=str(root))
for name in ("core", "eryx", "parity", "everyday_init", "process_work"):
    source = (root / f"tests/{name}.ss").read_text()
    assert '(load "src/bootstrap.ss")' in source
    source = source.replace('(load "src/bootstrap.ss")', '(load "build/runtime.so")', 1)
    with tempfile.NamedTemporaryFile(mode="w", suffix=".ss") as script:
        script.write(source)
        script.flush()
        subprocess.run(["chez", "--script", script.name], cwd=root, env=environment, check=True)
# Mutable top-level procedures must remain replaceable after compilation.
source = '''(import (chezscheme)) (define root ".") (load "build/runtime.so")
(begin (new-document! "compiled.txt" "abc" #f) (void))
(set-top-level-value! 'insert! (lambda (text) (set! buffer "changed live")))
(type-character! #\\x)
(unless (string=? buffer "changed live") (error 'compiled "Rebinding was lost"))
(display "Compiled native code retains live top-level rebinding\\n")'''
result = subprocess.run(["chez", "-q"], input=source, cwd=root, env=environment, text=True, capture_output=True, check=True)
assert not result.stderr, result.stderr
assert "retains live" in result.stdout, result.stdout
print(result.stdout.strip())
