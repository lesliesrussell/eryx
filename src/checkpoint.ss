;; One writer per editor. Capture serialized state before handing it to the worker.
(define-state checkpoint-job #f)
(define-state checkpoint-counter 0)
(define (checkpoint-row path text kind)
  (let* ([path (absolute-path (state-file-path path))]
         [baseline (hashtable-ref state-write-baselines path #f)])
    (and (not (equal? baseline text)) (vector path baseline text kind))))
(define (checkpoint-rows)
  (remember-document!)
  (append
    (filter-map (lambda (document)
      (let ([path (recovery-path document)])
        (if (table-text=? (document-table document) (document-saved document))
            (and (member (absolute-path path) recovery-written) (checkpoint-row path #f 'recovery))
            (checkpoint-row path (recovery-checkpoint-text document) 'recovery)))) documents)
    (if session-enabled?
        (filter values (list (checkpoint-row (session-path) (session-checkpoint-text) 'session)
          (let ([text (workspace-checkpoint-text)])
            (and text (checkpoint-row (workspace-state-path) text 'workspace)))))
        '())))
(define (start-idle-checkpoint!)
  (unless checkpoint-job
    (let ([rows (checkpoint-rows)])
      (when (pair? rows)
        (set! checkpoint-counter (+ checkpoint-counter 1))
        ;; Stage the request on the local temp volume, separate from the state directory.
        (let* ([instance (format "~a-~a" state-instance-id checkpoint-counter)]
               [directory (string-append (or (getenv "TMPDIR") "/tmp") "/eryx-checkpoint-" instance)]
               [input (string-append directory "/request.json")]
               [output (string-append directory "/result.scm")])
          (mkdir directory #o700)
          (call-with-output-file input (lambda (port)
            (display (json-text (list (cons "instance" instance) (cons "parent" (get-process-id))
              (cons "rows" (list->vector (map (lambda (row)
                (vector (vector-ref row 0) (vector-ref row 1) (vector-ref row 2))) rows))))) port)))
          (let-values ([(to from errors pid) (open-process-ports
            (string-append "exec python3 " (shell-quote (absolute-path (string-append root "/scripts/checkpoint.py")))
              " " (shell-quote input) " " (shell-quote output) " 2>/dev/null") 'none #f)])
            (close-port to) (close-port errors)
            (set! checkpoint-job (vector from output input directory rows))))))))
(define (accept-checkpoint-row! row result)
  (let ([requested (vector-ref row 0)] [text (vector-ref row 2)] [kind (vector-ref row 3)]
        [actual (vector-ref result 0)] [applied? (vector-ref result 1)] [failure (vector-ref result 2)])
    (when failure (log-evaluation! (string-append "Checkpoint: " failure)))
    (when applied?
      (unless (string=? requested actual)
        (hashtable-set! state-write-forks requested actual)
        (message! (string-append "Concurrent state retained separately: " (path-last actual))))
      (hashtable-set! state-write-baselines actual text)
      (case kind
        [(session) (set! last-session-content (cons actual text))]
        [(workspace) (set! workspace-saved-content (cons actual text))]
        [(recovery)
         (set! recovery-written (if text (cons actual (remove actual recovery-written))
                                         (remove actual recovery-written)))]))))
(define (service-checkpoint!)
  (when (and checkpoint-job (input-port-ready? (vector-ref checkpoint-job 0)))
    (let* ([job checkpoint-job] [output (vector-ref job 1)])
      (close-port (vector-ref job 0))
      (set! checkpoint-job #f)
      (dynamic-wind (lambda () (void))
        (lambda ()
          (if (file-exists? output)
              (for-each accept-checkpoint-row! (vector-ref job 4)
                (vector->list (read-state-datum output)))
              (message! "Checkpoint worker exited before reporting completion")))
        (lambda ()
          (for-each (lambda (path) (when (file-exists? path) (delete-file path)))
            (list output (vector-ref job 2) (string-append output ".tmp")))
          (delete-directory (vector-ref job 3)))))))
(define (finish-idle-checkpoint!)
  ;; Explicit state writes must observe the worker's baseline before publishing.
  (let loop ()
    (service-checkpoint!)
    (when checkpoint-job
      (sleep (make-time 'time-duration 10000000 0))
      (loop))))
(install-runtime-hook! 'checkpoint 'atomic-write!
  (lambda (base) (lambda (path text)
    (when (state-managed-path? path) (finish-idle-checkpoint!))
    (base path text))))
(install-runtime-hook! 'checkpoint 'remove-recovery!
  (lambda (base) (lambda (document)
    (finish-idle-checkpoint!) (base document))))
(install-runtime-hook! 'checkpoint 'autosave!
  (lambda (base) (lambda () (finish-idle-checkpoint!) (base))))
