;; Advisory locks are kernel-owned and released even when a process is killed.
(define-state native-lock-flock (foreign-procedure "flock" (int int) int))
(define-state held-file-locks (make-parameter '()))
(define-state state-write-baselines (make-hashtable string-hash string=?))
(define-state state-write-forks (make-hashtable string-hash string=?))
(define-state state-instance-id (format "~a-~a" (get-process-id) (time-nanosecond (current-time))))
(define-state session-read-override (make-parameter #f))
(define (string-ends? suffix text)
  (and (<= (string-length suffix) (string-length text))
       (string=? suffix (substring text (- (string-length text) (string-length suffix)) (string-length text)))))
(define (file-lock-path path)
  (string-append (path-parent path) "/." (path-last path) ".eryx-lock"))
(define (with-file-lock! path thunk)
  (let ([path (absolute-path path)])
    (if (member path (held-file-locks)) (thunk)
      (let* ([lock-path (file-lock-path path)]
             [port (begin (when (file-symbolic-link? lock-path) (error 'save "Lock path is a symlink" lock-path))
                          (open-file-output-port lock-path (file-options no-fail no-truncate) 'none #f))]
             [fd (port-file-descriptor port)])
        (dynamic-wind (lambda () (void))
          (lambda ()
            (unless (= 0 (native-lock-flock fd 6)) (error 'save "File is being written by another Eryx instance" path))
            (parameterize ([held-file-locks (cons path (held-file-locks))]) (thunk)))
          (lambda () (native-lock-flock fd 8) (close-port port)))))))
(define (state-managed-path? path)
  (let ([base (string-append (absolute-path state-directory) "/")] [name (path-last path)])
    (and (string-prefix? base (absolute-path path))
      (or (string=? name "session.scm") (string=? name "keyboard-macros.scm") (string-ends? ".recovery" name)
          (string-find name ".recovery.instance-" 0) (string-prefix? "session.scm.instance-" name)
          (string-prefix? "keyboard-macros.scm.instance-" name)))))
(define (state-file-path path)
  (or (hashtable-ref state-write-forks (absolute-path path) #f) path))
(define (capture-state-baselines!)
  (when (file-directory? state-directory)
    (for-each (lambda (name)
      (let ([path (absolute-path (string-append state-directory "/" name))])
        (when (and (state-managed-path? path) (not (hashtable-contains? state-write-baselines path)))
          (guard (condition [else (void)])
            (hashtable-set! state-write-baselines path (and (file-exists? path) (read-text-file path))))))) (directory-list state-directory))))
(capture-state-baselines!)
(install-runtime-hook! 'resilience 'atomic-write!
  (lambda (base)
    (lambda (path text)
      (let ([path (absolute-path (state-file-path path))])
        (with-file-lock! path
          (lambda ()
            (let* ([managed? (state-managed-path? path)]
                   [previous (hashtable-ref state-write-baselines path #f)]
                   [disk (and managed? (file-exists? path) (read-text-file path))])
              (if (and managed? (not (equal? disk previous)))
                  (let ([fork (string-append path ".instance-" state-instance-id)])
                    (with-file-lock! fork (lambda () (base fork text)))
                    (hashtable-set! state-write-forks path fork)
                    (hashtable-set! state-write-baselines fork text)
                    (message! (string-append "Concurrent state retained separately: " (path-last fork))) fork)
                  (begin (base path text) (when managed? (hashtable-set! state-write-baselines path text)) path)))))))))
(install-runtime-hook! 'resilience 'save-file!
  (lambda (base) (lambda ()
    (unless filename (error 'save "Use save-as to give this buffer a filename"))
    (with-file-lock! filename base))))
(install-runtime-hook! 'resilience 'save-as!
  (lambda (base) (lambda (path) (with-file-lock! path (lambda () (base path))))))
(install-runtime-hook! 'resilience 'session-path
  (lambda (base) (lambda () (or (session-read-override) (state-file-path (base))))))
(install-runtime-hook! 'resilience 'recovery-path
  (lambda (base) (lambda (document) (state-file-path (base document)))))
(install-runtime-hook! 'resilience 'keyboard-macros-path
  (lambda (base) (lambda () (state-file-path (base)))))
(define (read-state-datum path)
  (call-with-input-file path
    (lambda (port) (let ([data (read port)])
      (unless (eof-object? (read port)) (error 'recovery "Unexpected trailing data in state file" path)) data))))
(define (show-recovery-files!)
  (popup-text! "*Recovery Files*"
    (string-append "Eryx recovery and concurrent-instance files\nM-x recover-session-file reads a chosen session; recovery files are Scheme data.\n\n"
      (if (file-directory? state-directory)
        (apply string-append (map (lambda (name) (string-append (safe-text name) "\n"))
          (filter (lambda (name) (state-managed-path? (string-append state-directory "/" name))) (sort string<? (directory-list state-directory))))) ""))))
(define (install-daily-commands!)
  (install-gutter-commands!) (install-safety-commands!) (install-job-commands!) (install-directory-commands!)
  (register-command! "list-recovery-files" "List recovery data and state preserved from concurrent instances." show-recovery-files!)
  (register-command! "recover-session-file" "Merge a chosen session file while preserving modified buffers."
    (lambda () (begin-prompt! "Session file to recover: "
      (lambda (path) (parameterize ([session-read-override (absolute-path path)]) (restore-session!))) path-completions '()))))
(install-runtime-hook! 'resilience 'remove-recovery!
  (lambda (base) (lambda (document)
    (let ([path (absolute-path (recovery-path document))])
      (when (file-exists? path)
        (with-file-lock! path
          (lambda ()
            (when (equal? (read-text-file path) (hashtable-ref state-write-baselines path #f))
              (base document) (hashtable-set! state-write-baselines path #f)))))))))
