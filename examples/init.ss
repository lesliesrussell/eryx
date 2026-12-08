;; Copy to ~/.config/eryx/init.ss, or launch with:
;; ERYX_INIT=examples/init.ss ./eryx
;; M-x reload-init RET re-evaluates it. ./eryx --no-init bypasses it.
(set! editor-accent "\x1b;[32m")

(register-command! "insert-greeting"
  "Insert a greeting from your personal init file."
  (lambda () (insert! "; Hello from my live Chez Scheme editor!\n")))
(bind-key! #\! "insert-greeting")

;; Commands and keymaps are ordinary Scheme data and procedures.
;; Re-evaluating this file replaces the command and binding in place.
(register-command! "edit-init" "Open my startup customization file."
  (lambda () (open-file! init-path)))
