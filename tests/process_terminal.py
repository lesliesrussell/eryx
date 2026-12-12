"""Slow subprocesses leave input responsive; delayed clipboard input is guarded."""
from terminal_support import *

with tempfile.TemporaryDirectory(prefix='eryx-process-ui-') as temporary:
    directory = Path(temporary)
    source = directory / 'source.txt'
    source.write_text('original\n')
    init = directory / 'init.ss'
    # Override only clipboard transport, exercising production dispatch and guards.
    init.write_text('''
(set! system-clipboard-enabled? #t)
(set! clipboard-reader #f)
(set! clipboard-writer queue-system-clipboard-write!)
(set! system-clipboard-copy-command '#("python3" "-c" "import sys; sys.stdin.read()"))
(set! system-clipboard-paste-command '#("python3" "-c" "import time; time.sleep(.5); print('CLIPBOARD', end='')"))
(register-command! "pending-processes" "Report pending process callbacks."
 (lambda () (message! (format "PENDING ~a" (length process-work-items)))))
(register-command! "test-clipboard" "Enable deterministic clipboard transport."
 (lambda () (set! system-clipboard-enabled? #t) (set! clipboard-reader #f)
  (set! clipboard-writer queue-system-clipboard-write!) (message! "CLIPBOARD-READY")))
(register-command! "slow-process" "Test background process responsiveness."
 (lambda () (start-process-work! "*Slow Process*"
  (list (cons "operation" "run") (cons "directory" (current-directory))
    (cons "arguments" '#("python3" "-c" "import time; time.sleep(30)")))
  (lambda (data) (message! "SHOULD-NOT-COMPLETE")))))
''')
    editor = Editor(directory, source, init=init, no_init=False, no_session=True)
    try:
        editor.wait_for(editor.label)
        editor.command('slow-process')
        editor.wait_for('Started *Slow Process*')
        editor.send(b'RESPONSIVE')
        editor.wait_for_screen(lambda rows: any('RESPONSIVEoriginal' in row for row in rows))
        editor.send(b'\x07')
        editor.command('pending-processes')
        editor.wait_for('PENDING 0')
        # Configure after startup, which deliberately honors the test harness's
        # internal clipboard environment setting.
        editor.command('test-clipboard')
        editor.wait_for('CLIPBOARD-READY')
        editor.send(b'\x19')
        editor.wait_for('Started *Clipboard Read*')
        editor.send(b'EDIT')
        editor.wait_for('paste cancelled')
        assert not any('CLIPBOARD' in line for line in editor.screen.lines)
        editor.send(b'\x19')
        editor.wait_for_screen(lambda rows: any('EDITCLIPBOARD' in row for row in rows))
        assert source.read_text() == 'original\n'
        editor.quit()
    finally:
        editor.close()
print('Slow process input/cancellation and stale clipboard protection pass in the real terminal')
