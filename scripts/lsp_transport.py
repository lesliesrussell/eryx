"""Nonblocking LSP stdio framing supervisor; Scheme owns editor policy.

The mailbox carries JSON requests and data-only Scheme responses. No response is
executed. Files are private, atomically published, size bounded and consumed once.
"""
import json
import math
import os
from pathlib import Path
import selectors
import signal
import subprocess
import sys
import time

LIMIT = 16 * 1024 * 1024


def scheme(value, depth=0):
    if depth > 80:
        raise ValueError("JSON nesting limit exceeded")
    if value is None:
        return "json-null"
    if isinstance(value, bool):
        return "#t" if value else "#f"
    if isinstance(value, str):
        return '"' + "".join('\\"' if c == '"' else '\\\\' if c == '\\' else
                             f"\\x{ord(c):x};" if ord(c) < 32 else c for c in value) + '"'
    if isinstance(value, (int, float)):
        if isinstance(value, float) and not math.isfinite(value):
            raise ValueError("Nonfinite JSON number")
        return repr(value)
    if isinstance(value, list):
        return "#(" + " ".join(scheme(v, depth + 1) for v in value) + ")"
    if isinstance(value, dict):
        return "(" + " ".join(f"({scheme(k)} . {scheme(v, depth + 1)})" for k, v in value.items()) + ")"
    raise ValueError("Unsupported JSON value")


class Frames:
    def __init__(self, scheme_diagnostics=False):
        self.scheme_diagnostics = scheme_diagnostics
        self.buffer = bytearray()
        self.expected = None

    def feed(self, data):
        self.buffer.extend(data)
        messages = []
        while True:
            if self.expected is None:
                boundary = self.buffer.find(b"\r\n\r\n")
                if boundary < 0:
                    if len(self.buffer) > 8192:
                        raise ValueError("LSP header too large")
                    break
                headers = {}
                for line in self.buffer[:boundary].decode("ascii").split("\r\n"):
                    key, value = line.split(":", 1)
                    key = key.lower()
                    if key in headers:
                        raise ValueError("Duplicate LSP header")
                    headers[key] = value.strip()
                length = headers.get("content-length", "")
                if not length.isdecimal() or not 0 <= int(length) <= LIMIT:
                    raise ValueError("Invalid LSP Content-Length")
                content_type = headers.get("content-type", "application/vscode-jsonrpc; charset=utf-8").lower()
                if "charset=" in content_type and content_type.split("charset=", 1)[1].strip() not in ("utf-8", "utf8"):
                    raise ValueError("Unsupported LSP charset")
                self.expected = int(length)
                del self.buffer[:boundary + 4]
            if len(self.buffer) < self.expected:
                break
            body = bytes(self.buffer[:self.expected])
            del self.buffer[:self.expected]
            self.expected = None
            message = json.loads(body.decode("utf-8"))
            # scheme-langserver 2.3.0 omits the version on unsolicited diagnostics.
            if (self.scheme_diagnostics and isinstance(message, dict)
                    and message.keys() == {"method", "params"}
                    and message["method"] == "textDocument/publishDiagnostics"
                    and isinstance(message["params"], dict)):
                message["jsonrpc"] = "2.0"
            if not isinstance(message, dict) or message.get("jsonrpc") != "2.0":
                raise ValueError("Invalid JSON-RPC message")
            messages.append(message)
        return messages


def publish(path, text):
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(text + "\n", encoding="utf-8")
    temporary.replace(path)


def supervise(directory):
    config = json.loads((directory / "config.json").read_text())
    child = None
    stopped = False
    reason = "stopped"
    serial = 0

    def stop(_signum, _frame):
        nonlocal stopped
        stopped = True

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        child = subprocess.Popen(config["command"], cwd=config["root"], stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True, bufsize=0)
        for port in (child.stdin, child.stdout, child.stderr):
            os.set_blocking(port.fileno(), False)
        parser, pending, stderr = Frames(config.get("schemeDiagnostics", False)), bytearray(), bytearray()
        selector = selectors.DefaultSelector()
        selector.register(child.stdout, selectors.EVENT_READ, "output")
        selector.register(child.stderr, selectors.EVENT_READ, "errors")
        while not stopped:
            try:
                os.kill(config["parent"], 0)
            except ProcessLookupError:
                reason = "editor exited"
                break
            if (directory / "stop").exists():
                break
            requests = sorted(directory.glob("*.request.json"))
            if len(requests) > 512:
                raise ValueError("Too many queued LSP messages")
            for request in requests[:16]:
                if request.stat().st_size > LIMIT:
                    raise ValueError("Outgoing LSP message exceeds limit")
                body = request.read_bytes()
                json.loads(body)
                pending.extend(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body)
                request.unlink()
                if len(pending) > LIMIT * 2:
                    raise ValueError("LSP server is not consuming input")
            if pending:
                try:
                    written = os.write(child.stdin.fileno(), pending[:65536])
                    del pending[:written]
                except BlockingIOError:
                    pass
            for key, _ in selector.select(0.02):
                data = os.read(key.fileobj.fileno(), 65536)
                if not data:
                    selector.unregister(key.fileobj)
                    if key.data == "output":
                        reason = "server closed output"
                        stopped = True
                    continue
                if key.data == "errors":
                    stderr.extend(data)
                    stderr = stderr[-131072:]
                    (directory / "stderr.log").write_bytes(stderr)
                else:
                    for message in parser.feed(data):
                        serial += 1
                        if len(list(directory.glob("*.response.scm"))) > 512:
                            raise ValueError("Client response queue exceeded limit")
                        publish(directory / f"{serial:012d}.response.scm", scheme(message))
    except Exception as error:
        reason = str(error)
    finally:
        if child is not None:
            try:
                os.killpg(child.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                child.wait(timeout=1)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.wait()
            for port in (child.stdin, child.stdout, child.stderr):
                port.close()
        publish(directory / "state.scm", scheme({"state": "stopped", "reason": reason}))


if __name__ == "__main__":
    supervise(Path(sys.argv[1]))
