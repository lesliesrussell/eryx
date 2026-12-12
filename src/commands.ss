(define-state commands '())
(define-state keymap '())
(define-state prefix-keymap '())
(define-state prompt-label #f)
(define-state prompt-text "")
(define-state prompt-point 0)
(define-state prompt-callback #f)
(define-state prompt-completions #f)
(define-state prompt-history '())
(define-state repl-history '())
(define-state prompt-history-index -1)
(define-state prompt-draft "")
(define-state prefix-pending? #f)
(define-state quit-armed? #f)
(define-state command-history '())
(define-state prompt-update-procedure #f)
(define-state prompt-cancel-procedure #f)
(define (register-command! name documentation procedure)
  (let ([old (assoc name commands)])
    (when (and old (not (eq? (caddr old) procedure)))
      (let* ([entry (assoc name command-history)] [history (if entry (cdr entry) '())])
        (set! command-history
          (cons (cons name (cons old (if (> (length history) 19) (list-head history 19) history)))
                (filter (lambda (entry) (not (string=? name (car entry)))) command-history))))))
  (set! commands (cons (list name documentation procedure)
                      (filter (lambda (entry) (not (string=? name (car entry)))) commands))))
(define (restore-command! name)
  (let ([entry (assoc name command-history)])
    (unless (and entry (pair? (cdr entry))) (error 'restore-command "No previous command version" name))
    (set! commands (cons (cadr entry) (filter (lambda (entry) (not (string=? name (car entry)))) commands)))
    (set! command-history (cons (cons name (cddr entry))
                           (filter (lambda (entry) (not (string=? name (car entry)))) command-history)))
    (message! (string-append "Restored command " name))))
(define (bind-key! key command)
  (set! keymap (cons (cons key command)
                    (filter (lambda (entry) (not (equal? key (car entry)))) keymap))))
(define (bind-prefix-key! key command)
  (set! prefix-keymap (cons (cons key command)
                    (filter (lambda (entry) (not (equal? key (car entry)))) prefix-keymap))))
(define (execute-command! name)
  (guard (c [else (report-error! c)])
    (let ([entry (assoc name commands)])
      (unless entry (error 'command "Unknown command" name))
      (when (top-level-bound? 'run-editor-hooks!) (run-editor-hooks! 'pre-command active-document (cons 'command name)))
      (note-repeat-command! name)
      ((caddr entry)))))
(define-state active-minibuffer-history-key #f)
(define (minibuffer-history-key label)
  (let ([default (string-find label " (default" 0)] [colon (string-find label ":" 0)])
    (substring label 0 (or default colon (string-length label)))))
(define (begin-prompt! label callback completions history)
  (when (and prompt-label (top-level-bound? 'recursive-minibuffers?) recursive-minibuffers?) (push-minibuffer-frame!))
  (set! active-minibuffer-history-key (minibuffer-history-key label))
  (end-edit-group!)
  (set! prompt-label label)
  (set! prompt-text "")
  (set! prompt-point 0)
  (set! prompt-callback callback)
  (set! prompt-completions completions)
  (set! prompt-history (if (pair? history) history
                         (let ([entry (assoc active-minibuffer-history-key minibuffer-histories)]) (if entry (cdr entry) '()))))
  (set! prompt-history-index -1)
  (set! prompt-draft "")
  (set! prompt-update-procedure #f)
  (set! prompt-cancel-procedure #f))
(define (cancel-prompt! . abandon)
  (let ([callback prompt-cancel-procedure])
  (set! prompt-label #f)
  (set! prompt-callback #f)
  (set! prefix-pending? #f)
  (set! prompt-update-procedure #f)
  (set! prompt-cancel-procedure #f)
  (when (and callback (pair? abandon) (car abandon)) (callback))
  (when (top-level-bound? 'pop-minibuffer-frame!) (pop-minibuffer-frame!))))
(define (prompt-insert! text)
  (set! prompt-text (string-append (substring prompt-text 0 prompt-point) text
                                  (substring prompt-text prompt-point (string-length prompt-text))))
  (set! prompt-point (+ prompt-point (string-length text))))
(define (string-prefix? prefix text)
  (and (<= (string-length prefix) (string-length text))
       (string=? prefix (substring text 0 (string-length prefix)))))
(define (complete-prompt!)
  (when prompt-completions
    (let* ([choices (if (procedure? prompt-completions)
                        (prompt-completions prompt-text) prompt-completions)]
           [matches (filter (lambda (name) (string-prefix? prompt-text name)) choices)])
      (cond [(null? matches) (message! "No completions")]
            [(null? (cdr matches))
             (set! prompt-text (car matches)) (set! prompt-point (string-length prompt-text))]
            [else
             (let loop ([n (string-length prompt-text)])
               (if (and (for-all (lambda (s) (< n (string-length s))) matches)
                        (for-all (lambda (s) (char=? (string-ref s n) (string-ref (car matches) n))) matches))
                   (loop (+ n 1))
                   (begin (set! prompt-text (substring (car matches) 0 n))
                          (set! prompt-point n))))
             (popup-text! "*Completions*" (apply string-append (map (lambda (s) (string-append s "\n")) matches)))
             (set! evaluation-visible? #t)
             (message! "Possible completions in *Completions*; type more and press TAB")]))))
(define (path-completions text)
  (guard (c [else '()])
    (let* ([parent (path-parent text)]
           [directory (if (string=? parent "") "." parent)]
           [prefix (if (string=? parent "") "" (string-append parent "/"))])
      (map (lambda (name)
             (let ([path (string-append prefix name)])
               (if (file-directory? (absolute-path path)) (string-append path "/") path)))
           (directory-list (absolute-path directory))))))
(define (prompt-history! direction)
  (when (= prompt-history-index -1) (set! prompt-draft prompt-text))
  (set! prompt-history-index
    (max -1 (min (+ prompt-history-index direction) (- (length prompt-history) 1))))
  (set! prompt-text (if (= prompt-history-index -1) prompt-draft
                        (list-ref prompt-history prompt-history-index)))
  (set! prompt-point (string-length prompt-text)))
(define (handle-prompt-key! key)
  (let ([before prompt-text] [before-session prompt-callback])
  (cond [(and (pair? key) (eq? (car key) 'paste)) (prompt-insert! (cdr key))]
        [(and search-origin (memv key '(#\x13 #\x12)))
         (repeat-search! (if (eqv? key #\x13) 1 -1))]
        [else
  (case key
    [(escape #\x03) (cancel-prompt! #t) (message! "Prompt cancelled")]
    [(#\return)
     (let ([text prompt-text] [callback prompt-callback])
       (unless (string=? text "")
         (let* ([entry (assoc active-minibuffer-history-key minibuffer-histories)]
                [history (cons text (filter (lambda (old) (not (string=? old text))) (if entry (cdr entry) '())))])
           (set! minibuffer-histories
             (cons (cons active-minibuffer-history-key (if (> (length history) 100) (list-head history 100) history))
                   (filter (lambda (entry) (not (equal? active-minibuffer-history-key (car entry)))) minibuffer-histories)))))
       (cancel-prompt!)
       (guard (c [else (report-error! c)]) (callback text)))]
    [(#\newline) (prompt-insert! "\n")]
    [(meta-x) (when (and (top-level-bound? 'recursive-minibuffers?) recursive-minibuffers?) (read-extended-command!))]
    [(#\tab) (complete-prompt!)]
    [(up #\x10 meta-p) (prompt-history! 1)]
    [(down #\x0e meta-n) (prompt-history! -1)]
    [(left #\x02) (set! prompt-point (max 0 (- prompt-point 1)))]
    [(right #\x06) (set! prompt-point (min (string-length prompt-text) (+ prompt-point 1)))]
    [(home #\x01) (set! prompt-point 0)]
    [(end #\x05) (set! prompt-point (string-length prompt-text))]
    [(#\x08) (popup-text! "*Help*" "Minibuffer: RET accepts, TAB completes, C-g cancels.\nC-a/C-e move, C-b/C-f move, C-k kills to end, C-y yanks.\nM-p/M-n and Up/Down browse history.\n")]
    [(#\x04 delete)
     (when (< prompt-point (string-length prompt-text))
       (set! prompt-text (string-append (substring prompt-text 0 prompt-point)
                                      (substring prompt-text (+ prompt-point 1) (string-length prompt-text)))))]
    [(#\x0b)
     (kill-new! (substring prompt-text prompt-point (string-length prompt-text)) #f #f)
     (set! prompt-text (substring prompt-text 0 prompt-point))]
    [(#\x19)
     (prompt-insert! (if clipboard-reader (clipboard-reader)
                         (if (pair? kill-ring) (car kill-ring) clipboard-text)))]
    [(#\delete)
     (when (> prompt-point 0)
       (set! prompt-text (string-append (substring prompt-text 0 (- prompt-point 1))
                                        (substring prompt-text prompt-point (string-length prompt-text))))
       (set! prompt-point (- prompt-point 1)))]
    [else (when (and (char? key) (char>=? key #\space)) (prompt-insert! (string key)))])])
  (when (and prompt-label (eq? before-session prompt-callback) prompt-update-procedure (not (string=? before prompt-text)))
    (prompt-update-procedure prompt-text))))
(define (repl!) (run-scheme!))
(define (command-palette!) (read-extended-command!))
(define (show-help!) (describe-bindings!))
(define (list-buffers!)
  (remember-document!)
  (log-evaluation!
    (apply string-append
      (map (lambda (d) (format "~a ~a~a\n" (if (eq? d active-document) ">" " ")
                                (or (document-path d) (document-name d))
                                (if (string=? (document-text d) (document-saved d)) "" " *"))) documents)))
  (set! evaluation-visible? #t))
(define (install-default-commands!)
  (set! commands '()) (set! keymap '()) (set! prefix-keymap '())
  (for-each (lambda (entry) (apply register-command! entry))
    (list
      (list "open-file" "Open or create a file; Tab completes paths."
            (lambda () (begin-prompt! "Open: " open-file! path-completions '())))
      (list "save-file" "Save atomically; refuse conflicting disk changes." (lambda () (save-file!)))
      (list "save-as" "Save buffer to a new filename."
            (lambda () (begin-prompt! "Save as: " save-as! path-completions '())))
      (list "revert-buffer" "Revert this buffer from disk; confirm discarding edits. Undo restores previous text." (lambda () (revert-buffer!)))
      (list "reload-file" "Reload disk text; undo restores previous edits." (lambda () (reload-file!)))
      (list "recover-buffer" "Restore this buffer's crash recovery snapshot." (lambda () (recover-document!)))
      (list "autosave" "Write recovery snapshots for every modified buffer." (lambda () (autosave!)))
      (list "next-buffer" "Switch to the next open buffer." (lambda () (next-buffer!)))
      (list "switch-buffer" "Switch by buffer name or full file path."
            (lambda () (begin-prompt! "Buffer: " switch-buffer!
                         (map (lambda (d) (or (document-path d) (document-name d))) documents) '())))
      (list "list-buffers" "List buffers and unsaved changes." (lambda () (list-buffers!)))
      (list "scratch" "Switch to the shared scratch buffer."
            (lambda () (switch-buffer! "*scratch*")))
      (list "repl" "Evaluate Scheme interactively in the editor's environment." (lambda () (repl!)))
      (list "eval-expression" "Highlight and evaluate the smallest expression at point." (lambda () (evaluate-at-point!)))
      (list "eval-last-form" "Evaluate the preceding top-level form." (lambda () (evaluate-last-form!)))
      (list "eval-buffer" "Evaluate every form in this buffer." (lambda () (evaluate-buffer!)))
      (list "forward-expression" "Move past the next expression." (lambda () (forward-expression!)))
      (list "backward-expression" "Move to the preceding expression." (lambda () (backward-expression!)))
      (list "up-expression" "Move to the enclosing expression." (lambda () (up-expression!)))
      (list "indent-line" "Indent the current Scheme line." (lambda () (indent-line!)))
      (list "edit-init" "Open your init file, creating its parent directory if needed."
        (lambda ()
          (let ([path (absolute-path init-path)])
            (ensure-directory! (path-parent path))
            (open-file! path))))
      (list "reload-init" "Evaluate the configured init.ss again." (lambda () (reload-init!)))
      (list "toggle-output" "Visit *Messages*; repeat to return to the editing buffer."
            (lambda () (toggle-messages!)))
      (list "show-messages" "Visit the full evaluation and message history." (lambda () (show-messages!)))
      (list "output-older" "Scroll the evaluation history upward."
            (lambda () (unless (string=? (document-name active-document) "*Messages*") (show-messages!))
                       (move-line! -1)))
      (list "output-newer" "Scroll the evaluation history downward."
            (lambda () (unless (string=? (document-name active-document) "*Messages*") (show-messages!))
                       (move-line! 1)))
      (list "help" "Show commands and their documentation." (lambda () (show-help!)))
      (list "command-palette" "Run a named command; Tab shows completions." (lambda () (command-palette!)))
      (list "quit" "Quit; repeat to discard unsaved changes in all buffers." (lambda () (request-quit!)))))
  (install-development-commands!)
  (install-eryx-commands!))
(define (binding-command! label action)
  (let ([name (identifier-at-point)])
    (if name (action name) (begin-prompt! label action (environment-names) '()))))
(define (install-development-commands!)
  (for-each (lambda (entry) (apply register-command! entry))
    (list
      (list "search" "Incremental forward search; C-s repeats, Enter accepts, Escape cancels."
            (lambda () (incremental-search! 1)))
      (list "search-backward" "Incremental backward search; C-r repeats."
            (lambda () (incremental-search! -1)))
      (list "set-mark" "Set the selection anchor; motion extends the selection." (lambda () (set-mark!)))
      (list "select-all" "Select the entire buffer." (lambda () (select-all!)))
      (list "copy" "Copy the region to the clipboard." (lambda () (copy-region!)))
      (list "cut" "Cut the region to the clipboard." (lambda () (cut-region!)))
      (list "paste" "Paste clipboard text as one undoable edit." (lambda () (paste!)))
      (list "undo" "Undo an edit group." (lambda () (undo!)))
      (list "redo" "Redo an undone edit group." (lambda () (redo!)))
      (list "complete-identifier" "Complete Scheme identifiers with lexical context, signatures, and documentation." (lambda () (complete-identifier!)))
      (list "complete-or-indent" "Indent leading whitespace; otherwise complete an identifier." (lambda () (smart-tab!)))
      (list "describe-binding" "Show value, signature, arity, documentation and source."
            (lambda () (binding-command! "Describe binding: " describe-binding!)))
      (list "inspect-binding" "Inspect a binding and navigate its object structure."
            (lambda () (binding-command! "Inspect binding: " inspect-binding!)))
      (list "inspect-child" "Inspect a field, index, car or cdr of the focused object."
            (lambda () (begin-prompt! "Inspect child: " inspect-child! #f '())))
      (list "inspect-back" "Return to the parent inspected object." (lambda () (inspect-back!)))
      (list "find-definition" "Jump to a binding's source, including unsaved evaluated source."
            (lambda () (binding-command! "Definition: " find-definition!)))
      (list "jump-forward" "Return forward through tracked live source locations." (lambda () (jump-forward!)))
      (list "jump-back" "Return from a definition or diagnostic jump." (lambda () (jump-back!)))
      (list "restore-binding" "Restore the previous value recorded by live evaluation."
            (lambda () (begin-prompt! "Restore binding: " restore-binding!
                         (map (lambda (entry) (symbol->string (car entry))) binding-history) '())))
      (list "restore-command" "Restore the previous registered implementation of a command."
            (lambda () (begin-prompt! "Restore command: " restore-command! (map car command-history) '())))
      (list "find-command-definition" "Jump to the current implementation of a named command."
            (lambda () (begin-prompt! "Command source: " find-command-definition! (map car commands) '())))
      (list "inspect-command" "Inspect a named command's closure and captured variables."
            (lambda () (begin-prompt! "Inspect command: "
                         (lambda (name)
                           (let ([entry (assoc name commands)])
                             (unless entry (error 'inspect-command "Unknown command" name))
                             (set! inspector-focus (inspect/object (caddr entry)))
                             (set! inspector-history '()) (describe-inspector!))) (map car commands) '())))
      (list "describe-command" "Show a command's documentation and implementation arity."
            (lambda () (begin-prompt! "Describe command: "
                         (lambda (name)
                           (let ([entry (assoc name commands)])
                             (unless entry (error 'describe "Unknown command" name))
                             (set! evaluation-visible? #t)
                             (log-evaluation! (format "~a\n~a\n~a" name (cadr entry) (arity-description (caddr entry))))))
                         (map car commands) '())))
      (list "resume-evaluation" "Give a paused Chez engine another execution budget." (lambda () (resume-evaluation!)))
      (list "cancel-evaluation" "Drop the paused computation; earlier effects remain." (lambda () (cancel-evaluation!)))
      (list "show-diagnostics" "Show the latest error and its stack frames." (lambda () (show-diagnostics!)))
      (list "jump-error" "Jump to the most recent evaluation error's source." (lambda () (jump-diagnostic! 0)))
      (list "next-error" "Jump to the next recorded evaluation error."
            (lambda () (jump-diagnostic! (+ diagnostic-index 1))))
      (list "next-stack-frame" "Navigate to the next stack frame with source." (lambda () (next-diagnostic-frame!)))
      (list "save-session" "Save open buffers, positions, histories and unsaved work." (lambda () (save-session!)))
      (list "restore-session" "Merge the saved session without overwriting modified open files." (lambda () (restore-session!))))))
