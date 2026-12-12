"""Bounded subprocesses and reviewed Git mutation, without an editor or network."""
from pathlib import Path
import sys
import tempfile
import unittest

scripts = Path(__file__).resolve().parents[1] / 'scripts'
sys.path.insert(0, str(scripts))
import process_work as worker


class ProcessWork(unittest.TestCase):
    def test_separate_streams_and_accepted_exit(self):
        self.assertEqual(worker.run('.', [sys.executable, '-c', "import sys; print('out'); print('err', file=sys.stderr); sys.exit(1)"], (0, 1)), 'out\n')

    def test_timeout_even_after_parent_exit_with_pipe_holder(self):
        with self.assertRaises(TimeoutError):
            worker.run('.', [sys.executable, '-c', "import subprocess; subprocess.Popen(['sleep', '30'])"], timeout=.1)

    def test_output_cap(self):
        with self.assertRaisesRegex(ValueError, 'size limit'):
            worker.run('.', [sys.executable, '-c', "print('x' * 100000)"], limit=100)

    def test_input_and_error(self):
        self.assertEqual(worker.run('.', ['cat'], input_text='λ\n'), 'λ\n')
        with self.assertRaisesRegex(ValueError, 'exited 2'):
            worker.run('.', [sys.executable, '-c', 'raise SystemExit(2)'])

    def test_index_snapshots_reuse_unchanged_bytes_and_detect_replacement(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'source.ss'
            path.write_text('one', encoding='utf-8')
            name = str(path)
            _, stamp, text = worker.index_snapshots([name], {})[0]
            self.assertEqual(text, 'one')
            self.assertEqual(worker.index_snapshots([name], {name: stamp}), [[name, stamp, False]])
            replacement = path.with_suffix('.tmp')
            replacement.write_text('two', encoding='utf-8')
            replacement.replace(path)
            _, updated_stamp, text = worker.index_snapshots([name], {name: stamp})[0]
            self.assertNotEqual(updated_stamp, stamp)
            self.assertEqual(text, 'two')
            path.unlink()
            self.assertEqual(worker.index_snapshots([name], {name: stamp}), [[name, False, False]])

    def test_diff_labels_and_no_newline(self):
        data = worker.work(dict(operation='diff', directory='.', before='one', after='two', beforeLabel='left', afterLabel='right'))
        self.assertIn('--- left', data['text'])
        self.assertIn('No newline', data['text'])

    def test_git_review_stage_unstage_and_stale_refusal(self):
        with tempfile.TemporaryDirectory() as directory:
            def git(*args):
                return worker.git(directory, *args)
            git('init', '-q')
            git('config', 'user.email', 'test@example.invalid')
            git('config', 'user.name', 'Tests')
            path = Path(directory) / 'space:λ.ss'
            path.write_text('one', encoding='utf-8')
            git('add', '--', path.name)
            git('commit', '-qm', 'fixture')
            path.write_text('two', encoding='utf-8')
            request = dict(operation='git-diff', directory=directory, path=path.name)
            data = worker.work(request)
            self.assertEqual(data['patches'][0][2], 'two')
            apply = dict(request, operation='git-apply-hunk', index=data['index'], reviewedPatch=data['patches'][0][1], patch=data['patches'][0][1])
            worker.work(apply)
            self.assertEqual(git('show', ':' + path.name), 'two')
            staged = worker.work(dict(request, cached=True))
            worker.work(dict(apply, cached=True, index=staged['index'], reviewedPatch=staged['patches'][0][1], patch=staged['patches'][0][1]))
            self.assertEqual(git('show', ':' + path.name), 'one')
            path.write_text('three', encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'changed'):
                worker.work(apply)
            self.assertEqual(git('show', ':' + path.name), 'one')


if __name__ == '__main__':
    unittest.main()
