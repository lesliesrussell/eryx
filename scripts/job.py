"""Supervise one noninteractive project command and its process group."""
import os
import signal
import subprocess
import sys
import threading

root, command, status_path = sys.argv[1:]
child = None
cancelled = False

def cancel(_signal, _frame):
    global cancelled
    cancelled = True
    if child is not None and child.poll() is None:
        try:
            os.killpg(child.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        def force():
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        timer = threading.Timer(1, force)
        timer.daemon = False
        timer.start()

signal.signal(signal.SIGTERM, cancel)
signal.signal(signal.SIGINT, cancel)
code = 127
try:
    child = subprocess.Popen(command, shell=True, cwd=root, stdin=subprocess.DEVNULL,
                             stdout=sys.stdout, stderr=sys.stdout, start_new_session=True)
    if cancelled:
        cancel(signal.SIGTERM, None)
    code = child.wait()
except Exception as exc:
    print(f"Project command failed: {exc}", flush=True)
finally:
    temporary = status_path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as stream:
        stream.write(f"{'cancelled' if cancelled else 'done'} {code}\n")
    os.replace(temporary, status_path)
