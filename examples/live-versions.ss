;; Evaluate this file, then edit example-greeting and preview a live change.
(define (example-greeting name)
  (string-append "Hello, " name))

(register-command! "example-greeting" "Exercise the current greeting implementation."
  (lambda () (message! (example-greeting "Eryx"))))

(define-editor-test "example greeting"
  (check-editor! "greeting" (example-greeting "Eryx") "Hello, Eryx"))
(associate-live-test! "example greeting"
  '((binding example-greeting) (command "example-greeting")))

;; A passing implementation change becomes an accepted live version.
;; A failing change restores existing bindings and owned registrations.
;; M-x show-change-impact refreshes the index and reviews lexical consumers.
;; M-x show-live-versions opens accepted history; RET compares retained source.
;; r restores the selected accepted image version after checking newer edits.
;; M-x diff-buffers compares unsaved buffers; diff-buffer-with-disk compares
;; the current buffer with its visited disk file. Neither command saves files.
