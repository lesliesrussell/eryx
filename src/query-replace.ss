;; Interactive replacement retains source snapshots and tracked match positions.
(define-state query-replace-session #f) ; document,expected table,from,to,matches,index,initial snapshot,history,decisions
(define-state query-replace-history '())
(define (literal-match-ranges text needle start end)
  (when (string=? needle "") (error 'replace "Search text must not be empty"))
  (let loop ([point start])
    (let ([found (string-find text needle point)])
      (if (and found (<= (+ found (string-length needle)) end))
          (cons (cons found (+ found (string-length needle))) (loop (+ found (string-length needle)))) '()))))
(define (finish-query-replace!)
  (set! query-replace-session #f) (set! search-highlight #f) (end-edit-group!) (message! "Query replace finished; undo restores the replacement group"))
(define (query-replace-next!)
  (let* ([session query-replace-session] [index (vector-ref session 5)] [matches (vector-ref session 4)])
    (if (>= index (vector-length matches)) (finish-query-replace!)
      (let ([match (vector-ref matches index)])
        (set! search-highlight (cons (text-marker-position (vector-ref match 0)) (text-marker-position (vector-ref match 1))))
        (move! (car search-highlight))
        (message! (format "Replace ~s with ~s (~a/~a)? y replace; n skip; ! all; ^ back; q quit"
          (vector-ref session 2) (vector-ref match 2) (+ index 1) (vector-length matches)))))))
(define (start-query-replace-ranges! from to ranges)
  (let ([matches (list->vector (map (lambda (range)
    (vector (make-marker active-document (car range)) (make-marker active-document (cadr range) #t) (caddr range))) ranges))])
    (when (null? ranges) (error 'replace "No matches in the accessible source"))
    (set! query-replace-history (cons from (remove from query-replace-history)))
    (set! query-replace-session (vector active-document (document-table active-document) from to matches 0 (buffer-snapshot) undo-stack '()))
    (set! selection-anchor #f) (query-replace-next!)))
(define (start-query-replace! from to)
  (let* ([span (selection-range)] [start (if span (car span) cursor)] [end (if span (cdr span) (point-max))])
    (start-query-replace-ranges! from to (map (lambda (span) (list (car span) (cdr span) to)) (literal-match-ranges buffer from start end)))))
(define (query-replace-decide! replace?)
  (let* ([session query-replace-session] [index (vector-ref session 5)] [match (vector-ref (vector-ref session 4) index)]
         [state (edit-document-state active-document)])
    (when replace?
      (local-text-batch! (list (list (text-marker-position (vector-ref match 0)) (text-marker-position (vector-ref match 1)) (vector-ref match 2))))
      (set! undo-stack (cons (vector-ref session 6) (vector-ref session 7))) (set! redo-stack '()))
    (vector-set! session 8 (cons (cons index state) (vector-ref session 8)))
    (vector-set! session 1 (document-table active-document)) (vector-set! session 5 (+ index 1))))
(define (query-replace-key! key)
  (and query-replace-session
    (let ([session query-replace-session])
      (unless (and (eq? active-document (vector-ref session 0)) (eq? (document-table active-document) (vector-ref session 1)))
        (finish-query-replace!) (error 'replace "Buffer changed during query replace; accepted edits are retained"))
      (case key
        [(#\y #\space) (query-replace-decide! #t) (query-replace-next!)]
        [(#\n #\delete) (query-replace-decide! #f) (query-replace-next!)]
        [(#\!) (let loop ()
          (when query-replace-session (query-replace-decide! #t) (query-replace-next!) (loop)))]
        [(#\.) (query-replace-decide! #t) (finish-query-replace!)]
        [(#\^) (let ([decisions (vector-ref session 8)])
          (if (null? decisions) (message! "At the first query replacement")
            (begin (restore-edit-document! (cdar decisions)) (vector-set! session 5 (caar decisions))
              (vector-set! session 8 (cdr decisions)) (vector-set! session 1 (document-table active-document)) (query-replace-next!))))]
        [(#\q #\return #\x07 escape) (finish-query-replace!)]
        [else (message! "Query replace: y, n, !, ., ^ or q")]) #t)))
(define (read-replacement! action)
  (let ([document active-document] [table (document-table active-document)])
    (begin-prompt! "Replace string: " (lambda (from)
      (begin-prompt! (format "Replace ~s with: " from) (lambda (to)
        (unless (and (eq? document active-document) (eq? table (document-table document))) (error 'replace "Source changed during prompts; try again"))
        (action from to)) #f '())) query-replace-history query-replace-history)))
(define (replace-string! from to)
  (let* ([region (selection-range)] [start (if region (car region) cursor)] [end (if region (cdr region) (point-max))]
         [matches (literal-match-ranges buffer from start end)])
    (local-text-batch! (map (lambda (span) (list (car span) (cdr span) to)) matches))
    (message! (format "Replaced ~a matches" (length matches)))))
(define (occur! text)
  (let ([ranges (literal-match-ranges buffer text (point-min) (point-max))] [path (or filename (document-name active-document))]
        [document active-document] [source buffer])
    (show-project-results! "*Occur*" (format "Occurrences of ~s" text)
      (map (lambda (span) (make-project-hit path (cons document source) (car span) (cdr span))) ranges))))
(define (install-query-replace-commands!)
  (register-command! "query-replace" "Review literal replacements: y/n, ! all, ^ backtrack, q quit; one undo group."
    (lambda () (read-replacement! start-query-replace!)))
  (register-command! "replace-string" "Replace literal matches from point or in the active region as one group."
    (lambda () (read-replacement! replace-string!)))
  (register-command! "occur" "Show navigable literal occurrences in the accessible buffer."
    (lambda () (begin-prompt! "Occur: " occur! #f query-replace-history)))
  (bind-key! (string->symbol "meta-%") "query-replace"))
(set! workflow-workspace-names (append workflow-workspace-names '(query-replace-session query-replace-history)))
