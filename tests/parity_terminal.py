"""New navigation, query replacement, rectangles and narrowing through the real UI."""
from terminal_support import *

with tempfile.TemporaryDirectory(prefix="eryx-parity-ui-") as temporary:
    directory = Path(temporary)
    path = directory / "text.txt"
    original = "abcd\nxy\n1234\n"
    path.write_text(original)
    editor = Editor(directory, path, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command("goto-char")
        editor.send(b"2\r\x00")
        editor.command("goto-char")
        editor.send(b"12\r")
        editor.command("kill-rectangle")
        editor.wait_for_screen(lambda rows: rows[0] == "ad" and rows[1] == "x" and rows[2] == "14")
        editor.command("undo")
        editor.wait_for_screen(lambda rows: rows[0] == "abcd" and rows[2] == "1234")
        editor.send(b"\x07\x1b<")
        editor.command("query-replace")
        editor.send(b"abcd\rFIRST\ry")
        editor.wait_for_screen(lambda rows: rows[0] == "FIRST")
        editor.command("undo")
        editor.wait_for_screen(lambda rows: rows[0] == "abcd")
        editor.command("goto-char")
        editor.send(b"6\r\x00")
        editor.command("goto-char")
        editor.send(b"8\r")
        editor.command("narrow-to-region")
        editor.wait_for_screen(lambda rows: rows[0] == "xy" and not any(row == "abcd" or row == "1234" for row in rows))
        editor.send(b"\x1b<\x7f")  # cannot delete before restriction
        editor.wait_for_screen(lambda rows: rows[0] == "xy")
        editor.command("widen")
        editor.send(b"\x1b<")
        editor.wait_for_screen(lambda rows: rows[0] == "abcd" and rows[2] == "1234")
        editor.command("split-window-right")
        editor.command("enlarge-window-horizontally")
        editor.command("window-undo")
        editor.command("delete-other-windows")
        assert path.read_text() == original
        editor.quit()
    finally:
        editor.close()
    print("Goto, mark, rectangle undo, query replace, narrowing/widening and window history pass in the real terminal")

with tempfile.TemporaryDirectory(prefix="eryx-recenter-ui-") as temporary:
    directory = Path(temporary)
    path = directory / "lines.txt"
    path.write_text("".join(f"line {n}\n" for n in range(100)))
    editor = Editor(directory, path, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command("goto-line")
        editor.send(b"51\r\x0c")
        editor.wait_for_screen(lambda rows: rows[11] == "line 50")
        editor.send(b"\x0c")
        editor.wait_for_screen(lambda rows: rows[0] == "line 50")
        editor.send(b"\x0c")
        editor.wait_for_screen(lambda rows: rows[21] == "line 50")
        editor.send(b"\x0c")
        editor.wait_for_screen(lambda rows: rows[11] == "line 50")
        editor.quit()
    finally:
        editor.close()
    print("Ctrl+L cycles middle, top, bottom and middle in the real terminal")

with tempfile.TemporaryDirectory(prefix="eryx-rectangle-mode-ui-") as temporary:
    directory = Path(temporary)
    path = directory / "rectangle.txt"
    path.write_text("abcd\nxy\n1234\n")
    editor = Editor(directory, path, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command("goto-char")
        editor.send(b"2\r\x18 ")
        editor.wait_for_screen(lambda rows: any("[Rect]" in row for row in rows))
        editor.command("goto-char")
        editor.send(b"12\r\x17")
        editor.wait_for_screen(lambda rows: rows[0] == "ad" and rows[1] == "x" and rows[2] == "14")
        editor.command("undo")
        editor.command("goto-char")
        editor.send(b"2\r\x19")
        editor.wait_for_screen(lambda rows: rows[0] == "abcbcd" and rows[1] == "xy y" and rows[2] == "123234")
        editor.command("undo")
        editor.send(b"\x18 \x07")
        editor.wait_for_screen(lambda rows: not any("[Rect]" in row for row in rows))
        assert path.read_text() == "abcd\nxy\n1234\n"
        editor.quit()
    finally:
        editor.close()
    print("Rectangle mark mode, C-w, shaped C-y and C-g pass in the real terminal")
