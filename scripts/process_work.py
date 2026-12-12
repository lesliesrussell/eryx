"""Bounded local process work. Results are data; editor policy stays in Chez."""
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import stat
import sys
import tempfile
import time
from lsp_transport import publish, scheme

LIMIT = 2_000_000
TIMEOUT = 15


def run(directory, arguments, accepted=(0,), input_text=None, timeout=TIMEOUT, limit=LIMIT):
    # Private file input avoids blocking the editor on a full child stdin pipe.
    with tempfile.TemporaryFile() as source:
        if input_text is not None:
            source.write(input_text.encode('utf-8'))
            source.seek(0)
        child = None
        previous = {}
        cancelled = False
        def cancel(signum, frame):
            nonlocal cancelled
            cancelled = True
        for sig in (signal.SIGTERM, signal.SIGINT):
            previous[sig] = signal.signal(sig, cancel)
        try:
            if cancelled:
                raise InterruptedError('Process work cancelled')
            child = subprocess.Popen(arguments, cwd=directory, stdin=source,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                     start_new_session=True,
                                     env={**os.environ, 'GIT_TERMINAL_PROMPT': '0', 'GIT_PAGER': 'cat'})
            chunks = {child.stdout: bytearray(), child.stderr: bytearray()}
            size = 0
            deadline = time.monotonic() + timeout
            with selectors.DefaultSelector() as selector:
                for port in chunks:
                    os.set_blocking(port.fileno(), False)
                    selector.register(port, selectors.EVENT_READ)
                while selector.get_map() or child.poll() is None:
                    if cancelled:
                        raise InterruptedError('Process work cancelled')
                    if time.monotonic() >= deadline:
                        raise TimeoutError('Process exceeded its time limit')
                    for key, _ in selector.select(.02):
                        data = os.read(key.fd, 65536)
                        if not data:
                            selector.unregister(key.fileobj)
                            continue
                        size += len(data)
                        if size > limit:
                            raise ValueError('Process output exceeds its size limit')
                        chunks[key.fileobj].extend(data)
            out = chunks[child.stdout].decode('utf-8')
            err = chunks[child.stderr].decode('utf-8', errors='replace')
            if child.returncode not in accepted:
                raise ValueError(f'Process exited {child.returncode}: {err or out}')
            return out
        finally:
            # Also kill descendants retaining pipes after the direct child exits.
            if child is not None:
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                child.wait()
                child.stdout.close()
                child.stderr.close()
            for sig, handler in previous.items():
                signal.signal(sig, handler)


def git(directory, *arguments):
    return run(directory, ['git', '--no-pager', '--no-optional-locks', '--literal-pathspecs',
                          '-C', directory, '-c', 'core.quotePath=false', '-c', 'color.ui=false', *arguments])


def file_diff(directory, path, cached):
    return git(directory, 'diff', '--no-ext-diff', '--no-textconv', '--no-color', '--no-renames',
               *(['--cached'] if cached else []), '--', path)


def index_snapshot_timeout(_signum, _frame):
    raise TimeoutError("Index snapshot timed out")


def index_snapshots(paths, known):
    """Return regular file snapshots, omitting bytes whose metadata still matches."""
    rows = []
    remaining = 16 * 1024 * 1024
    for path in paths:
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        except FileNotFoundError:
            rows.append([path, False, False])
            continue
        with os.fdopen(fd, 'rb') as source:
            before = os.fstat(source.fileno())
            if not stat.S_ISREG(before.st_mode):
                raise ValueError(f'Index source is not a regular file: {path}')
            def key(info):
                return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns]
            stamp = key(before)
            if known.get(path) == stamp:
                text = False
            else:
                if before.st_size > remaining:
                    raise ValueError('Index snapshot exceeds its size limit')
                raw = source.read(before.st_size + 1)
                remaining -= len(raw)
                if remaining < 0:
                    raise ValueError('Index snapshot exceeds its size limit')
                text = raw.decode('utf-8')
            if key(os.stat(path)) != stamp or key(os.fstat(source.fileno())) != stamp:
                raise ValueError(f'Index source changed during scan: {path}')
            rows.append([path, stamp, text])
    return rows


def work(request):
    operation = request['operation']
    directory = request['directory']
    if operation == 'run':
        return {'text': run(directory, request['arguments'], request.get('accepted', [0]), request.get('input'), min(TIMEOUT, max(.1, request.get('timeout', TIMEOUT))))}
    if operation == 'index-snapshots':
        signal.signal(signal.SIGALRM, index_snapshot_timeout)
        signal.alarm(TIMEOUT)
        try:
            return {'rows': index_snapshots(request['paths'], request['known'])}
        finally:
            signal.alarm(0)
    if operation == 'diff':
        with tempfile.TemporaryDirectory() as temporary:
            a, b = Path(temporary) / 'before', Path(temporary) / 'after'
            a.write_text(request['before'], encoding='utf-8')
            b.write_text(request['after'], encoding='utf-8')
            return {'text': run(directory, ['diff', '-u', '-L', request['beforeLabel'], '-L', request['afterLabel'], str(a), str(b)], (0, 1))}
    # Resolve roots in the worker, including status invoked outside a Git view.
    directory = git(directory, 'rev-parse', '--show-toplevel').rstrip('\n')
    if operation == 'git-status' or operation == 'git-stage-file':
        if operation == 'git-stage-file':
            git(directory, 'add', '--', request['path'])
        records = git(directory, 'status', '--porcelain=v1', '-z', '--untracked-files=all').split('\0')
        entries, i = [], 0
        while i < len(records) and records[i]:
            status, path = records[i][:2], records[i][3:]
            i += 1
            original = False
            if 'R' in status or 'C' in status:
                original = records[i]
                i += 1
            if not (path.endswith('.eryx-lock') or ('.eryx-' in path and path.endswith('.tmp'))):
                entries.append([status, path, original])
        return {'directory': directory, 'entries': entries}
    cached = request.get('cached', False)
    if operation == 'git-apply-hunk':
        if git(directory, 'ls-files', '--stage', '-z') != request['index'] or file_diff(directory, request['path'], cached) != request['reviewedPatch']:
            raise ValueError('Index or file diff changed; refresh before staging')
        with tempfile.TemporaryDirectory() as temporary:
            patch = Path(temporary) / 'hunk.patch'
            patch.write_text(request['patch'], encoding='utf-8')
            flags = ['apply', '--cached', *(['--reverse'] if cached else [])]
            git(directory, *flags, '--check', str(patch))
            git(directory, *flags, str(patch))
    if operation in ('git-diff', 'git-apply-hunk'):
        selected = request.get('path')
        paths = [selected] if selected else [p for p in git(directory, 'diff', '--name-only', '-z', '--no-renames', *(['--cached'] if cached else [])).split('\0') if p]
        index = git(directory, 'ls-files', '--stage', '-z')
        patches = []
        size = len(index.encode('utf-8'))
        for path in paths:
            patch = file_diff(directory, path, cached)
            if cached:
                source = '' if '\ndeleted file mode ' in patch else git(directory, 'show', ':' + path)
            else:
                try:
                    with open(Path(directory) / path, 'rb') as stream:
                        raw = stream.read(LIMIT + 1)
                    if len(raw) > LIMIT:
                        raise ValueError('Diff source exceeds its size limit')
                    source = raw.decode('utf-8')
                except (FileNotFoundError, UnicodeDecodeError):
                    source = ''
            size += len(patch.encode('utf-8')) + len(source.encode('utf-8'))
            if size > LIMIT:
                raise ValueError('Diff snapshot exceeds its size limit')
            patches.append([path, patch, source])
        if index != git(directory, 'ls-files', '--stage', '-z'):
            raise ValueError('Index changed while reading diffs; refresh')
        return {'directory': directory, 'index': index, 'patches': patches}
    raise ValueError('Unknown process operation')


def main():
    source, destination = map(Path, sys.argv[1:])
    try:
        if source.stat().st_size > 16 * 1024 * 1024:
            raise ValueError('Process request exceeds its size limit')
        result = work(json.loads(source.read_text(encoding='utf-8')))
    except Exception as exc:
        result = {'error': str(exc)}
    publish(destination, scheme(result))


if __name__ == '__main__':
    main()
