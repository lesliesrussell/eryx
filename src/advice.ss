;; Public named advice composes in a single owner-keyed runtime layer.
(define-state editor-advice '()) ; target,name,kind,procedure,depth,enabled?
(define (remove-runtime-hook! owner name)
  (let* ([current (top-level-value name)] [installed (hashtable-ref runtime-hook-installed name #f)]
         [base (if (eq? current installed) (hashtable-ref runtime-hook-bases name current) current)]
         [layers (remp (lambda (entry) (eq? owner (car entry))) (hashtable-ref runtime-hook-layers name '()))]
         [wrapped (fold-left (lambda (procedure layer) ((cdr layer) procedure)) base layers)])
    (hashtable-set! runtime-hook-bases name base) (hashtable-set! runtime-hook-layers name layers)
    (hashtable-set! runtime-hook-installed name wrapped) (set-top-level-value! name wrapped)))
(define (rebuild-advice! target)
  ;; Consult the registry on invocation, so owned registry restoration and test
  ;; workspaces immediately restore advice behavior without stale closures.
  (install-runtime-hook! 'named-advice target (lambda (base) (lambda args
    (let ([entries (sort (lambda (a b) (< (vector-ref a 4) (vector-ref b 4)))
      (filter (lambda (entry) (and (eq? target (vector-ref entry 0)) (vector-ref entry 5))) (map cdr editor-advice)))])
      (apply (fold-right (lambda (entry next)
        (let ([procedure (vector-ref entry 3)])
          (case (vector-ref entry 2)
            [(before) (lambda args (apply procedure args) (apply next args))]
            [(after) (lambda args (call-with-values (lambda () (apply next args))
              (lambda results (apply procedure args) (apply values results))))]
            [(around) (lambda args (apply procedure next args))]
            [(filter-args) (lambda args (let ([arguments (apply procedure args)])
              (unless (list? arguments) (error 'advice "Argument filter must return a list")) (apply next arguments)))]
            [(filter-return) (lambda args (call-with-values (lambda () (apply next args)) procedure))]))) base entries) args))))))
(define (advice-add! target name kind procedure . depth)
  (unless (and (symbol? target) (top-level-bound? target) (procedure? (top-level-value target)) (symbol? name)
    (memq kind '(before after around filter-args filter-return)) (procedure? procedure)
    (or (null? depth) (and (integer? (car depth)) (exact? (car depth))))) (error 'advice "Invalid advice declaration"))
  (let ([key (list target name)])
    (set! editor-advice (append (remp (lambda (entry) (equal? key (car entry))) editor-advice)
      (list (cons key (vector target name kind procedure (if (pair? depth) (car depth) 0) #t))))))
  (rebuild-advice! target) name)
(define (advice-remove! target name)
  (set! editor-advice (remp (lambda (entry) (equal? (list target name) (car entry))) editor-advice))
  (rebuild-advice! target))
(define (advice-enable! target name enabled?)
  (unless (boolean? enabled?) (error 'advice "Enabled state must be boolean"))
  (let ([entry (assoc (list target name) editor-advice)])
    (unless entry (error 'advice "Unknown named advice" name))
    (set! editor-advice (map (lambda (old) (if (eq? old entry)
      (let ([value (cdr old)]) (cons (car old) (vector target name (vector-ref value 2) (vector-ref value 3) (vector-ref value 4) enabled?))) old)) editor-advice))
    (rebuild-advice! target)))
(define (list-advice!)
  (workflow-popup! "*Advice*" (string-append "Named Eryx advice\n"
    (apply string-append (map (lambda (entry) (format "~s  ~s  ~s depth ~a  ~a\n" (vector-ref entry 0) (vector-ref entry 1)
      (vector-ref entry 2) (vector-ref entry 4) (if (vector-ref entry 5) "enabled" "disabled"))) (map cdr editor-advice)))) 'special))
(define (install-advice-commands!) (register-command! "list-advice" "Inspect named advice, ordering and enabled states." list-advice!))
(set! extension-registry-names (unique-module-symbols (append extension-registry-names '(editor-advice))))
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(editor-advice))))
