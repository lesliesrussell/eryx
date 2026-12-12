"""Develop and exercise binding rename inside Eryx, without implicit saves."""
from terminal_support import *

with tempfile.TemporaryDirectory(prefix="eryx-rename-ui-") as temporary:
    directory = Path(temporary)
    source = directory / "rename.ss"
    original = '(define (rename-probe n) (+ n 1))\n(define-editor-test "rename live" (check-editor! "probe" (rename-probe 2) 3))\n'
    source.write_text(original)
    editor = Editor(directory, source, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command("eval-buffer")
        editor.wait_for("rename live")
        # Edit through the editor, then explicitly evaluate the changed function.
        editor.send(b"\x1b<\x13+ n 1\r\x02\x042")
        editor.command("eval-buffer")
        editor.wait_for("rename live")
        editor.command("run-live-tests")
        editor.wait_for_screen(lambda rows: any("failed" in row for row in rows))
        editor.send(b"q\x18b" + str(source).encode() + b"\r\x181\x1b<")
        # Local parameter rename avoids a project scan and preserves the definition name.
        editor.send(b"\x13n)\r\x02\x02")
        editor.command("rename-binding")
        editor.send(b"amount\r")
        editor.wait_for_screen(lambda rows: any("Rename n" in row for row in rows))
        editor.send(b"d")
        editor.wait_for_screen(lambda rows: any("+ amount 2" in row for row in rows))
        editor.send(b"q")
        editor.command("show-rename-preview")
        editor.send(b"x")
        editor.wait_for_screen(lambda rows: any("(applied)" in row for row in rows))
        editor.command("show-rename-preview")
        editor.send(b"u")
        editor.wait_for("Undid rename batch")
        assert source.read_text() == original, "Rename or evaluation saved source implicitly"
        editor.quit()
    finally:
        editor.close()
    print("Binding rename preview, diff, apply, associated live tests and batch undo exercised inside Eryx without implicit saves")

    # Run the installed symlink launcher, not just an in-place bootstrap load.
    import subprocess
    prefix = directory / "installed prefix"
    subprocess.run(["python3", str(ROOT / "scripts/install.py"), "--prefix", str(prefix)], check=True)
    demo = prefix / "lib" / "eryx" / "examples" / "development.ss"
    editor = Editor(directory, demo, no_session=True, executable=prefix / "bin" / "eryx")
    try:
        editor.wait_for(editor.label)
        editor.command("eval-buffer")
        editor.wait_for("Evaluation complete")
        editor.command("greet")
        editor.wait_for("Hello, Scheme!")
        editor.command("eryx-tutorial")
        editor.wait_for_screen(lambda rows: any("*Eryx Tutorial*" in row for row in rows))
        editor.quit()
    finally:
        editor.close()
    subprocess.run(["python3", str(ROOT / "scripts/install.py"), "--prefix", str(prefix), "--uninstall"], check=True)
    print("Installed launcher exercises the demo and bundled tutorial, then restores the terminal")
