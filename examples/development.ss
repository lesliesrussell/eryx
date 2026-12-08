;; Open with ./eryx examples/development.ss and evaluate with M-x eval-buffer RET.
;; C-x g invokes the new command. Change "Hello" below, then evaluate this
;; function again to change its behavior. restore-binding can restore its prior
;; value after a redefinition. M-. on a name finds its source; M-, goes back.
(define (greeting who)
  (string-append "Hello, " who "!"))
(register-binding-documentation! 'greeting "Build a greeting for WHO.")
(register-command! "greet" "Display a greeting from the running editor."
  (lambda () (message! (greeting "Scheme"))))
(bind-prefix-key! #\g "greet")

;; Inspect this binding with M-x inspect-binding RET, then use inspect-child to explore it.
(define development-state (vector 'live (list 'editable 'inspectable)))

;; In the REPL (C-c C-z), evaluate (needs-pair 42) to create a source diagnostic.
;; Switch buffers with C-x b, then M-x jump-error RET jumps to the error, M-x next-stack-frame RET visits frames.
(define (needs-pair value)
  (+ 1 (car value)))

;; To try bounded evaluation, enter (let loop () (loop)) in the REPL.
;; C-x b returns to source; M-x resume-evaluation RET resumes; C-g cancels.
