"""Crash and concurrent-process checks against actual Chez processes."""
import json
import os
import select
import signal
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def scheme_string(text):
    return json.dumps(str(text), ensure_ascii=False)


with tempfile.TemporaryDirectory(prefix="eryx-resilience-") as temporary:
    directory = Path(temporary)
    serial = 0

    def launch(body, state):
        global serial
        serial += 1
        script = directory / f"probe-{serial}.ss"
        script.write_text('(import (chezscheme))\n(define root ' + scheme_string(ROOT) + ')\n'
                          '(load (string-append root "/src/bootstrap.ss"))\n' + body)
        env = dict(os.environ, ERYX_STATE_DIR=str(state), ERYX_CLIPBOARD="internal")
        return subprocess.Popen(["chez", "--script", str(script)], stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)

    def ready(process):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            if select.select([process.stdout], [], [], 0.05)[0]:
                line = process.stdout.readline()
                if line == b"ready\n":
                    return
                if not line:
                    break
        raise AssertionError(f"Child did not become ready: {process.communicate(timeout=3)}")

    def finish(process):
        try:
            process.stdin.write(b"go\n")
            process.stdin.flush()
        except BrokenPipeError:
            pass
        out, err = process.communicate(timeout=8)
        assert process.returncode == 0, (out, err)
        return out.decode()

    destination = directory / "atomic.txt"
    for stage, expected in [("before-rename", "old"), ("after-rename", "new")]:
        destination.write_text("old")
        child = launch('''
(parameterize ([atomic-write-observer
  (lambda (stage path temporary)
    (when (eq? stage '%s)
      (display "ready\\n") (flush-output-port)
      (let loop () (sleep (make-time 'time-duration 10000000 0)) (loop))))])
  (atomic-write! %s "new"))
''' % (stage, scheme_string(destination)), directory / "atomic-state")
        try:
            ready(child)
            child.kill()
            child.communicate(timeout=3)
            assert destination.read_text() == expected, stage
            # A dead process cannot retain the advisory lock.
            writer = launch('(atomic-write! ' + scheme_string(destination) + ' "after-crash")\n', directory / "atomic-state")
            out, err = writer.communicate(timeout=5)
            assert writer.returncode == 0, (out, err)
            assert destination.read_text() == "after-crash"
        finally:
            if child.poll() is None:
                child.kill()
                child.communicate()
    print("SIGKILL before/after rename preserves complete files and releases file locks")

    state = directory / "shared-state"
    source = directory / "shared.ss"
    source.write_text("original")
    def concurrent_body(label):
        return '''
(open-file! %s)
(insert! %s)
(display "ready\\n") (flush-output-port) (get-line (current-input-port))
(autosave!)
(display (session-path)) (newline)
(display (recovery-path active-document)) (newline)
''' % (scheme_string(source), scheme_string(label))
    first = launch(concurrent_body("FIRST"), state)
    second = launch(concurrent_body("SECOND"), state)
    try:
        ready(first)
        ready(second)
        first_paths = finish(first).splitlines()
        second_paths = finish(second).splitlines()
        assert first_paths[0] != second_paths[0], (first_paths, second_paths)
        assert first_paths[1] != second_paths[1], (first_paths, second_paths)
        assert "FIRSToriginal" in Path(first_paths[0]).read_text()
        assert "SECONDoriginal" in Path(second_paths[0]).read_text()
        assert "FIRSToriginal" in Path(first_paths[1]).read_text()
        assert "SECONDoriginal" in Path(second_paths[1]).read_text()
        assert source.read_text() == "original"
    finally:
        for child in (first, second):
            if child.poll() is None:
                child.kill()
                child.communicate()
    print("Concurrent instances preserve independent session and recovery text")

    def saving_body(label):
        return '''
(open-file! %s) (insert! %s)
(display "ready\\n") (flush-output-port) (get-line (current-input-port))
(guard (condition [else (display (condition-text condition)) (newline)])
  (save-file!) (display "saved\\n"))
''' % (scheme_string(source), scheme_string(label))
    first = launch(saving_body("FIRST"), directory / "source-state-one")
    second = launch(saving_body("SECOND"), directory / "source-state-two")
    try:
        ready(first)
        ready(second)
        assert "saved" in finish(first)
        assert "File changed on disk" in finish(second)
        assert source.read_text() == "FIRSToriginal"
    finally:
        for child in (first, second):
            if child.poll() is None:
                child.kill()
                child.communicate()
    print("Concurrent source saves preserve the first write and reject the stale write")
