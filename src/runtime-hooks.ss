;; Owned procedure composition is runtime infrastructure, independent of the REPL.
(define-state runtime-hook-bases (make-eq-hashtable))
(define-state runtime-hook-installed (make-eq-hashtable))
(define-state runtime-hook-layers (make-eq-hashtable))
(define (install-runtime-hook! owner name build)
  (let* ([current (top-level-value name)] [installed (hashtable-ref runtime-hook-installed name #f)]
         [base (if (eq? current installed) (hashtable-ref runtime-hook-bases name current) current)]
         [layers (hashtable-ref runtime-hook-layers name '())]
         [layers (if (assq owner layers)
                     (map (lambda (entry) (if (eq? owner (car entry)) (cons owner build) entry)) layers)
                     (append layers (list (cons owner build))))]
         ;; Build before publishing: a failing extension must not poison the registry.
         [wrapped (fold-left (lambda (procedure layer)
                    (let ([replacement ((cdr layer) procedure)])
                      (unless (procedure? replacement)
                        (error 'runtime-hook "Hook builder must return a procedure" name (car layer)))
                      replacement)) base layers)])
    (hashtable-set! runtime-hook-bases name base)
    (hashtable-set! runtime-hook-layers name layers)
    (hashtable-set! runtime-hook-installed name wrapped)
    (set-top-level-value! name wrapped)))
