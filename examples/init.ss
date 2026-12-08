;; Everyday Eryx init. Try without installing:
;;   ERYX_INIT=examples/init.ss ./eryx
;; Install by copying this file to ~/.config/eryx/init.ss (or
;; $XDG_CONFIG_HOME/eryx/init.ss). M-x reload-init reloads it; --no-init bypasses it.
;; All registrations below replace their own names, so reloading is repeatable.

;; Appearance: change midnight to terminal to use your terminal's own colors.
(load-theme! 'midnight)
(set! gutter-enabled? #t)
(set! line-number-mode 'relative) ; #f, absolute, relative, or visual
(set! tab-width 2)
(set! wrap-lines? #f)              ; prose gets soft wrapping below

;; Apply defaults to new buffers and to buffers already open when init reloads.
;; Wrapping here changes display only; auto-fill-mode is an opt-in command.
(define (everyday-prose-buffer? document)
  (let ([path (document-path document)])
    (and path (exists (lambda (suffix) (string-ends? suffix path))
                      '(".txt" ".md" ".markdown" ".rst" ".org")))))
(define (everyday-buffer-defaults! document)
  (unless (document-ephemeral document)
    (set-buffer-local! 'fill-column 80 document)
    (set-buffer-local! 'tab-width (if (mode-derived? (document-mode document) 'scheme) 2 4) document)
    (set-buffer-local! 'wrap-lines? (and (everyday-prose-buffer? document) #t) document)))
(add-editor-hook! 'buffer-created 'everyday-defaults
  (lambda (event context) (everyday-buffer-defaults! (context-ref context 'document))))
(for-each everyday-buffer-defaults! documents)

;; A small, useful gutter cue. Existing diagnostic/change markers take priority.
(register-gutter-marker! 'everyday-todo
  (lambda (context)
    (and (string=? (context-ref context 'default) " ")
         (or (string-find (context-ref context 'text) "TODO" 0)
             (string-find (context-ref context 'text) "FIXME" 0)) "?")))

;; Keep standard editing keys intact. C-c plus a letter is our personal prefix.
(register-command! "edit-init" "Open the init file Eryx actually loaded."
  (lambda () (open-file! init-path)))
(register-command! "everyday-clean-whitespace" "Remove trailing whitespace as an undoable edit; save separately."
  delete-trailing-whitespace!)
(register-command! "everyday-help" "Show the everyday configuration's key guide."
  (lambda ()
    (workflow-popup! "*Everyday Eryx*"
      (string-append
        "Everyday Eryx\nq dismisses this buffer; C-g cancels commands/prompts.\n\n"
        "C-c i   Edit this init       M-x reload-init   Reload it\n"
        "C-c h   This guide          C-c w             Trim trailing whitespace\n"
        "C-c l   Start configured LSP (only on request)\n\n"
        "C-x C-f Find file           C-x C-s           Save buffer\n"
        "C-x b   Switch buffer       C-x C-b           Buffer list\n"
        "C-x 2/3 Split below/right   C-x o / C-x 1     Other window / keep one\n"
        "C-l     Middle/top/bottom   M-x revert-buffer Reload from disk\n"
        "C-SPC   Set mark            C-x SPC           Rectangle mark mode\n"
        "C-w/M-w Kill/copy selection C-y               Yank (rectangles keep shape)\n"
        "C-x r k/y/o/c/t             Kill/yank/open/clear/string rectangle\n"
        "C-s/C-r Search              M-x query-replace Replace with review\n"
        "C-x p f Project files      M-x grep           Search project\n"
        "C-x p d Project directory  m/u; C/R/D/M      Mark/unmark; review file actions\n"
        "C-x r m/b Bookmark set/jump M-x diff-buffers   Compare buffers\n"
        "M-x describe-bindings      Current keys      M-x describe-function  Help\n\n"
        "Scheme: C-x C-e last expression; C-M-x definition; C-c C-z REPL.\n"
        "M-x theme-browser previews colors; M-x auto-fill-mode wraps typed prose.\n"
        "M-x undo reverses cleanup and grouped rectangle edits.\n") 'help)))

;; Explicit local executables, no server startup until C-c l. Adjust these argv
;; lists to match software you already installed. Missing executables report an
;; error; this init never installs packages or starts shell jobs on load.
(define everyday-lsp-commands
  '(("c" "clangd") ("cpp" "clangd") ("rust" "rust-analyzer")
    ("python" "pylsp")
    ("javascript" "typescript-language-server" "--stdio")
    ("javascriptreact" "typescript-language-server" "--stdio")
    ("typescript" "typescript-language-server" "--stdio")
    ("typescriptreact" "typescript-language-server" "--stdio")))
(register-command! "everyday-start-lsp" "Start the configured local server for this file's language and project."
  (lambda ()
    (let* ([language (buffer-language-id active-document)]
           [entry (and language (assoc language everyday-lsp-commands))])
      (cond [(equal? language "scheme") (message! "Scheme uses Eryx's live Chez tools; no external server needed")]
            [(not entry) (error 'everyday-lsp "Add this language to everyday-lsp-commands in your init")]
            [(exists (lambda (server) (and (memq (language-server-state server) '(starting ready))
                                           (server-matches-document? server active-document))) language-servers)
             (message! "A language server is already starting or ready; use lsp-restart to restart it")]
            [else (start-language-server! (cdr entry) language)]))))
(bind-global-key-sequence! '(#\x03 #\i) "edit-init")
(bind-global-key-sequence! '(#\x03 #\h) "everyday-help")
(bind-global-key-sequence! '(#\x03 #\w) "everyday-clean-whitespace")
(bind-global-key-sequence! '(#\x03 #\l) "everyday-start-lsp")

;; Optional: make whitespace cleanup happen automatically before each save.
;; This changes source text; keep it commented unless that is your preference.
;; (add-editor-hook! 'before-save 'everyday-trim
;;   (lambda (event context)
;;     (unless (or (rectangle-mark-active?) (not (and (= (point-min) 0) (= (point-max) (string-length buffer)))))
;;       (delete-trailing-whitespace!))))
;; Disable again with: (remove-editor-hook! 'before-save 'everyday-trim)

;; Optional: explicit color override, then M-x persist-theme to stage it for init.
;; (set-theme-face! 'comment "#a6b1c2" "#202632")
;; Keep full output in ordinary buffers. The echo area below the mode line is
;; reserved for short messages and prompts; no permanent output split is added.
