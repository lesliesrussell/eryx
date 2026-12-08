"""Load/reload the actual everyday init using the production startup path."""
from terminal_support import *

with tempfile.TemporaryDirectory(prefix="eryx-everyday-init-ui-") as temporary:
    directory = Path(temporary)
    path = directory / "work.ss"
    original = "(define value 1)  \n"
    path.write_text(original)
    init = ROOT / "examples/init.ss"
    original_init = init.read_text()
    editor = Editor(directory, path, init=init, no_init=False, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.send(b"\x03h")
        editor.wait_for_screen(lambda rows: any("Everyday Eryx" in row for row in rows))
        editor.send(b"q")
        editor.command("reload-init")
        editor.send(b"\x03h")
        editor.wait_for_screen(lambda rows: any("Everyday Eryx" in row for row in rows))
        editor.send(b"q\x03w")
        editor.command("undo")
        assert path.read_text() == original
        assert init.read_text() == original_init
        editor.command("edit-init")
        editor.wait_for_screen(lambda rows: any("Everyday Eryx init" in row for row in rows))
        editor.quit()
    finally:
        editor.close()
    print("Everyday init startup, personal bindings, reload and edit-init pass in the real terminal")
