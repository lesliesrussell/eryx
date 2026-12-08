;; Restrictions retain absolute document positions, so saving still writes the
;; entire document and source locations do not change when a view is narrowed.
(define-state document-restrictions (make-weak-eq-hashtable))
(define (restriction document) (hashtable-ref document-restrictions document #f))
(define (point-min . document)
  (let* ([document (if (pair? document) (car document) active-document)] [limits (restriction document)])
    (if limits (text-marker-position (car limits)) 0)))
(define (point-max . document)
  (let* ([document (if (pair? document) (car document) active-document)] [limits (restriction document)])
    (if limits (text-marker-position (cdr limits)) (document-length document))))
(define (narrow-to-region! start end)
  (unless (<= (point-min) start end (point-max)) (error 'narrow "Range is outside the accessible buffer"))
  (when (top-level-bound? 'document-overlays)
    (for-each (lambda (overlay)
      (when (and (eq? (overlay-get overlay 'category) 'fold)
        (or (< (overlay-start overlay) start (overlay-end overlay)) (< (overlay-start overlay) end (overlay-end overlay))))
        (delete-overlay! overlay))) (document-overlays active-document)))
  (hashtable-set! document-restrictions active-document (cons (make-marker active-document start) (make-marker active-document end #t)))
  (move! cursor) (set! selection-anchor #f) (set! previous-frame #f)
  (message! (format "Narrowed to ~a characters; widen restores the full view" (- end start))))
(define (widen!)
  (hashtable-delete! document-restrictions active-document) (set! previous-frame #f) (message! "Widened"))
(define (call-with-saved-restriction thunk)
  (let* ([document active-document] [old (restriction document)] [inside old])
    (define (install! limits)
      (if limits (hashtable-set! document-restrictions document limits) (hashtable-delete! document-restrictions document)))
    (dynamic-wind (lambda () (install! inside)) thunk
      (lambda () (set! inside (restriction document)) (install! old)
        (when (eq? document active-document) (move! cursor)) (set! previous-frame #f)))))
(define (restricted-display-layout entries)
  (let ([limits (restriction active-document)])
    (if (not limits) entries
      (let* ([start (point-min)] [end (point-max)] [first (line-index-row entries start)] [last (line-index-row entries end)] [copy (vector-copy entries)])
        (for-each (lambda (row)
          (let* ([entry (vector-ref entries row)] [offset (vector-ref entry 1)] [text (vector-ref entry 0)]
                 [a (max 0 (- start offset))] [b (min (string-length text) (- end offset))]
                 [text (substring text a (max a b))])
            (vector-set! copy row (vector text (+ offset a) #f (if (scheme-display-document? active-document) (scan-scheme text) '()) 0 0 #f))))
          (delete-duplicates (list first last))) copy))))
(define (accessible-search text needle origin direction)
  (let* ([start (point-min)] [end (point-max)] [part (substring text start end)]
         [found ((if (> direction 0) string-find string-find-backward) part needle (- origin start))])
    (and found (+ start found))))
(define (install-restriction-commands!)
  (register-command! "narrow-to-region" "Hide text outside the region and restrict normal motion, search and edits."
    (lambda () (let ([span (active-region!)]) (narrow-to-region! (car span) (cdr span)))))
  (register-command! "narrow-to-defun" "Restrict the buffer to the enclosing complete top-level Scheme form."
    (lambda () (let ([span (find (lambda (span) (<= (car span) cursor (cdr span))) (top-level-source-spans))])
      (unless span (error 'narrow "No complete top-level form at point")) (narrow-to-region! (car span) (cdr span)))))
  (register-command! "widen" "Remove this buffer's restriction." widen!))

(define (validate-snapshot-restriction! snapshot)
  (when (or (restriction active-document)
    (and (top-level-bound? 'editor-overlays) (pair? editor-overlays)
      (exists (lambda (overlay) (overlay-get overlay 'read-only?)) (document-overlays active-document))))
    (let* ([old buffer] [new (snapshot-text snapshot)] [a (string-length old)] [b (string-length new)]
           [start (let loop ([i 0]) (if (and (< i a) (< i b) (char=? (string-ref old i) (string-ref new i))) (loop (+ i 1)) i))]
           [suffix (let loop ([i 0]) (if (and (< i (- a start)) (< i (- b start))
             (char=? (string-ref old (- a i 1)) (string-ref new (- b i 1)))) (loop (+ i 1)) i))])
      (when (restriction active-document)
        (unless (<= (point-min) start (- a suffix) (point-max)) (error 'undo "Undo crosses the narrowed region; widen first")))
      (when (and (top-level-bound? 'overlay-edit-allowed?) (not (overlay-edit-allowed? active-document start (- a suffix))))
        (error 'undo "Undo overlaps read-only text properties")))))
