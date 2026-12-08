;; Visit this file and run M-x run-test-buffer.
(define-editor-test "arithmetic in the running image"
  (check-editor! "sum" (+ 20 22) 42))

(define-editor-test "temporary editing workspace"
  (check-editor! "fresh buffer" buffer ""))
