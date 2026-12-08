;; Reader-backed edits share the existing validity checks and undo machinery.
(define (raise-expression!)
  (let* ([span (structural-expression)]
         [containers (filter (lambda (pair) (and (< (car pair) (car span)) (>= (cdr pair) (cdr span))
            (exists (lambda (token) (and (eq? (vector-ref token 2) 'open)
              (= (vector-ref token 0) (car pair)) (= (vector-ref token 1) (+ 1 (car pair))))) (tokens)))) (delimiter-pairs))])
    (unless (pair? containers) (error 'raise-sexp "No enclosing list around this expression"))
    (let* ([enclosure (car (sort (lambda (a b) (> (car a) (car b))) containers))]
           [start (car enclosure)] [end (+ 1 (cdr enclosure))])
      (structural-apply! (list (list start end (substring buffer (car span) (cdr span)))) start))))
(define (indent-range! start end)
  (unless (<= 0 start end (string-length buffer)) (error 'indent "Invalid region"))
  (let ([original cursor] [limit end] [point start])
    (with-edit-group! (lambda ()
      (let loop ()
        (when (< point limit)
          (move! point)
          (let* ([length-before (string-length buffer)] [start (line-start cursor)]
                 [first (let scan ([p start])
                   (if (and (< p (line-end cursor)) (memv (string-ref buffer p) '(#\space #\tab))) (scan (+ p 1)) p))])
            (indent-line!)
            (let ([delta (- (string-length buffer) length-before)])
              (when (>= original start)
                (set! original (if (>= original first) (+ original delta) (min original (+ first delta)))))
              (set! limit (+ limit delta))))
          (set! point (min (string-length buffer) (+ 1 (line-end cursor))))
          (when (< point limit) (loop))))))
    (move! (min original (string-length buffer)))))
(define (show-live-symbol! name)
  (let* ([name (if (symbol? name) name (string->symbol name))]
         [value (and (top-level-bound? name) (top-level-value name))]
         [entry (assq name (all-definition-entries))]
         [location (or (and entry (cadr entry)) (and (procedure? value) (procedure-source-location value)))]
         [doc (or (assq name binding-documentation) (assq name builtin-documentation))])
    (workflow-popup! "*Live Symbol*"
      (format "Live Scheme symbol: ~a\n\nSignature: ~s\n~a\nSource: ~a\n\n~a\n\n~a\n"
        name (if entry (caddr entry) name) (if (procedure? value) (arity-description value) "")
        (if location (location-label location) "No retained source")
        (cond [doc (cdr doc)] [location (or (source-comment-documentation location) "No documentation registered.")]
              [else "No documentation registered."])
        (if (top-level-bound? name) (object-summary value) "Syntax or unbound identifier")) 'special)))
(define (show-signature!)
  (let* ([text (identifier-at-point)] [name (and text (string->symbol text))]
         [entry (and name (assq name (all-definition-entries)))]
         [value (and name (top-level-bound? name) (top-level-value name))])
    (unless name (error 'signature "Place point on a Scheme identifier"))
    (message! (format "~s ~a" (if entry (caddr entry) name) (if (procedure? value) (arity-description value) "")))))
;; A problem entry is kind, message and an immutable source location.
(define-state problem-navigation '())
(define-state problem-navigation-index -1)
(define-state problem-rows (make-weak-eq-hashtable))
(define (hit-problem kind hit) (vector kind (vector-ref hit 3) (vector-ref hit 0)))
(define (all-problems)
  (append
    (filter-map (lambda (entry) (and (vector-ref entry 2) (vector 'evaluation (vector-ref entry 0) (vector-ref entry 2)))) diagnostics)
    (map (lambda (hit) (hit-problem 'parse hit)) project-check-hits)
    (filter-map (lambda (entry) (and (not (eq? (vector-ref entry 1) 'passed)) (vector-ref entry 3)
      (vector 'test (string-append (vector-ref entry 0) ": " (vector-ref entry 2)) (vector-ref entry 3)))) live-test-results)
    (apply append (map (lambda (job) (map (lambda (entry) (hit-problem (project-job-kind job) (cdr entry)))
      (hashtable-ref project-job-locations (project-job-document job) '()))) project-jobs))
    (if last-project-results (map (lambda (hit) (hit-problem 'search hit))
      (vector->list (hashtable-ref project-results last-project-results '#()))) '())))
(define (report-problems document)
  (cond [(hashtable-ref problem-rows document #f) => vector->list]
        [(hashtable-ref project-results document #f) => (lambda (hits) (map (lambda (hit) (hit-problem 'result hit)) (vector->list hits)))]
        [(hashtable-ref live-test-links document #f) => (lambda (results)
          (filter-map (lambda (entry) (and (not (eq? (vector-ref entry 1) 'passed)) (vector-ref entry 3)
            (vector 'test (vector-ref entry 0) (vector-ref entry 3)))) (vector->list results)))]
        [(hashtable-ref project-job-locations document #f) => (lambda (hits) (map (lambda (entry) (hit-problem 'process (cdr entry))) hits))]
        [else #f]))
(define (visit-problem! index)
  (unless (pair? problem-navigation) (error 'problems "No navigable diagnostics or search results"))
  (set! problem-navigation-index (modulo index (length problem-navigation)))
  (let ([entry (list-ref problem-navigation problem-navigation-index)])
    (visit-source! (vector-ref entry 2))
    (message! (format "~a/~a [~a] ~a" (+ problem-navigation-index 1) (length problem-navigation)
                     (vector-ref entry 0) (safe-text (vector-ref entry 1))))))
(define (navigate-problem! direction)
  (let ([context (report-problems active-document)])
    (when context (set! problem-navigation context) (set! problem-navigation-index (if (> direction 0) -1 0)))
    (when (null? problem-navigation) (set! problem-navigation (all-problems)) (set! problem-navigation-index (if (> direction 0) -1 0)))
    (visit-problem! (+ problem-navigation-index direction))))
(define (show-problems!)
  (set! problem-navigation (all-problems)) (set! problem-navigation-index -1)
  (let* ([text (string-append "Eryx diagnostics and search results\nRET visits; g refreshes; M-g n/p navigate; q dismisses\n"
           (apply string-append (map (lambda (entry) (format "[~a] ~a — ~a\n" (vector-ref entry 0)
             (safe-text (location-label (vector-ref entry 2))) (safe-text (vector-ref entry 1)))) problem-navigation)))]
         [document (workflow-popup! "*Problems*" text 'problems (line-position text 3))])
    (hashtable-set! problem-rows document (list->vector problem-navigation))))
(define (tutorial!)
  (let* ([name "*Eryx Tutorial*"] [existing (find (lambda (document) (string=? name (document-name document))) documents)])
    (if existing (activate-document! existing)
      (begin (new-document! name (read-text-file (string-append root "/examples/tutorial.ss")) #f)
             (set-buffer-mode! active-document 'scheme)))))
(define (install-live-development-commands!)
  (install-live-change-commands!)
  (register-command! "raise-sexp" "Replace the enclosing list with the expression at point." raise-expression!)
  (register-command! "indent-region" "Indent selected lines as one undo group, preserving multiline literals."
    (lambda () (let ([span (selection-range)]) (unless span (error 'indent "Select a region first")) (indent-range! (car span) (cdr span)))))
  (register-command! "indent-buffer" "Indent this Scheme buffer as one undo group." (lambda () (indent-range! 0 (string-length buffer))))
  (register-command! "indent-sexp" "Indent the expression at point as one undo group."
    (lambda () (let ([span (structural-expression)]) (indent-range! (car span) (cdr span)))))
  (register-command! "live-symbol" "Show a live binding's signature, documentation, value and source."
    (lambda () (binding-command! "Live symbol: " show-live-symbol!)))
  (register-command! "show-signature" "Show the current live signature and arity in the message area." show-signature!)
  (register-command! "show-problems" "Collect evaluation, test, parse, compiler and search locations." show-problems!)
  (register-command! "next-error" "Visit the next diagnostic or result in the current report." (lambda () (navigate-problem! 1)))
  (register-command! "previous-error" "Visit the previous diagnostic or result in the current report." (lambda () (navigate-problem! -1)))
  (register-command! "problems-visit" "Visit the diagnostic on this report line."
    (lambda () (set! problem-navigation (or (report-problems active-document) '())) (visit-problem! (- (cursor-row) 2))))
  (workflow-mode! 'problems "Problems" '(((#\return) . "problems-visit") ((#\g) . "show-problems") ((#\n) . "mode-next-row") ((#\p) . "mode-previous-row")))
  (register-command! "eryx-tutorial" "Open an editable Scheme tutorial in the running editor." tutorial!)
  (bind-mode-key! 'scheme '(control-meta-q) "indent-sexp")
  (set! scheme-keymap (append '((#\h . "show-signature") (#\^ . "raise-sexp")) (remp (lambda (entry) (memv (car entry) '(#\h #\^))) scheme-keymap)))
  (set! help-keymap (cons '(#\t . "eryx-tutorial") (remp (lambda (entry) (eqv? (car entry) #\t)) help-keymap)))
  (set! project-goto-keymap (append '((#\n . "next-error") (#\p . "previous-error"))
    (remp (lambda (entry) (memv (car entry) '(#\n #\p))) project-goto-keymap))))

;; A new error or report starts a fresh shared navigation sequence.
(for-each (lambda (name)
  (install-runtime-hook! 'problems name
    (lambda (base) (lambda args
      (let ([result (apply base args)])
        (set! problem-navigation '()) (set! problem-navigation-index -1) result)))))
  '(record-diagnostic! show-project-results! refresh-live-tests!))
