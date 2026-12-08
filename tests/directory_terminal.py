"""Marked file copy, preview and undo through the real terminal."""
from terminal_support import *

with tempfile.TemporaryDirectory(prefix="eryx-directory-ui-") as temporary:
    directory = Path(temporary)
    source = directory / "original.txt"
    source.write_text("source\n")
    target = directory / "copied.txt"
    editor = Editor(directory, source, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command("directory")
        editor.send(str(directory).encode() + b"\r")
        editor.wait_for_screen(lambda rows: any("Directory:" in row for row in rows))
        # Select the source explicitly: state files may appear earlier in listing.
        editor.command("isearch-forward")
        editor.send(b"original.txt\r")
        editor.send(b"m")
        editor.command("directory-copy")
        editor.send(str(target).encode() + b"\r")
        editor.wait_for_screen(lambda rows: any("File operation: copy (preview)" in row for row in rows))
        assert not target.exists()
        editor.send(b"x")
        editor.wait_for_screen(lambda rows: any("File operation: copy (applied)" in row for row in rows))
        assert target.read_text() == "source\n"
        editor.send(b"u")
        editor.wait_for_screen(lambda rows: any("File operation: copy (undone)" in row for row in rows))
        assert not target.exists()
        assert source.read_text() == "source\n"
        editor.quit()
    finally:
        editor.close()
    print("Marked directory copy, preview, apply and undo pass in the real terminal")
