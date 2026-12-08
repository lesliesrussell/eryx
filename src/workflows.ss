;; Shared helpers for editor-native development workflows.
(define-state workflow-counter 0)
(define (workflow-directory!)
  (set! workflow-counter (+ workflow-counter 1))
  (let ([path (format "~a/workflows/~a-~a" state-directory (get-process-id) workflow-counter)])
    (ensure-directory! path) path))
(define (workflow-run directory arguments . accepted)
  (let* ([temporary (workflow-directory!)] [out (string-append temporary "/stdout")]
         [err (string-append temporary "/stderr")]
         [command (string-append "cd " (shell-quote directory) " && "
                    (let loop ([args arguments]) (if (null? args) "" (string-append (shell-quote (car args))
                      (if (null? (cdr args)) "" (string-append " " (loop (cdr args)))))))
                    " > " (shell-quote out) " 2> " (shell-quote err))]
         [code (system command)] [text (if (file-exists? out) (read-text-file out) "")]
         [error-text (if (file-exists? err) (read-text-file err) "")]
         [codes (if (pair? accepted) (car accepted) '(0))])
    (dynamic-wind (lambda () (void))
      (lambda () (unless (memv code codes) (error 'process (safe-text (string-append error-text text)) arguments code)) text)
      (lambda () (when (file-exists? out) (delete-file out)) (when (file-exists? err) (delete-file err))
                 (delete-directory temporary)))))
(define (workflow-diff before after before-label after-label)
  (let* ([temporary (workflow-directory!)] [a (string-append temporary "/before")] [b (string-append temporary "/after")])
    (dynamic-wind (lambda () (void))
      (lambda ()
        (call-with-output-file a (lambda (port) (display before port)))
        (call-with-output-file b (lambda (port) (display after port)))
        (workflow-run temporary (list "diff" "-u" "-L" before-label "-L" after-label a b) '(0 1)))
      (lambda () (when (file-exists? a) (delete-file a)) (when (file-exists? b) (delete-file b)) (delete-directory temporary)))))
(define (workflow-popup! name text mode . point)
  (let* ([document (popup-text! name text)]
         [window (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))])
    (set-buffer-mode! document mode)
    (document-point-set! document (if (pair? point) (car point) 0))
    (when window (editor-window-point-set! window (document-point document)) (select-window! window)) document))
(define (workflow-document path)
  (find (lambda (document) (equal? path (document-path document))) documents))
(define (workflow-activate-preserving! thunk)
  (let ([original active-document] [window selected-window])
    (dynamic-wind (lambda () (void)) thunk
      (lambda ()
        (when (memq original documents)
          (when (and window window-root (memq window (window-leaves window-root))) (select-window! window))
          (activate-document! original))))))
(define (workflow-mode! name label bindings)
  (unless (mode-record name) (define-editor-mode! name label 'special bindings '())))
(define workflow-workspace-names
  '(documents active-document window-root selected-window buffer-mru running? status echo-message evaluation-lines
    diagnostic-highlight evaluation-highlight search-highlight search-origin search-direction last-search
    selected-project-root last-project-root kill-ring kill-ring-index last-yank clipboard-text clipboard-reader clipboard-writer
    current-theme theme-overrides editor-themes problem-navigation problem-navigation-index line-number-mode gutter-enabled? wrap-lines? tab-width editor-accent evaluation-fuel hook-fuel render-buffer! handle-key! token-color
    definition-locations binding-history command-history binding-documentation evaluation-change-history
    macro-recording? macro-recorded-reverse macro-recorded-count macro-sequence-start last-keyboard-macro macro-play-vector macro-play-position macro-play-remaining repeat-target
    commands keymap prefix-keymap help-keymap scheme-keymap project-keymap project-goto-keymap editor-modes
    global-key-overrides configured-buffers live-tests prefix-pending? universal-argument argument-digits? last-command this-command
    prompt-label prompt-text prompt-point prompt-callback prompt-completions prompt-history prompt-history-index
    prompt-draft prompt-update-procedure prompt-cancel-procedure prompt-candidate-session
    active-evaluation last-evaluation-job repl-awaiting? messages-return-document))
(define (workflow-copy-registry name value)
  (if (eq? name 'editor-modes) (map (lambda (entry) (cons (car entry) (vector-copy (cdr entry)))) value) value))
(define (workflow-capture-workspace)
  (map (lambda (name) (cons name (workflow-copy-registry name (top-level-value name))))
    (filter top-level-bound? workflow-workspace-names)))
(define (workflow-restore-workspace! state)
  (for-each (lambda (entry) (set-top-level-value! (car entry) (cdr entry))) state))
