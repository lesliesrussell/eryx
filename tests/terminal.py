"""End-to-end tests against a real controlling pseudo-terminal."""
import codecs
import fcntl
import os
import pty
import re
import select
import signal
import struct
import tempfile
import termios
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ANSI = re.compile(rb"\x1b\[[0-?]*[ -/]*[@-~]")


class Screen:
    """Track the ANSI operations Eryx emits, for assertions about visible UI."""
    def __init__(self, rows=24, columns=80):
        self.rows, self.columns = rows, columns
        self.cells = [[" "] * columns for _ in range(rows)]
        self.row = self.column = 0
        self.pending = ""
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")

    @property
    def lines(self):
        return ["".join(row).rstrip() for row in self.cells]

    def feed(self, data):
        self.pending += self.decoder.decode(data)
        while self.pending:
            if self.pending.startswith("\x1b["):
                match = re.match(r"\x1b\[([0-?]*)([ -/]*)([@-~])", self.pending)
                if not match:
                    return
                parameters, _, operation = match.groups()
                self.pending = self.pending[match.end():]
                if operation in ("H", "f"):
                    values = [int(value or "1") for value in parameters.split(";")]
                    self.row = min(self.rows - 1, max(0, values[0] - 1))
                    self.column = min(self.columns - 1, max(0, (values[1] if len(values) > 1 else 1) - 1))
                elif operation == "J" and parameters == "2":
                    self.cells = [[" "] * self.columns for _ in range(self.rows)]
                elif operation == "K":
                    self.cells[self.row][self.column:] = [" "] * (self.columns - self.column)
                continue
            char, self.pending = self.pending[0], self.pending[1:]
            if char == "\r":
                self.column = 0
            elif char == "\n":
                self.row = min(self.rows - 1, self.row + 1)
            elif char >= " ":
                if self.column >= self.columns:
                    self.column = 0
                    self.row = min(self.rows - 1, self.row + 1)
                self.cells[self.row][self.column] = char
                self.column += 1


class Editor:
    def __init__(self, directory, path=None, *, init=None, no_init=True, no_session=False, line_numbers="off", gutter=False):
        environment = dict(os.environ)
        environment["ERYX_STATE_DIR"] = str(directory / "state")
        environment["ERYX_CLIPBOARD"] = "internal"
        environment["ERYX_LINE_NUMBERS"] = line_numbers
        environment["ERYX_GUTTER"] = "on" if gutter else "off"
        environment["ERYX_INIT"] = str(init or directory / "missing-init.ss")
        args = [str(ROOT / "eryx")]
        if no_init:
            args.append("--no-init")
        if no_session:
            args.append("--no-session")
        if path is not None:
            args.append(str(path))
        self.label = path.name if path is not None else "*scratch*"
        self.editing_buffer = str(path) if path is not None else "*scratch*"
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(ROOT)
            os.execve(str(ROOT / "eryx"), args, environment)
        self.initial_settings = termios.tcgetattr(self.fd)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
        self.output = bytearray()
        self.screen = Screen()

    def drain(self, timeout=0.05):
        if select.select([self.fd], [], [], timeout)[0]:
            try:
                data = os.read(self.fd, 65536)
                self.output.extend(data)
                self.screen.feed(data)
            except OSError:
                pass

    def wait_for(self, text):
        expected = text.encode()
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if expected in ANSI.sub(b"", bytes(self.output)):
                return
            self.drain()
        raise AssertionError(f"Missing {text!r}: {bytes(self.output)[-12000:]!r}")

    def send(self, keys):
        self.output.clear()
        os.write(self.fd, keys.encode() if isinstance(keys, str) else keys)

    def command(self, name):
        self.send(b"\x1bx" + name.encode() + b"\r")

    def repl(self, source):
        self.send(b"\x1bxrun-scheme\r" + source.encode() + b"\r")

    def leave_repl(self):
        self.send(b"\x18b" + self.editing_buffer.encode() + b"\r")

    def wait_for_raw(self, expected):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if expected in self.output:
                return
            self.drain()
        raise AssertionError(f"Missing raw terminal sequence {expected!r}: {bytes(self.output)[-4000:]!r}")

    def wait_for_file(self, path, expected):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if path.exists() and path.read_text() == expected:
                return
            self.drain()
        raise AssertionError(f"Unexpected saved contents: {path.read_text()!r}; expected {expected!r}")

    def wait_for_screen(self, predicate):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if predicate(self.screen.lines):
                return
            self.drain()
        raise AssertionError("Unexpected screen:\n" + "\n".join(self.screen.lines))

    def quit(self, save=False):
        self.send(b"\x18\x03")
        deadline = time.monotonic() + 6
        answered = 0
        while time.monotonic() < deadline:
            self.drain()
            # The harness deliberately keeps unsaved text in the session.
            count = ANSI.sub(b"", bytes(self.output)).count(b"(yes or no)")
            if count > answered:
                os.write(self.fd, b"yes\r" if save else b"no\r")
                answered = count
            exited, status = os.waitpid(self.pid, os.WNOHANG)
            if exited:
                self.pid = None
                assert os.waitstatus_to_exitcode(status) == 0, bytes(self.output)
                assert termios.tcgetattr(self.fd) == self.initial_settings, "Terminal settings not restored"
                return
        raise AssertionError(f"Editor failed to exit: {bytes(self.output)[-4000:]!r}")

    def close(self):
        # Close the master before waitpid: macOS may wait for PTY output to drain.
        os.close(self.fd)
        if self.pid is not None:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
            self.pid = None


with tempfile.TemporaryDirectory(prefix="eryx-terminal-") as temporary:
    directory = Path(temporary)
    path = directory / "live.ss"
    path.write_text('(set! editor-accent "\\x1b;[35m")\n')
    editor = Editor(directory, path)
    try:
        editor.wait_for(editor.label)
        editor.command("eval-buffer")
        editor.wait_for_raw(b"\x1b[7m\x1b[35m")
        editor.repl('(set! render-buffer! (lambda () (error \'test "broken renderer")))')
        editor.wait_for("Restored default UI")
        editor.repl('(begin (set! handle-key! (lambda (key) (void))) (string-append "handler" "-installed"))')
        editor.wait_for('"handler-installed"')
        editor.send(b"Q\x07")  # C-g cancels without resetting a custom handler.
        editor.wait_for("Quit")
        editor.send(b"\x1b\x07")  # explicit emergency reset
        editor.wait_for("Restored default UI")
        editor.leave_repl()
        editor.send(b"; edited\r\x18\x13")
        editor.wait_for("Saved")
        assert path.read_text().startswith("; edited\n")
        assert not path.read_text().startswith("Q")

        editor.repl('(begin (register-command! "live-insert" "Insert live text" (lambda () (insert! "LIVE"))) (string-append "command" "-installed"))')
        editor.wait_for('"command-installed"')
        editor.leave_repl()
        editor.send(b"\x07")
        editor.wait_for("Quit")  # user command remains installed after cancellation
        editor.command("live-insert")
        editor.wait_for("LIVE")
        editor.send(b"\x18\x13")
        editor.wait_for("Saved")
        assert "LIVE" in path.read_text()

        other = directory / "other.ss"
        editor.send(b"\x18\x06" + str(other).encode() + b"\r")
        editor.wait_for("Opened")
        editor.send(b"second buffer\x18\x13")
        editor.wait_for("Saved")
        assert other.read_text() == "second buffer"
        editor.send(b"\x18b" + str(path).encode() + b"\r")
        editor.wait_for("live.ss")
        path.write_text("external change")
        editor.send(b"x\x18\x13")
        editor.wait_for("File changed on disk")
        assert path.read_text() == "external change"
        copy = directory / "copy.ss"
        editor.send(b"\x18\x17" + str(copy).encode() + b"\r")
        editor.wait_for("Saved")
        assert "LIVE" in copy.read_text()
        editor.quit()
    finally:
        editor.close()
    print("Live renderer/handler recovery, commands, buffers, conflict-safe save and terminal restoration passed")

    crashed_path = directory / "crashed.ss"
    editor = Editor(directory, crashed_path)
    try:
        editor.wait_for(editor.label)
        editor.send("recover this text")
        deadline = time.monotonic() + 6
        while not list((directory / "state").glob("*.recovery")) and time.monotonic() < deadline:
            editor.drain()
        assert list((directory / "state").glob("*.recovery")), "Idle autosave did not run"
    finally:
        editor.close()  # forced process death, no explicit save or quit
    assert not crashed_path.exists()
    editor = Editor(directory, crashed_path)
    try:
        editor.wait_for("Recovery available")
        editor.command("recover-buffer")
        editor.wait_for("Recovered snapshot")
        editor.send(b"\x18\x13")
        editor.wait_for("Saved")
        assert crashed_path.read_text() == "recover this text"
        editor.quit()
    finally:
        editor.close()
    print("Idle autosave and recovery after forced process death passed")

    init = directory / "init.ss"
    init.write_text('(set! editor-accent "\\x1b;[32m")')
    for no_init in (False, True):
        editor = Editor(directory, crashed_path, init=init, no_init=no_init)
        try:
            editor.wait_for(editor.label)
            if no_init:
                assert b"\x1b[7m\x1b[32m" not in editor.output
            else:
                editor.wait_for_raw(b"\x1b[7m\x1b[32m")
            editor.quit()
        finally:
            editor.close()
    init.write_text('(set! render-buffer! (lambda () (error \'init "bad renderer")))')
    editor = Editor(directory, crashed_path, init=init, no_init=False)
    try:
        editor.wait_for("Restored default UI")
        editor.quit()
    finally:
        editor.close()
    print("Init customization, --no-init and startup recovery passed")

    workflows = directory / "workflows"
    workflows.mkdir()
    path = workflows / "editor.ss"
    path.write_text("one two one")
    editor = Editor(workflows, path, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.send(b"\x13two\rX\x18\x13")
        editor.wait_for("Saved")
        assert path.read_text() == "one twoX one"
        editor.send(b"\x01\x00\x1b[C\x1b[C\x1b[C\x1bw\x05\x19\x18\x13")
        editor.wait_for("Saved")
        assert path.read_text() == "one twoX oneone"
        editor.send(b"\x07")
        editor.wait_for("Quit")
        pasted = "\n(define (pasted x)\n(+ x 1))\n"
        editor.send(b"\x1b[200~" + pasted.encode() + b"\x1b[201~\x18\x13")
        editor.wait_for("Saved")
        expected = "one twoX oneone" + pasted
        editor.wait_for_file(path, expected)
        editor.send(b"\x1f\x18\x13")
        editor.wait_for("Saved")
        assert path.read_text() == "one twoX oneone"
        editor.command("undo-redo")
        editor.send(b"\x18\x13")
        editor.wait_for("Saved")
        editor.wait_for_file(path, expected)
        editor.repl("(let loop () (loop))")
        editor.wait_for("evaluation paused")
        editor.leave_repl()
        editor.command("resume-evaluation")
        editor.wait_for("Evaluation paused")
        editor.send(b"\x07")
        editor.wait_for("Quit")
        editor.repl('(begin (set! handle-key! (lambda (key) (let loop () (loop)))) (string-append "hook" "-ready"))')
        editor.wait_for('"hook-ready"')
        editor.send(b"Q")
        editor.wait_for("Restored default UI")
        editor.repl('(set! render-buffer! (lambda () (let loop () (loop))))')
        editor.wait_for("Restored default UI")
        fcntl.ioctl(editor.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 10, 40, 0, 0))
        editor.output.clear()
        deadline = time.monotonic() + 3
        while b"\x1b[10;1H" not in editor.output and time.monotonic() < deadline:
            editor.drain()
        assert b"\x1b[10;1H" in editor.output, "Terminal resize did not repaint automatically"
        editor.quit()
    finally:
        editor.close()
    print("Incremental search, clipboard, grouped paste/undo/redo, bounded evaluation/hooks and automatic resize passed")

    unicode_path = workflows / "unicode.ss"
    unicode_path.write_text("é界👩‍💻")
    editor = Editor(workflows, unicode_path, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.send(b"\x05")
        deadline = time.monotonic() + 3
        while b"\x1b[1;6H" not in editor.output and time.monotonic() < deadline:
            editor.drain()
        assert b"\x1b[1;6H" in editor.output, "Unicode cursor used character count instead of cells"
        editor.send(b"\x7f\x18\x13")
        editor.wait_for("Saved")
        assert unicode_path.read_text() == "é界"
        editor.quit()
    finally:
        editor.close()
    print("Unicode terminal cells and grapheme deletion passed")

    sessions = directory / "sessions"
    sessions.mkdir()
    first = sessions / "first.ss"
    second = sessions / "second.ss"
    first.write_text("abc")
    second.write_text("xyz")
    editor = Editor(sessions, first)
    try:
        editor.wait_for(editor.label)
        editor.send("FIRST")
        editor.send(b"\x18\x06" + str(second).encode() + b"\r")
        editor.wait_for("Opened")
        editor.send(b"\x05SECOND")
        editor.send(b"\x18b*scratch*\r")
        editor.wait_for("*scratch*")
        editor.send("SCRATCH")
        editor.quit()
    finally:
        editor.close()
    assert first.read_text() == "abc" and second.read_text() == "xyz", "Quit saved source files without a save command"
    editor = Editor(sessions)  # no filenames: automatically restore the session
    try:
        editor.wait_for("*scratch*")
        scratch = sessions / "scratch.ss"
        editor.send(b"!\x18\x17" + str(scratch).encode() + b"\r")
        editor.wait_for("Saved")
        assert scratch.read_text() == "SCRATCH!"
        editor.send(b"\x18b" + str(first).encode() + b"\r")
        editor.wait_for("first.ss")
        editor.send(b"x\x18\x13")
        editor.wait_for("Saved")
        assert first.read_text() == "FIRSTxabc"
        editor.send(b"\x18b" + str(second).encode() + b"\r")
        editor.wait_for("second.ss")
        editor.send(b"y\x18\x13")
        editor.wait_for("Saved")
        assert second.read_text() == "xyzSECONDy"
        editor.quit()
    finally:
        editor.close()
    session_path = sessions / "state" / "session.scm"
    saved_session = session_path.read_bytes()
    editor = Editor(sessions, no_session=True)
    try:
        editor.wait_for("*scratch*")
        fresh = sessions / "fresh.ss"
        editor.send(b"fresh\x18\x17" + str(fresh).encode() + b"\r")
        editor.wait_for("Saved")
        assert fresh.read_text() == "fresh"
        editor.quit()
    finally:
        editor.close()
    assert session_path.read_bytes() == saved_session, "--no-session overwrote the saved session"
    session_path.write_text("(eryx-session 1 0 ((invalid)))")
    corrupt_session = session_path.read_bytes()
    editor = Editor(sessions)
    try:
        editor.wait_for("Invalid session file")
        editor.quit()
    finally:
        editor.close()
    assert session_path.read_bytes() == corrupt_session, "Corrupt session was silently overwritten"
    print("Session restart preserves buffers, scratch text and point; --no-session and corrupt-session protection passed")

    views = directory / "views"
    views.mkdir()
    first = views / "first.ss"
    second = views / "second.ss"
    first.write_text("first window\nline two\n")
    second.write_text("second window\nline two\n")
    editor = Editor(views, first)
    try:
        editor.wait_for("first.ss")
        editor.send(b"\x182\x18o\x18\x06" + str(second).encode() + b"\r")
        editor.wait_for_screen(lambda rows: "first.ss" in rows[10] and "second.ss" in rows[22])
        assert editor.screen.lines[0].startswith("first window")
        assert editor.screen.lines[11].startswith("second window")
        editor.send(b"\x183")
        editor.wait_for_screen(lambda rows: "│" in rows[11] and rows[22].count("second.ss") == 2)
        editor.send(b"\x18o\x153x\x18\x13")
        editor.wait_for_file(second, "xxxsecond window\nline two\n")
        editor.send(b"\x180\x181")
        editor.wait_for_screen(lambda rows: "first.ss" in rows[22] and "first window" in rows[0])
        editor.send(b"\x08finsert!\r")
        editor.wait_for_screen(lambda rows: any("*Help*" in row for row in rows))
        editor.send(b"\x18oq")
        editor.wait_for_screen(lambda rows: "first.ss" in rows[22] and not any("*Help*" in row for row in rows))
        editor.repl('(begin (register-command! "eryx-brand-check" "Live user command" (lambda () (insert! "ERYX"))) (string-append "custom" "-ready"))')
        editor.wait_for('"custom-ready"')
        editor.leave_repl()
        editor.send(b"\x07")
        editor.wait_for("Quit")
        editor.command("eryx-brand-check")
        editor.wait_for_screen(lambda rows: rows[0].startswith("ERYXfirst window"))
        editor.send(b"\x18\x13")
        editor.wait_for_file(first, "ERYXfirst window\nline two\n")
        editor.send(b"\x18bnotes\rmemo\x18k\r")
        editor.wait_for("kill anyway?")
        editor.send(b"no\r")
        editor.wait_for_screen(lambda rows: "notes" in rows[22] and rows[0].startswith("memo"))
        editor.send(b"\x18knotes\ryes\r")
        editor.wait_for("Buffer killed")
        editor.send(b"\x18b" + str(first).encode() + b"\r\x05 SAVED-ON-EXIT")
        editor.wait_for_screen(lambda rows: rows[0].startswith("ERYXfirst window SAVED-ON-EXIT"))
        editor.quit(save=True)
        assert first.read_text() == "ERYXfirst window SAVED-ON-EXIT\nline two\n"
    finally:
        editor.close()
    print("Eryx split windows, per-window mode lines, help dismissal, C-g customization preservation and save-on-exit passed")

    editor = Editor(views, first)
    try:
        editor.wait_for("first.ss")
        editor.send(b"\x182\x18o\x18\x06" + str(second).encode() + b"\r")
        editor.wait_for_screen(lambda rows: "first.ss" in rows[10] and "second.ss" in rows[22])
        editor.quit()
    finally:
        editor.close()
    editor = Editor(views)
    try:
        editor.wait_for_screen(lambda rows: "first.ss" in rows[10] and "second.ss" in rows[22])
        editor.send(b"\x181")
        editor.wait_for_screen(lambda rows: "second.ss" in rows[22] and rows[0].startswith("xxxsecond window"))
        editor.quit()
    finally:
        editor.close()
    print("Window layout and selected buffer survive a process restart")

    workbench = directory / "workbench"
    workbench.mkdir()
    (workbench / ".eryx-project").touch()
    source = workbench / "main.ss"
    source.write_text('(define (outer-probe arg)\n  (let ([local (+ arg 2)]) (list arg local (raise-probe arg))))\n(define (raise-probe z) (error \'probe "stop"))\n')
    module = workbench / "module.ss"
    module.write_text('(define-state project-value 10)\n(define (project-result) (+ project-value 1))\n')
    (workbench / ".eryx-modules.scm").write_text('((project-app "module.ss" ()))\n')
    editor = Editor(workbench, source)
    try:
        editor.wait_for("main.ss")
        editor.send(b"\x18pgouter-probe\r")
        editor.wait_for_screen(lambda rows: any("*Project Search*" in row for row in rows))
        editor.send(b"\r")
        editor.wait_for_screen(lambda rows: any("main.ss" in row for row in rows) and any("outer-probe" in row for row in rows))
        editor.send(b"\x181")
        editor.command("load-module-manifest")
        editor.wait_for("Registered")
        editor.command("reload-changed-modules")
        editor.wait_for("Module reload complete")
        editor.repl('(list (project-result) project-value)')
        editor.wait_for('(11 10)')
        module.write_text('(define-state project-value 99)\n(define (project-result) (+ project-value 2))\n')
        editor.command("reload-changed-modules")
        editor.wait_for("Module reload complete")
        editor.repl('(list (project-result) project-value)')
        editor.wait_for('(12 10)')
        editor.repl('(begin (load "' + str(source) + '") (outer-probe 9))')
        editor.wait_for("stop")
        editor.command("debug-last-error")
        editor.send(b"\x181")
        editor.wait_for_screen(lambda rows: any("Eryx debugger" in row for row in rows))
        # Select the retained caller independently of runtime frame ordering.
        editor.repl('(begin (select-debugger-frame! (let loop ([fs (debugger-frames)] [i 0]) (if (member "arg" (guard (c [else \'()]) (set! debugger-selected-frame i) (map car (debugger-locals)))) i (loop (cdr fs) (+ i 1))))) "frame-ready")')
        editor.wait_for('"frame-ready"')
        editor.send(b"\x18b*Debugger*\re(+ arg local)\r")
        editor.wait_for_screen(lambda rows: any("Eval in frame" in row for row in rows) and any(row.strip() == "20" for row in rows))
        editor.send(b"\x18b" + str(source).encode() + b"\r\x1b>\x18(; macro\r\x18)")
        editor.wait_for("Keyboard macro defined")
        editor.send(b"\x152\x18e")
        editor.wait_for("Keyboard macro finished")
        editor.send(b"\x18\x13")
        editor.wait_for_file(source, '(define (outer-probe arg)\n  (let ([local (+ arg 2)]) (list arg local (raise-probe arg))))\n(define (raise-probe z) (error \'probe "stop"))\n' + '; macro\n' * 3)
        editor.command("name-last-kbd-macro")
        editor.send(b"insert-macro-comment\r")
        editor.wait_for("Saved keyboard macro command")
        editor.quit()
    finally:
        editor.close()
    editor = Editor(workbench, source)
    try:
        editor.wait_for("main.ss")
        editor.send(b"\x1b>")
        editor.command("insert-macro-comment")
        editor.wait_for("Keyboard macro finished")
        editor.send(b"\x18\x13")
        editor.wait_for_file(source, '(define (outer-probe arg)\n  (let ([local (+ arg 2)]) (list arg local (raise-probe arg))))\n(define (raise-probe z) (error \'probe "stop"))\n' + '; macro\n' * 4)
        editor.quit()
    finally:
        editor.close()
    print("Project results, state-preserving module reload, native frame evaluation, counted macros and persisted macros passed")

    advanced = directory / "advanced"
    advanced.mkdir()
    (advanced / ".eryx-project").touch()
    structural = advanced / "structure.ss"
    structural.write_text("alpha beta\n")
    broken = advanced / "broken.ss"
    broken.write_text("(define incomplete (\n")
    recovery = advanced / "recovery.ss"
    recovery.write_text("(define recovery-probe 10)\n")
    (advanced / ".eryx-modules.scm").write_text('((recovery-probe "recovery.ss" ()))\n')
    editor = Editor(advanced, structural)
    try:
        editor.wait_for("structure.ss")
        editor.send(b"\x03w")
        editor.wait_for_screen(lambda rows: rows[0].startswith("(alpha) beta"))
        editor.send(b"\x03>")
        editor.wait_for_screen(lambda rows: rows[0].startswith("(alpha beta)"))
        editor.send(b"\x03<")
        editor.wait_for_screen(lambda rows: rows[0].startswith("(alpha ) beta"))
        editor.send(b"\x1f")
        editor.wait_for_screen(lambda rows: rows[0].startswith("(alpha beta)"))
        editor.send(b"\x18\x13")
        editor.wait_for_file(structural, "(alpha beta)\n")
        editor.send(b"\x18p")
        editor.wait_for_screen(lambda rows: "check-project" in rows[23])
        editor.send(b"\x07\x08asluRP\r")
        editor.wait_for_screen(lambda rows: any("slurp-sexp" in row for row in rows))
        editor.send(b"\x181")
        editor.send(b"\x18pc")
        editor.wait_for("Project parse checks complete: 1 errors")
        editor.command("show-project-diagnostics")
        editor.wait_for_screen(lambda rows: any("broken.ss" in row for row in rows))
        editor.send(b"\r\x181")
        editor.wait_for_screen(lambda rows: "broken.ss" in rows[22] and rows[0].startswith("(define incomplete"))
        editor.command("wrap-sexp")
        editor.wait_for("Fix incomplete or invalid Scheme")
        editor.send(b"\x18b" + str(structural).encode() + b"\r")
        editor.command("load-module-manifest")
        editor.wait_for("Registered 1 modules")
        editor.command("reload-changed-modules")
        editor.wait_for("Module reload complete")
        recovery.write_text("(define recovery-probe 20)\n")
        editor.command("reload-changed-modules")
        editor.wait_for("Module reload complete")
        editor.repl('(list "before-restore" recovery-probe)')
        editor.wait_for('("before-restore" 20)')
        editor.command("restore-reload-change")
        editor.send(b"2\r")
        editor.wait_for("Restored 1 bindings from reload group 2")
        editor.repl('(list "after-restore" recovery-probe)')
        editor.wait_for('("after-restore" 10)')
        editor.quit()
    finally:
        editor.close()
    print("Structural editing and undo, prefix hints, searchable help, navigable parse errors and grouped reload restore passed")

    daily = directory / "daily"
    daily.mkdir()
    (daily / ".eryx-project").touch()
    main = daily / "main.ss"
    main.write_text("(define terminal-value 1)\n(define grep-native 1)\n")
    (daily / "other.ss").write_text("(list grep-other)\n")
    editor = Editor(daily, main, line_numbers="absolute", gutter=True)
    try:
        editor.wait_for_screen(lambda rows: " 1│(define terminal-value 1)" in rows[0])
        editor.send(b"\x0e")
        editor.command("line-numbers")
        editor.send(b"relative\r")
        editor.wait_for_screen(lambda rows: " 1│(define terminal-value 1)" in rows[0] and " 2│(define grep-native" in rows[1])
        editor.command("line-numbers")
        editor.send(b"visual\r")
        editor.wait_for("Line numbers: visual")
        editor.command("line-numbers")
        editor.send(b"absolute\r")
        editor.wait_for("Line numbers: absolute")
        editor.repl("(define terminal-value 1)")
        editor.wait_for("Evaluation complete")
        editor.leave_repl()
        editor.send(b"\x181\x18h\x1b[200~(define terminal-value 2)\n(define grep-native 1)\n\x1b[201~\x03p")
        editor.wait_for_screen(lambda rows: any("REPLACE  terminal-value" in row for row in rows))
        editor.send(b"e")
        editor.wait_for("Evaluation complete")
        editor.command("restore-evaluation-change")
        editor.send(b"2\r")
        editor.wait_for("Restored 1 bindings from evaluation group 2")
        editor.repl('(list "restored-native" terminal-value)')
        editor.wait_for('("restored-native" 1)')
        editor.leave_repl()
        editor.send(b"\x181")
        editor.command("grep")
        editor.send(b"grep-(native|other)\r")
        editor.wait_for("*Grep* complete (exit 0)")
        editor.wait_for_screen(lambda rows: any("main.ss:2:" in row for row in rows) and any("other.ss:1:" in row for row in rows))
        editor.send(b"\r\x181")
        editor.wait_for_screen(lambda rows: "other.ss" in rows[22] or "main.ss" in rows[22])
        editor.command("compile")
        editor.send(b"printf 'main.ss:1:9: compiler-native\\n'; exit 1\r")
        editor.wait_for("*Compilation* failed (exit 1)")
        editor.send(b"\x1b[<0;8;14M\x181")
        editor.wait_for_screen(lambda rows: "main.ss" in rows[22] and "1:9" in rows[22])
        editor.command("project-test")
        editor.send(b"sleep 30\r")
        editor.wait_for("Started *Tests*")
        editor.send(b"\x07")
        editor.wait_for("*Tests* cancelled")
        editor.command("project-directory")
        editor.wait_for_screen(lambda rows: any("Directory:" in row for row in rows) and any("main.ss" in row for row in rows))
        editor.send(b"q")
        editor.quit()
    finally:
        editor.close()
    print("Default gutter, three numbering modes, evaluation previews/recovery, regex grep, compiler navigation and job cancellation passed")

    customization = directory / "customization"
    customization.mkdir()
    configured = customization / "configured.ss"
    configured.write_text("(define customize-native 1)\na\tb\n")
    init = customization / "init.ss"
    init.write_text("; handwritten init remains\n(define handwritten-native 7)\n")
    editor = Editor(customization, configured, init=init, no_init=False, line_numbers="absolute", gutter=True)
    try:
        editor.wait_for_screen(lambda rows: "configured.ss" in rows[22])
        editor.command("rebind-key")
        editor.send(b"global\rC-c j\rbeginning-of-buffer\r")
        editor.wait_for("Applied live")
        editor.send(b"\x1b>\x03j")
        editor.wait_for_screen(lambda rows: "1:1" in rows[22])
        editor.command("customize-option")
        editor.send(b"buffer\rtab-width\r8\r")
        editor.wait_for("Applied live")
        editor.wait_for_screen(lambda rows: "a       b" in rows[1])
        editor.repl('(register-command! "insert-custom-native" "Insert a persisted marker" (lambda () (insert! "NATIVE")))')
        editor.wait_for("Evaluation complete")
        editor.command("persist-command")
        editor.send(b"insert-custom-native\r")
        editor.wait_for("Applied live")
        editor.command("review-customizations")
        editor.wait_for_screen(lambda rows: any("Customizations" in row for row in rows) and any("insert-custom-native" in row for row in rows))
        editor.send(b"s")
        editor.wait_for("Saved 3 selected customizations")
        assert "; handwritten init remains" in init.read_text()
        assert "BEGIN ERYX CUSTOMIZATIONS" in init.read_text()
        editor.send(b"q\x18b" + str(configured).encode() + b"\r\x181")
        editor.command("inspect-gutter")
        editor.wait_for_screen(lambda rows: any("window-source-view" in row for row in rows))
        editor.send(b"\r\x181")
        editor.wait_for_screen(lambda rows: "gutter.ss" in rows[22])
        editor.send(b"\x18b" + str(configured).encode() + b"\r\x181")
        # Exercise prompt candidate selection through the captured real event loop.
        editor.send(b"\x1bxsplit-window-\t\x1b[B\r")
        editor.wait_for_screen(lambda rows: "│" in rows[0] and rows[22].count("configured.ss") == 2)
        editor.send(b"\x181")
        # Emergency recovery must leave the new commands available and remove live overrides.
        editor.send(b"\x1b\x07")
        editor.wait_for("Restored default UI")
        editor.command("inspect-mode-line")
        editor.wait_for_screen(lambda rows: any("render-windows-frame!" in row for row in rows))
        editor.send(b"q")
        editor.quit()
    finally:
        editor.close()
    editor = Editor(customization, configured, init=init, no_init=False, line_numbers="absolute", gutter=True)
    try:
        editor.wait_for_screen(lambda rows: "a       b" in rows[1])
        editor.send(b"\x1b>\x03j")
        editor.wait_for_screen(lambda rows: "1:1" in rows[22])
        editor.command("insert-custom-native")
        editor.send(b"\x18\x13")
        editor.wait_for_file(configured, "NATIVE(define customize-native 1)\na\tb\n")
        editor.quit()
    finally:
        editor.close()
    editor = Editor(customization, configured, init=init, no_init=False, line_numbers="absolute", gutter=True)
    try:
        editor.wait_for_screen(lambda rows: "configured.ss" in rows[22])
        editor.command("text-mode")
        editor.wait_for_screen(lambda rows: "(Text)" in rows[22])
        editor.command("rebind-key")
        editor.send(b"buffer\r!\rbackward-char\r")
        editor.wait_for("Applied live")
        editor.send(b"\x01\x06")
        editor.wait_for_screen(lambda rows: "1:2" in rows[22])
        editor.quit()
    finally:
        editor.close()
    editor = Editor(customization, line_numbers="absolute", gutter=True)  # restore session without init
    try:
        editor.wait_for_screen(lambda rows: "configured.ss" in rows[22] and "(Text)" in rows[22])
        editor.send(b"!")
        editor.wait_for_screen(lambda rows: "1:1" in rows[22] and "NATIVE" in rows[0])
        editor.quit()
    finally:
        editor.close()
    print("Interactive rebinding, local settings, selected init persistence, source inspection, candidate selection and emergency recovery survive real process restarts")

with tempfile.TemporaryDirectory(prefix="eryx-workflow-ui-") as temporary:
    import subprocess
    directory = Path(temporary)
    path = directory / "source.ss"
    path.write_text('(define sample "before")\n')
    subprocess.run(["git", "init", "-q", str(directory)], check=True)
    subprocess.run(["git", "-C", str(directory), "add", "source.ss"], check=True)
    subprocess.run(["git", "-C", str(directory), "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "baseline"], check=True)
    editor = Editor(directory, path)
    try:
        editor.wait_for(editor.label)
        editor.repl('(define-editor-test "terminal live check" (check-editor! "sum" (+ 1 2) 3))')
        editor.wait_for("terminal live check")
        editor.command("run-live-tests")
        editor.wait_for_screen(lambda rows: any("passed  terminal live check" in row for row in rows))
        editor.leave_repl()
        editor.command("project-replace")
        editor.send(b"before\rafter\r")
        editor.wait_for_screen(lambda rows: any("*Project Replace*" in row for row in rows))
        editor.send(b"x")
        editor.leave_repl()
        editor.send(b"\x181")
        editor.wait_for_screen(lambda rows: any('(define sample "after")' in row for row in rows))
        assert '"before"' in path.read_text(), "Replacement implicitly saved disk"
        editor.command("undo-project-replace")
        editor.wait_for_screen(lambda rows: any('(define sample "before")' in row for row in rows))
        editor.command("recovery-dashboard")
        editor.wait_for_screen(lambda rows: any("*Recovery Dashboard*" in row for row in rows))
        editor.send(b"d")
        editor.wait_for_screen(lambda rows: any("*Recovery Diff*" in row for row in rows))
        editor.leave_repl()
        path.write_text('(define sample "disk edit")\n')
        editor.command("git-status")
        editor.wait_for_screen(lambda rows: any(" M source.ss" in row for row in rows))
        editor.send(b"d")
        editor.wait_for_screen(lambda rows: any("@@" in row for row in rows))
        editor.send(b"s")
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            staged = subprocess.check_output(["git", "-C", str(directory), "show", ":source.ss"], text=True)
            if "disk edit" in staged:
                break
            editor.drain()
        assert "disk edit" in staged
        editor.command("register-extension")
        editor.send(str(ROOT / "examples/package").encode() + b"\r")
        editor.wait_for_screen(lambda rows: any("disabled  greeting" in row for row in rows))
        editor.send(b"e")
        editor.wait_for("Extensions enabled")
        editor.send(b"g")
        editor.wait_for_screen(lambda rows: any("enabled  greeting" in row for row in rows))
        editor.send(b"t")
        editor.wait_for_screen(lambda rows: any("passed  greeting command" in row for row in rows))
        editor.command("list-extensions")
        editor.send(b"d")
        editor.wait_for_screen(lambda rows: any("disabled  greeting" in row for row in rows))
        editor.quit()
    finally:
        editor.close()
    init = directory / "workflow-init.ss"
    init.write_text('(register-extension! "' + str(ROOT / "examples/package") + '")\n(enable-extension! \'greeting)\n')
    editor = Editor(directory, path, init=init, no_init=False)
    try:
        editor.wait_for("Extensions enabled")
        editor.command("greeting")
        editor.wait_for("Hello from Eryx, greeting 1")
        editor.command("list-extensions")
        editor.wait_for_screen(lambda rows: any("enabled  greeting" in row for row in rows))
        editor.quit()
    finally:
        editor.close()
    print("Live tests, replacement/undo, recovery diff, Git hunk staging and extension lifecycle/restart pass through the real terminal UI")

with tempfile.TemporaryDirectory(prefix="eryx-live-development-ui-") as temporary:
    directory = Path(temporary)
    source = directory / "checks.ss"
    source.write_text('(define (terminal-change x) (+ x 1))\n(define-editor-test "terminal transaction" (check-editor! "value" (terminal-change 1) 2))\n')
    candidate = directory / "candidate.ss"
    candidate.write_text('(define (terminal-change x) (+ x 9))\n')
    init = directory / "theme-init.ss"
    editor = Editor(directory, source, init=init)
    try:
        editor.wait_for(editor.label)
        editor.command("run-test-buffer")
        editor.wait_for_screen(lambda rows: any("passed  terminal transaction" in row for row in rows))
        editor.send(b"\x18\x06" + str(candidate).encode() + b"\r")
        editor.wait_for_screen(lambda rows: any("candidate.ss" in row for row in rows))
        editor.command("preview-live-change")
        editor.wait_for_screen(lambda rows: any("[x] terminal transaction" in row for row in rows))
        editor.send(b"e")
        editor.wait_for("Live change rolled back")
        editor.repl('(message! (format "ROLLBACK-RESULT ~a" (terminal-change 1)))')
        editor.wait_for("ROLLBACK-RESULT 2")
        editor.command("show-problems")
        editor.wait_for_screen(lambda rows: any("[test]" in row for row in rows))
        editor.send(b"\x1bgn")
        editor.wait_for_screen(lambda rows: any("checks.ss" in row for row in rows))
        editor.command("load-theme")
        editor.send(b"midnight\r")
        editor.wait_for_raw(b"38;2;216;222;233")
        editor.command("customize-face")
        editor.send(b"string\r#010203\r#040506\r")
        editor.wait_for("Face changed")
        editor.command("persist-theme")
        editor.wait_for("Applied live")
        editor.command("save-customizations")
        editor.wait_for("Saved 1 selected customizations")
        assert "set-theme-face!" in init.read_text()
        editor.send(b"\x08t")
        editor.wait_for_screen(lambda rows: any("*Eryx Tutorial*" in row for row in rows))
        editor.send(b"; edited tutorial\n")
        editor.wait_for_screen(lambda rows: any("edited tutorial" in row for row in rows))
        editor.quit()
    finally:
        editor.close()
    editor = Editor(directory, source, init=init, no_init=False, no_session=True)
    try:
        editor.wait_for_raw(b"38;2;1;2;3;48;2;4;5;6m")
        editor.command("load-theme")
        editor.send(b"terminal\r")
        editor.wait_for("Theme: terminal")
        editor.quit()
    finally:
        editor.close()
    print("Transactional rollback, shared diagnostics, editable tutorial, live themes and palette persistence pass through the real terminal UI and restart")

with tempfile.TemporaryDirectory(prefix="eryx-components-ui-") as temporary:
    directory = Path(temporary)
    source = directory / "ui.ss"
    source.write_text('(define local-value 1)\n; TODO marker\n')
    (directory / ".eryx-project").write_text("")
    indexed = directory / "unopened.ss"
    indexed.write_text('(define (external-hello x) (+ x 1))\n')
    init = directory / "components-init.ss"
    editor = Editor(directory, source, init=init, line_numbers="absolute", gutter=True)
    try:
        editor.wait_for(editor.label)
        editor.repl('(register-mode-line-segment! \'tag (lambda (context) "UI-TAG")) (register-gutter-marker! \'todo (lambda (context) (and (string-find (context-ref context \'text) "TODO" 0) "?"))) (define-minor-mode! \'compact "Compact" \'() \'((tab-width . 2))) (add-editor-hook! \'after-change \'changed (lambda (event context) (message! "CHANGE-HOOK")) \'(minor compact)) (define-buffer-view! \'summary "Summary" (lambda (context) (string-append "SOURCE " (document-name (context-ref context \'document)) "\\nREFRESHABLE\\n")) \'())')
        editor.wait_for_screen(lambda rows: "UI-TAG" in rows[22])
        editor.repl('(register-message-formatter! \'prefix (lambda (context) (string-append "MSG " (context-ref context \'text))))')
        editor.wait_for_screen(lambda rows: rows[23].startswith("MSG "))
        editor.leave_repl()
        editor.send(b"\x181")
        editor.wait_for_screen(lambda rows: "?" in rows[1] and "TODO marker" in rows[1])
        editor.command("compact-minor-mode")
        editor.wait_for_screen(lambda rows: "[Compact]" in rows[22])
        editor.send(b";")
        editor.wait_for("CHANGE-HOOK")
        editor.send(b"\x1f")
        editor.command("view-summary")
        editor.send(b"\x181")
        editor.wait_for_screen(lambda rows: "SOURCE ui.ss" in rows[0] and "REFRESHABLE" in rows[1])
        editor.send(b"g")
        editor.wait_for_screen(lambda rows: "SOURCE ui.ss" in rows[0])
        editor.send(b"q\x18buss\t")
        editor.wait_for_screen(lambda rows: any("Preview (read only)" in row for row in rows))
        editor.send(b"\r\x181")
        editor.wait_for_screen(lambda rows: "ui.ss" in rows[22])
        editor.command("project-find-symbol")
        editor.wait_for("Project symbol:")
        editor.send(b"exthlo\t")
        editor.wait_for_screen(lambda rows: any("Signature: (external-hello x)" in row for row in rows))
        editor.send(b"\r\x181")
        editor.wait_for_screen(lambda rows: "unopened.ss" in rows[22])
        editor.command("browse-themes")
        editor.send(b"n")
        editor.wait_for_raw(b"38;2;216;222;233")
        editor.send(b"q")
        editor.command("browse-themes")
        editor.send(b"n")
        editor.wait_for_screen(lambda rows: any("> midnight" in row for row in rows))
        editor.send(b"\x1b<" + b"\x0e" * 7 + b"e")
        editor.wait_for("default foreground")
        editor.send(b"#111111\r#222222\r")
        editor.wait_for_raw(b"38;2;17;17;17;48;2;34;34;34m")
        editor.send(b"s")
        editor.wait_for("New theme name:")
        editor.send(b"session-custom\r")
        editor.wait_for_screen(lambda rows: any("> session-custom" in row for row in rows))
        editor.send(b"\r")
        editor.wait_for("Theme accepted: session-custom")
        editor.command("persist-theme")
        editor.wait_for("Applied live")
        editor.command("save-customizations")
        editor.wait_for("Saved 1 selected customizations")
        editor.send(b"\x18bui.ss\r\x181")
        editor.wait_for_screen(lambda rows: "ui.ss" in rows[22])
        editor.quit()
    finally:
        editor.close()
    editor = Editor(directory, source, init=init, no_init=False, no_session=True)
    try:
        editor.wait_for_raw(b"38;2;17;17;17;48;2;34;34;34m")
        editor.send(b"\x18b\x1bp")
        editor.wait_for_screen(lambda rows: "ui.ss" in rows[23] and "buffer" in rows[23].lower())
        editor.send(b"\x07")
        editor.quit()
    finally:
        editor.close()
    print("Scheme UI providers, owned minor-mode hooks, generated views, fuzzy previews, unopened project symbols, theme browser and persistent history survive the real terminal and restart")

with tempfile.TemporaryDirectory(prefix="eryx-evolution-ui-") as temporary:
    directory = Path(temporary)
    project_a, project_b = directory / "a", directory / "b"
    project_a.mkdir()
    project_b.mkdir()
    (project_a / ".eryx-project").write_text("")
    (project_b / ".eryx-project").write_text("")
    checks = project_a / "checks.ss"
    checks.write_text('(define (versioned n) (+ n 1))\n(define-editor-test "related" (check-editor! "integer" (integer? (versioned 1))))\n(define-editor-test "unrelated" (check-editor! "other" #t))\n(associate-live-test! "related" \'((binding versioned)))\n(associate-live-test! "unrelated" \'((binding something-else)))\n')
    v2, v3 = project_a / "v2.ss", project_a / "v3.ss"
    v2.write_text('(define (versioned n) (+ n 2))\n')
    v3.write_text('(define (versioned n) (+ n 3))\n')
    b_file = project_b / "b.ss"
    b_file.write_text("workspace B\n")
    editor = Editor(directory, checks)
    try:
        editor.wait_for(editor.label)
        editor.command("run-test-buffer")
        editor.wait_for_screen(lambda rows: any("passed  unrelated" in row for row in rows))
        for candidate in (v2, v3):
            editor.send(b"\x18\x06" + str(candidate).encode() + b"\r\x181")
            editor.command("preview-live-change")
            editor.wait_for_screen(lambda rows: any("[ ] unrelated" in row for row in rows))
            editor.send(b"e")
            editor.wait_for("Live change accepted")
        editor.command("show-live-versions")
        editor.wait_for_screen(lambda rows: any("2  active" in row for row in rows) and any("1  active" in row for row in rows))
        editor.command("restore-live-version")
        editor.send(b"1\r")
        editor.wait_for("Restored live version 1")
        editor.repl('(message! (format "VERSION-RESULT ~a" (versioned 1)))')
        editor.wait_for("VERSION-RESULT 3")
        editor.send(b"\x18b" + str(checks).encode() + b"\r\x181\x1b<; unsaved\n")
        editor.command("diff-buffer-with-disk")
        editor.wait_for_screen(lambda rows: any("+; unsaved" in row for row in rows))
        assert not checks.read_text().startswith("; unsaved")
        editor.send(b"q\x181")
        editor.command("diff-buffers")
        editor.send(b"v2.ss\r\x181")
        editor.wait_for_screen(lambda rows: any("Buffer diff:" in row for row in rows) and any("+ n 2" in row for row in rows))
        editor.send(b"q\x181")
        editor.command("compile")
        editor.send(b"sleep 0.2; printf 'WORKSPACE-DONE\\n'\r")
        editor.wait_for("Started *Compilation*")
        editor.command("switch-project-workspace")
        editor.send(str(project_b).encode() + b"\r")
        editor.wait_for("Workspace: b (")
        editor.send(b"\x18\x06" + str(b_file).encode() + b"\r\x181\x1b<B UNSAVED\n")
        editor.wait_for_screen(lambda rows: "B UNSAVED" in rows[0])
        editor.command("switch-project-workspace")
        editor.send(str(project_a).encode() + b"\r")
        editor.wait_for("Workspace: a (")
        editor.send(b"\x18b*Compilation*\r\x181")
        editor.wait_for_screen(lambda rows: "complete" in rows[0] and any(row == "WORKSPACE-DONE" for row in rows))
        editor.quit()
        assert b_file.read_text() == "workspace B\n"
        assert not checks.read_text().startswith("; unsaved")
    finally:
        editor.close()
    editor = Editor(directory)  # restore primary and inactive workspace snapshots
    try:
        editor.wait_for("Restored session")
        editor.command("switch-project-workspace")
        editor.send(str(project_b).encode() + b"\r")
        editor.wait_for("Workspace: b (")
        editor.wait_for_screen(lambda rows: "B UNSAVED" in rows[0])
        editor.command("switch-project-workspace")
        editor.send(str(project_a).encode() + b"\r")
        editor.wait_for("Workspace: a (")
        editor.send(b"\x18b*Compilation*\r\x181")
        editor.wait_for_screen(lambda rows: "no job was resumed" in rows[0])
        editor.quit()
    finally:
        editor.close()
    # A versioned local package lock can be staged and replayed after restart.
    package = directory / "package"
    package.mkdir()
    (package / ".eryx-package.scm").write_text('(eryx-package 1 (name locked-terminal) (version "1.2.3") (modules ("main.ss")))\n')
    (package / "main.ss").write_text('(register-command! "locked-terminal-probe" "Locked probe" (lambda () (message! "LOCKED-READY")))\n')
    lock, init = directory / "packages.lock.scm", directory / "locked-init.ss"
    editor = Editor(directory, checks, init=init, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command("register-extension")
        editor.send(str(package).encode() + b"\r")
        editor.wait_for_screen(lambda rows: any("locked-terminal@1.2.3" in row for row in rows))
        editor.send(b"e")
        editor.wait_for("Extensions enabled")
        editor.command("write-extension-lock")
        editor.send(str(lock).encode() + b"\r")
        editor.wait_for("Locked 1 local packages")
        editor.command("enable-locked-extensions")
        editor.send(str(lock).encode() + b"\r")
        editor.wait_for("Extension enable queued")
        editor.command("persist-extension-lock")
        editor.wait_for("Applied live")
        editor.command("save-customizations")
        editor.wait_for("Saved 1 selected customizations")
        editor.quit()
    finally:
        editor.close()
    editor = Editor(directory, checks, init=init, no_init=False, no_session=True)
    try:
        editor.wait_for("Extensions enabled")
        editor.command("locked-terminal-probe")
        editor.wait_for("LOCKED-READY")
        editor.quit()
    finally:
        editor.close()
    print("Impact-selected tests, accepted version restoration, buffer/disk and buffer/buffer diffs, inactive workspace jobs and versioned package locks survive terminal workflows and process restarts")
