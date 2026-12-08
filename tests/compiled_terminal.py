"""Compiled launcher: argument handling, live changes, init and stale refusal."""
from terminal_support import *
import shutil
import subprocess

with tempfile.TemporaryDirectory(prefix="eryx-compiled-ui-") as temporary:
    directory = Path(temporary)
    path = directory / "compiled.txt"
    path.write_text("abc\n")
    editor = Editor(directory, path, executable=ROOT / "build/eryx", no_session=True,
                    init=ROOT / "examples/init.ss", no_init=False)
    try:
        editor.wait_for(editor.label)
        editor.repl('(register-command! "compiled-live" "Live compiled test" (lambda () (insert! "LIVE")))')
        editor.leave_repl()
        editor.command("compiled-live")
        editor.wait_for_screen(lambda rows: any("LIVEabc" in row for row in rows))
        editor.command("undo")
        editor.send(b"\x03h")
        editor.wait_for_screen(lambda rows: any("Everyday Eryx" in row for row in rows))
        assert path.read_text() == "abc\n"
        editor.quit()
    finally:
        editor.close()
    bundle = directory / "checkout with spaces"
    for name in ("src", "scripts", "build"):
        shutil.copytree(ROOT / name, bundle / name, ignore=shutil.ignore_patterns("__pycache__"))
    changed = bundle / "src/core.ss"
    changed.write_text(changed.read_text() + "\n;; newer source\n")
    result = subprocess.run([str(bundle / "build/eryx"), "--no-init"], capture_output=True, text=True, timeout=10)
    assert result.returncode != 0 and "stale" in result.stderr, result.stderr
    assert "just build" in result.stderr
    print("Compiled launcher, everyday init, live command changes and stale-build refusal pass in the real terminal")
