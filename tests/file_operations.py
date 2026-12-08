"""Filesystem worker checks; all mutations stay in disposable fixtures."""
import importlib.util
import os
from pathlib import Path
import stat
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
spec = importlib.util.spec_from_file_location("worker", Path(__file__).resolve().parents[1] / "scripts/file_operations.py")
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)


class FileOperations(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / "source"
        self.source.write_bytes(b"\x00\xffbinary\n")
        self.target = self.root / "target"
        worker.cancelled = False

    def preview(self, action, sources=None, **kwargs):
        return worker.prepare(dict(action=action, sources=[str(p) for p in (sources or [self.source])], **kwargs), self.root / "private")[0]

    def test_copy_binary_and_undo(self):
        path = self.preview("copy", destination=str(self.target))
        worker.apply(path)
        self.assertEqual(self.target.read_bytes(), self.source.read_bytes())
        worker.undo(path)
        self.assertFalse(self.target.exists())
        self.assertEqual((path.parent / "retained-0").read_bytes(), self.source.read_bytes())

    def test_tree_with_symlink(self):
        tree = self.root / "tree"
        tree.mkdir()
        (tree / "data").write_bytes(b"\xff")
        (tree / "link").symlink_to("data")
        path = self.preview("copy", [tree], destination=str(self.target))
        worker.apply(path)
        self.assertTrue((self.target / "link").is_symlink())
        self.assertEqual(os.readlink(self.target / "link"), "data")
        worker.undo(path)

    def test_rename_and_delete_keep_bytes(self):
        for action in ("rename", "delete"):
            with self.subTest(action=action):
                folder = self.root / "private"
                if folder.exists():
                    # Prior journals remain; use a new directory for each review.
                    folder.rename(self.root / "old-private")
                path = self.preview(action, **({"destination": str(self.target)} if action == "rename" else {}))
                worker.apply(path)
                self.assertFalse(self.source.exists())
                worker.undo(path)
                self.assertEqual(self.source.read_bytes(), b"\x00\xffbinary\n")

    def test_chmod_and_undo(self):
        previous = stat.S_IMODE(self.source.stat().st_mode)
        path = self.preview("chmod", mode=0o600)
        worker.apply(path)
        self.assertEqual(stat.S_IMODE(self.source.stat().st_mode), 0o600)
        worker.undo(path)
        self.assertEqual(stat.S_IMODE(self.source.stat().st_mode), previous)

    def test_chmod_retains_verification_access(self):
        with self.assertRaises(ValueError):
            self.preview("chmod", mode=0)
        self.assertEqual(self.source.read_bytes(), b"\x00\xffbinary\n")

    def test_stale_second_source_prevents_all_mutations(self):
        second = self.root / "second"
        second.write_text("before")
        self.target.mkdir()
        path = self.preview("rename", [self.source, second], destination=str(self.target))
        second.write_text("after")
        with self.assertRaises(ValueError):
            worker.apply(path)
        self.assertTrue(self.source.exists())
        self.assertEqual(list(self.target.iterdir()), [])

    def test_destination_created_after_preview_is_preserved(self):
        path = self.preview("rename", destination=str(self.target))
        self.target.write_text("external")
        with self.assertRaises(ValueError):
            worker.apply(path)
        self.assertEqual(self.target.read_text(), "external")
        self.assertTrue(self.source.exists())

    def test_exclusive_publication_conflict_preserves_destination(self):
        self.target.write_text("external")
        with self.assertRaises(OSError):
            worker.rename_exclusive(self.source, self.target)
        self.assertTrue(self.source.exists())
        self.assertEqual(self.target.read_text(), "external")

    def test_intermediate_failure_rolls_back(self):
        second = self.root / "second"
        second.write_text("two")
        self.target.mkdir()
        path = self.preview("rename", [self.source, second], destination=str(self.target))
        with self.assertRaises(RuntimeError):
            worker.apply(path, fail_after=1)
        self.assertTrue(self.source.exists())
        self.assertTrue(second.exists())
        self.assertEqual(list(self.target.iterdir()), [])
        self.assertEqual(worker.load_plan(path)["state"], "rolled-back")
        worker.undo(path, recovery=True)  # Recovery is repeatable.

    def test_undo_refuses_external_changes(self):
        path = self.preview("copy", destination=str(self.target))
        worker.apply(path)
        self.target.write_text("external")
        with self.assertRaises(ValueError):
            worker.undo(path)
        self.assertEqual(self.target.read_text(), "external")

    def test_interrupted_publication_and_restoration(self):
        path = self.preview("rename", destination=str(self.target))
        plan = worker.load_plan(path)
        plan["state"] = "applying"
        plan["rows"][0]["phase"] = "intent"
        worker.save_plan(path, plan)
        worker.rename_exclusive(self.source, self.target)
        worker.undo(path, recovery=True)
        self.assertTrue(self.source.exists())
        # Simulate a crash after the reverse rename, before the journal update.
        plan["rows"][0]["phase"] = "undo-intent"
        worker.save_plan(path, plan)
        worker.undo(path, recovery=True)
        self.assertTrue(self.source.exists())

    def test_interrupted_chmod(self):
        path = self.preview("chmod", mode=0o700)
        plan = worker.load_plan(path)
        previous = plan["rows"][0]["before"]["identity"][5]
        plan["state"] = "applying"
        plan["rows"][0]["phase"] = "intent"
        worker.save_plan(path, plan)
        os.chmod(self.source, 0o700)
        worker.undo(path, recovery=True)
        self.assertEqual(stat.S_IMODE(self.source.stat().st_mode), previous)

    def test_changed_source_during_publication_is_not_adopted(self):
        path = self.preview("rename", destination=str(self.target))
        original = worker.rename_exclusive
        def changed(source, destination):
            Path(source).write_text("external")
            original(source, destination)
        with patch.object(worker, "rename_exclusive", changed):
            with self.assertRaises(ValueError):
                worker.apply(path)
        self.assertEqual(worker.load_plan(path)["state"], "needs-recovery")
        self.assertEqual(self.target.read_text(), "external")


if __name__ == "__main__":
    unittest.main()
