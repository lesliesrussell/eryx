;; Diffs compare captured text. Navigation never substitutes subsequently changed text.
(define-state buffer-diff-contexts (make-weak-eq-hashtable))
(define (diff-side label text document path) (vector label text document path))
(define (document-diff-side document)
  (diff-side (document-name document) (document-text document) document (or (document-path document) (document-name document))))
(define (file-diff-side path)
  (let ([path (absolute-path path)])
    (unless (and (file-exists? path) (not (file-directory? path))) (error 'diff "Choose an existing text file" path))
    (diff-side path (read-text-file path) #f path)))
(define (diff-hunk-range text prefix start)
  (let ([at (string-find text prefix start)])
    (and at (let loop ([end (+ at (string-length prefix))])
      (if (and (< end (string-length text)) (char-numeric? (string-ref text end))) (loop (+ end 1))
        (string->number (substring text (+ at (string-length prefix)) end)))))))
(define (show-buffer-diff! left right . refresh)
  (let ([render (lambda (diff) (render-buffer-diff! left right refresh diff))])
    (if (inside-hook-engine?)
        (workflow-diff-async! (vector-ref left 1) (vector-ref right 1) (safe-text (vector-ref left 0)) (safe-text (vector-ref right 0)) render)
        (render (workflow-diff (vector-ref left 1) (vector-ref right 1) (safe-text (vector-ref left 0)) (safe-text (vector-ref right 0)))))))
(define (render-buffer-diff! left right refresh diff)
  (let* ([header (format "Buffer diff: ~a → ~a\nn/p hunks; RET right source; o left source; g refreshes; q dismisses\n"
                   (safe-text (vector-ref left 0)) (safe-text (vector-ref right 0)))]
         [text (string-append header (if (string=? diff "") "No differences.\n" diff))]
         [hunks (filter (lambda (item) item) (map (lambda (line row) (and (string-prefix? "@@ " line)
             (vector row (or (diff-hunk-range line "-" 0) 0) (or (diff-hunk-range line "+" 0) 0))))
                  (text-lines text) (iota (length (text-lines text)))))]
         [document (workflow-popup! "*Buffer Diff*" text 'buffer-diff
                      (if (pair? hunks) (line-position text (+ 1 (vector-ref (car hunks) 0))) 0))])
    (hashtable-set! buffer-diff-contexts document (vector left right (list->vector hunks) (and (pair? refresh) (car refresh))))
    document))
(define (diff-buffers! left right)
  (unless (and (memq left documents) (memq right documents)) (error 'diff "Both buffers must be open"))
  (show-buffer-diff! (document-diff-side left) (document-diff-side right) (lambda () (diff-buffers! left right))))
(define (diff-buffer-with-file! document path)
  (unless (memq document documents) (error 'diff "Source buffer was closed"))
  (let ([path (absolute-path path)])
    (show-buffer-diff! (file-diff-side path) (document-diff-side document) (lambda () (diff-buffer-with-file! document path)))))
(define (buffer-diff-context)
  (or (hashtable-ref buffer-diff-contexts active-document #f) (error 'diff "Open a buffer diff first")))
(define (move-buffer-diff-hunk! direction)
  (let* ([hunks (vector->list (vector-ref (buffer-diff-context) 2))] [row (cursor-row)]
         [choices (filter (lambda (hunk) (if (> direction 0) (> (vector-ref hunk 0) row) (< (vector-ref hunk 0) row))) hunks)])
    (unless (pair? choices) (error 'diff "No further hunk"))
    (move! (line-position buffer (+ 1 (vector-ref (if (> direction 0) (car choices) (car (reverse choices))) 0))))))
(define (visit-buffer-diff-side! right?)
  (let* ([context (buffer-diff-context)] [row (cursor-row)]
         [hunks (filter (lambda (hunk) (<= (vector-ref hunk 0) row)) (vector->list (vector-ref context 2)))])
    (unless (pair? hunks) (error 'diff "Move to a hunk first"))
    (let* ([hunk (car (reverse hunks))] [side (vector-ref context (if right? 1 0))]
           [line (vector-ref hunk (if right? 2 1))]
           [point (line-position (vector-ref side 1) (max 1 line))])
      (visit-source! (vector (vector-ref side 3) (vector-ref side 2) (vector-ref side 1) point point)))))
(define (install-buffer-diff-commands!)
  (workflow-mode! 'buffer-diff "Buffer Diff" '(((#\n) . "diff-next-hunk") ((#\p) . "diff-previous-hunk")
    ((#\return) . "diff-visit-right") ((#\o) . "diff-visit-left") ((#\g) . "diff-refresh")))
  (register-command! "diff-buffers" "Compare this buffer with another open buffer without saving either."
    (lambda () (let ([left active-document]) (begin-prompt! "Diff with buffer: "
      (lambda (name) (let ([right (find (lambda (document) (or (string=? name (document-name document)) (equal? name (document-path document)))) documents)])
        (unless right (error 'diff "Buffer was closed" name)) (diff-buffers! left right))) (map document-name documents) '()))))
  (register-command! "diff-buffer-with-file" "Compare an existing disk file with this buffer's current text."
    (lambda () (let ([document active-document]) (begin-prompt! "Diff buffer with file: " (lambda (path) (diff-buffer-with-file! document path)) path-completions '()))))
  (register-command! "diff-buffer-with-disk" "Compare this buffer with its visited file's current disk contents."
    (lambda () (unless filename (error 'diff "This buffer has no visited file")) (diff-buffer-with-file! active-document filename)))
  (register-command! "diff-next-hunk" "Move to the next buffer-diff hunk." (lambda () (move-buffer-diff-hunk! 1)))
  (register-command! "diff-previous-hunk" "Move to the previous buffer-diff hunk." (lambda () (move-buffer-diff-hunk! -1)))
  (register-command! "diff-visit-right" "Visit the captured right-hand source." (lambda () (visit-buffer-diff-side! #t)))
  (register-command! "diff-visit-left" "Visit the captured left-hand source." (lambda () (visit-buffer-diff-side! #f)))
  (register-command! "diff-refresh" "Recapture both sources and refresh the diff."
    (lambda () (let ([refresh (vector-ref (buffer-diff-context) 3)]) (unless refresh (error 'diff "This historical comparison is immutable")) (refresh)))))
