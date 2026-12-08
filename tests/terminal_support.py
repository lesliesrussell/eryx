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
    def __init__(self, directory, path=None, *, init=None, no_init=True, no_session=False, line_numbers="off", gutter=False, executable=None):
        environment = dict(os.environ)
        environment["ERYX_STATE_DIR"] = str(directory / "state")
        environment["ERYX_CLIPBOARD"] = "internal"
        environment["ERYX_LINE_NUMBERS"] = line_numbers
        environment["ERYX_GUTTER"] = "on" if gutter else "off"
        environment["ERYX_INIT"] = str(init or directory / "missing-init.ss")
        launcher = str(executable or ROOT / "eryx")
        args = [launcher]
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
            os.execve(launcher, args, environment)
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
