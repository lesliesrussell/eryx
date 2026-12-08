(define-editor-test "greeting command is installed"
  (check-editor! "command" (and (assoc "greeting" commands) #t)))
