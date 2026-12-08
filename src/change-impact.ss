(define-state live-test-associations '())
(define-state live-change-impacts (make-weak-eq-hashtable))
(define-state impact-symbol-cache (make-weak-eq-hashtable))
(define-state impact-procedure-cache (make-weak-eq-hashtable))
(define (associate-live-test! name selectors)
  (unless (and (string? name) (list? selectors)
    (for-all (lambda (selector) (and (list? selector) (= (length selector) 2)
      (case (car selector) [(binding) (symbol? (cadr selector))] [(command) (string? (cadr selector))]
        [(module) (or (symbol? (cadr selector)) (string? (cadr selector)))] [else #f]))) selectors))
    (error 'test-association "Use (binding NAME), (command NAME), or (module NAME/PATH) selectors"))
  (let ([selectors (map (lambda (selector)
    (if (and (eq? (car selector) 'module) (string? (cadr selector)))
        (list 'module (absolute-path (if (path-absolute? (cadr selector)) (cadr selector) (string-append (project-root) "/" (cadr selector))))) selector)) selectors)])
    (set! live-test-associations (cons (cons name selectors) (remp (lambda (entry) (string=? name (car entry))) live-test-associations)))))
(define (location-symbols location)
  (if (not location) '()
    (or (hashtable-ref impact-symbol-cache location #f)
      (let* ([text (location-text location)] [a (max 0 (location-start location))] [b (min (string-length text) (location-end location))]
             [symbols (delete-duplicates (filter-map (lambda (token) (and (eq? (vector-ref token 2) 'atom) (vector-ref token 3)))
                        (scan-scheme (substring text a b))))])
        (hashtable-set! impact-symbol-cache location symbols) symbols))))
(define (location-refers? location names)
  (and location (exists (lambda (name) (member (symbol->string name) (location-symbols location))) names)))
(define (procedure-impact-location procedure)
  (and (procedure? procedure)
    (let ([cached (hashtable-ref impact-procedure-cache procedure #f)])
      (if cached (car cached)
        (let ([location (guard (condition [else #f])
          (let ([source (((inspect/object procedure) 'code) 'source-object)])
            ;; Keep preview bounded: inspect retained annotations, without rereading
            ;; and checksumming bootstrap files separately for every callback.
            (and source (source-location (if (source-object? source) source (source 'value))))))])
          (hashtable-set! impact-procedure-cache procedure (list location)) location)))))
(define (change-source-command-names forms)
  (let walk ([datum (map annotation-datum forms)])
    (cond [(not (pair? datum)) '()]
          [(memq (car datum) '(quote quasiquote syntax quasisyntax)) '()]
          [(and (eq? (car datum) 'register-command!) (pair? (cdr datum)) (string? (cadr datum))) (list (cadr datum))]
          [else (append (walk (car datum)) (walk (cdr datum)))])))
(define (live-change-impact change)
  (let* ([parsed (read-source (live-change-text change) (live-change-document change) (live-change-offset change)
                  (live-change-path change) (live-change-snapshot change))]
         [direct (module-definition-names parsed)]
         [cache (hashtable-ref project-symbol-indexes (project-root) #f)]
         [definitions (append definition-locations (if cache (indexed-definitions cache) '()))]
         [names (let loop ([names direct])
           (let ([next (unique-module-symbols (append names (filter-map (lambda (entry)
                 (and (location-refers? (cadr entry) names) (car entry))) definitions)))])
             (if (= (length next) (length names)) names (loop next))))]
         [command-names (delete-duplicates (append
           (change-source-command-names (vector-ref parsed 1))
           (filter-map (lambda (entry) (and (location-refers? (procedure-impact-location (caddr entry)) names) (car entry))) commands)))]
         [modules (let loop ([modules (filter-map (lambda (entry)
             (and (or (equal? (eryx-module-path (cdr entry)) (live-change-path change))
                      (exists (lambda (name) (memq name names)) (eryx-module-definitions (cdr entry)))) (car entry))) eryx-modules)])
           (let ([next (unique-module-symbols (append modules (filter-map (lambda (entry)
             (and (exists (lambda (dependency) (memq dependency modules)) (eryx-module-dependencies (cdr entry))) (car entry))) eryx-modules)))])
             (if (= (length next) (length modules)) modules (loop next))))]
         [affected '()] [unknown 0])
    (define (note! kind name location)
      (cond [(not location) (set! unknown (+ unknown 1))]
            [(location-refers? location names) (set! affected (append affected (list (vector kind name location))))]))
    (for-each (lambda (entry) (note! 'command (car entry) (procedure-impact-location (caddr entry)))) commands)
    (for-each (lambda (entry) (note! 'hook (car entry) (procedure-impact-location (vector-ref (cdr entry) 1)))) editor-hooks)
    (for-each (lambda (entry) (note! 'view (car entry) (procedure-impact-location (vector-ref (cdr entry) 1)))) editor-buffer-views)
    (for-each (lambda (entry) (when (procedure? (cdr entry)) (note! 'ui (car entry) (procedure-impact-location (cdr entry))))) editor-ui-providers)
    (for-each (lambda (entry) (note! 'test (car entry) (vector-ref (cdr entry) 2))) live-tests)
    (for-each (lambda (entry)
      (when (exists (lambda (key) (member (cdr key) command-names)) (vector-ref (cdr entry) 2))
        (set! affected (append affected (list (vector 'mode (car entry) #f)))))) editor-modes)
    (for-each (lambda (entry)
      (when (exists (lambda (key) (member (cdr key) command-names)) (vector-ref (cdr entry) 1))
        (set! affected (append affected (list (vector 'minor-mode (car entry) #f)))))) editor-minor-modes)
    ;; direct bindings, lexical dependency closure, commands, modules, consumers, unknown callbacks, index state
    (vector direct names command-names modules affected unknown (and cache #t))))
(define (association-matches? selectors impact path)
  (exists (lambda (selector)
    (case (car selector)
      [(binding) (memq (cadr selector) (vector-ref impact 1))]
      [(command) (member (cadr selector) (vector-ref impact 2))]
      [(module) (if (symbol? (cadr selector)) (memq (cadr selector) (vector-ref impact 3))
        (or (equal? (absolute-path (cadr selector)) path)
          (exists (lambda (name) (equal? (absolute-path (cadr selector)) (eryx-module-path (module-record name)))) (vector-ref impact 3))))]
      [else #f])) selectors))
(define (focused-live-tests change impact)
  (let* ([fresh (change-source-tests (vector-ref (read-source (live-change-text change) #f 0 (live-change-path change) (live-change-text change)) 1))]
         [chosen (delete-duplicates (append fresh
           (filter-map (lambda (entry)
             (let ([association (assoc (car entry) live-test-associations)])
               (and (or (not association) (association-matches? (cdr association) impact (live-change-path change))
                         (location-refers? (vector-ref (cdr entry) 2) (vector-ref impact 1))) (car entry)))) live-tests)))])
    (sort string<? (if (pair? chosen) chosen (map car live-tests)))))
(define (impact-report-text impact)
  (string-append (format "Impact review (lexical, conservative)\nDirect bindings: ~s\nDependency closure: ~s\nCommands: ~s\nModules: ~s\n"
    (vector-ref impact 0) (vector-ref impact 1) (vector-ref impact 2) (vector-ref impact 3))
    (apply string-append (map (lambda (entry) (format "  ~a ~s~a\n" (vector-ref entry 0) (vector-ref entry 1)
      (if (vector-ref entry 2) (string-append " — " (location-label (vector-ref entry 2))) ""))) (vector-ref impact 4)))
    (format "~a callbacks have no retained source. Project index: ~a.\nDynamic calls and macro expansion may add dependencies. Unassociated tests remain selected.\n"
      (vector-ref impact 5) (if (vector-ref impact 6) "cached; refresh for external changes" "not built"))))
(install-runtime-hook! 'impact 'preview-live-change!
  (lambda (base) (lambda args
    (apply base args)
    (let* ([change pending-live-change] [impact (live-change-impact change)] [chosen (focused-live-tests change impact)]
           [text (apply string-append (map (lambda (line)
             (string-append (if (string-prefix? "[x] " line)
               (string-append (if (member (substring line 4 (string-length line)) chosen) "[x] " "[ ] ") (substring line 4 (string-length line))) line) "\n")) (text-lines buffer)))])
      (hashtable-set! live-change-impacts change impact) (live-change-tests-set! change chosen)
      (document-text-set! active-document (string-append text "\n" (impact-report-text impact)))
      (document-saved-set! active-document (document-text active-document))))))
(set! extension-registry-names (unique-module-symbols (cons 'live-test-associations extension-registry-names)))
(set! workflow-workspace-names (append workflow-workspace-names '(live-test-associations)))
(define (install-change-impact-commands!)
  (register-command! "show-change-impact" "Refresh the project index and review consumers of the pending or latest live change."
    (lambda () (let ([change (or pending-live-change last-live-change)])
      (unless change (error 'impact "Preview a live change first"))
      (queue-project-index-query! (lambda (directory cache)
        (let ([impact (live-change-impact change)]) (hashtable-set! live-change-impacts change impact)
          (workflow-popup! "*Change Impact*" (impact-report-text impact) 'special)))))))
  (register-command! "associate-live-test" "Associate a live test with binding, command or module selectors."
    (lambda () (begin-prompt! "Associate test: " (lambda (name)
      (begin-prompt! "Selectors (Scheme data): " (lambda (text)
        (let ([port (open-input-string text)]) (let ([selectors (read port)])
          (unless (eof-object? (read port)) (error 'association "Enter one data list"))
          (associate-live-test! name selectors) (message! "Test associations updated live")))) #f '())) (map car live-tests) '()))))
