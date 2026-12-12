"""Exercise the checkpoint writer's publication and conflict rules."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))
import checkpoint


class Checkpoint(unittest.TestCase):
    def test_conflicting_instance_keeps_both_snapshots(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "session.scm"
            checkpoint.apply(path, False, "first", "one", os.getpid())
            actual, applied = checkpoint.apply(path, False, "second", "two", os.getpid())
            self.assertTrue(applied)
            self.assertEqual(path.read_text(), "first")
            self.assertEqual(Path(actual).read_text(), "second")
            self.assertFalse(checkpoint.apply(path, "obsolete", False, "two", os.getpid())[1])
            self.assertEqual(path.read_text(), "first")

    def test_kill_before_replace_keeps_previous_checkpoint(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "session.scm"
            checkpoint.apply(path, False, "old", "one", os.getpid())
            program = """
import os, signal, sys
import checkpoint
def stop_before_replace(source, target):
    print('ready', flush=True)
    signal.pause()
checkpoint.os.replace = stop_before_replace
checkpoint.apply(sys.argv[1], 'old', 'new', 'one', os.getppid())
"""
            with subprocess.Popen([sys.executable, "-c", program, str(path)], cwd=SCRIPTS,
                                  stdout=subprocess.PIPE, text=True) as child:
                try:
                    import select
                    self.assertTrue(select.select([child.stdout], [], [], 5)[0])
                    self.assertEqual(child.stdout.readline().strip(), "ready")
                    child.kill()
                finally:
                    if child.poll() is None:
                        child.kill()
                    child.wait(timeout=5)
            self.assertEqual(path.read_text(), "old")
            self.assertTrue(checkpoint.apply(path, "old", "retry", "one", os.getpid())[1])
            self.assertEqual(path.read_text(), "retry")


if __name__ == "__main__":
    unittest.main()
