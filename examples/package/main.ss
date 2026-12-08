(define-state greeting-count 0)
(register-command! "greeting" "Count greetings without restarting Eryx."
  (lambda ()
    (set! greeting-count (+ greeting-count 1))
    (message! (format "Hello from Eryx, greeting ~a" greeting-count))))
(define-editor-mode! 'greeting "Greeting" 'scheme '() '())
