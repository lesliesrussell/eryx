;; Rectangle columns are display cells. Tabs expand only on edited rows; edits
;; that bisect a wide grapheme refuse before any text is changed.
(define-state rectangle-kill-ring '())
(define (expanded-line text)
  (apply string-append (map (lambda (cluster)
    (let ([part (substring text (vector-ref cluster 0) (vector-ref cluster 1))] [width (vector-ref cluster 3)])
      (if (string=? part "\t") (make-string width #\space) part))) (display-clusters text))))
(define (cell-index text column)
  (let loop ([clusters (display-clusters text)])
    (cond [(null? clusters) (string-length text)]
          [(= column (vector-ref (car clusters) 4)) (vector-ref (car clusters) 0)]
          [(< column (+ (vector-ref (car clusters) 4) (vector-ref (car clusters) 3)))
           (error 'rectangle "Rectangle boundary splits a wide character" column)]
          [else (loop (cdr clusters))])))
(define (rectangle-spec)
  (unless selection-anchor (error 'rectangle "Set a mark first"))
  (let* ([a (line-start cursor)] [b (line-start selection-anchor)]
         [x (text-cell-width (substring buffer a cursor))] [y (text-cell-width (substring buffer b selection-anchor))])
    (vector (min a b) (max a b) (min x y) (max x y))))
(define (rectangle-rows spec)
  (let loop ([p (vector-ref spec 0)])
    (let ([end (line-end p)])
      (cons (vector p end (expanded-line (substring buffer p end)))
        (if (= p (vector-ref spec 1)) '() (loop (+ end 1)))))))
(define (rectangle-texts spec rows)
  (map (lambda (row)
    (let* ([text (vector-ref row 2)] [width (text-cell-width text)]
           [a (cell-index text (vector-ref spec 2))] [b (cell-index text (vector-ref spec 3))])
      (string-append (substring text a b) (make-string (max 0 (- (vector-ref spec 3) (max width (vector-ref spec 2)))) #\space)))) rows))
(define (local-text-batch! edits)
  (when (pair? edits) (apply-edit-batch! (list (make-edit-target active-document #f buffer #f #f edits)))))
(define (copy-rectangle!)
  (let* ([spec (rectangle-spec)] [rows (rectangle-rows spec)])
    (set! rectangle-kill-ring (rectangle-texts spec rows)) (finish-rectangle-mark!)
    (message! (format "Copied rectangle: ~a rows" (length rows)))))
(define (edit-rectangle! operation . replacement)
  (let* ([spec (rectangle-spec)] [rows (rectangle-rows spec)] [left (vector-ref spec 2)] [right (vector-ref spec 3)]
         [texts (rectangle-texts spec rows)]
         [edits (map (lambda (row)
           (let* ([text (vector-ref row 2)] [width (text-cell-width text)]
                  [a (cell-index text left)] [b (cell-index text right)]
                  [padding (make-string (max 0 (- left width)) #\space)]
                  [insert (case operation [(delete) ""] [(clear open) (make-string (- right left) #\space)] [(string) (car replacement)]
                            [else (error 'rectangle "Unknown rectangle operation")])]
                  [new (if (eq? operation 'open)
                           (string-append (substring text 0 a) padding insert (substring text a (string-length text)))
                           (string-append (substring text 0 a) (if (eq? operation 'delete) "" padding) insert (substring text b (string-length text))))])
             (list (vector-ref row 0) (vector-ref row 1) new))) rows)])
    (local-text-batch! edits)
    (when (eq? operation 'delete) (set! rectangle-kill-ring texts))
    (finish-rectangle-mark!)))
(define (yank-rectangle!)
  (unless (pair? rectangle-kill-ring) (error 'rectangle "No killed rectangle"))
  (let* ([start (line-start cursor)] [column (text-cell-width (substring buffer start cursor))] [original cursor]
         [text (let build ([p start] [rows rectangle-kill-ring])
           (let* ([end (line-end p)] [line (expanded-line (substring buffer p end))] [width (text-cell-width line)]
                  [index (cell-index line column)]
                  [line (string-append (substring line 0 index) (make-string (max 0 (- column width)) #\space)
                           (car rows) (substring line index (string-length line)))])
             (if (null? (cdr rows)) (cons end line)
               (let ([next (build (if (= end (string-length buffer)) end (+ end 1)) (cdr rows))])
                 (cons (car next) (string-append line "\n" (cdr next)))))))])
    (local-text-batch! (list (list start (car text) (cdr text))))
    (move! original) (push-mark! original #f)))
(define (rectangle-mark-active?)
  (and selection-anchor (memq 'rectangle-mark (enabled-minor-modes active-document)) #t))
(define (finish-rectangle-mark!)
  (when (memq 'rectangle-mark (enabled-minor-modes active-document))
    (set-minor-mode! 'rectangle-mark #f active-document))
  (set! selection-anchor #f))
(define (rectangle-mark-mode!)
  (let* ([argument (current-prefix-argument)]
         [enabled? (if argument (> argument 0) (not (rectangle-mark-active?)))])
    (if enabled?
        (begin (unless selection-anchor (push-mark! cursor #t))
               (set-minor-mode! 'rectangle-mark #t active-document)
               (message! "Rectangle mark set; move point to select columns"))
        (begin (set-minor-mode! 'rectangle-mark #f active-document) (message! "Rectangle mark mode disabled")))))
(define (rectangle-line-bounds entry)
  (and (rectangle-mark-active?)
    (let ([spec (rectangle-spec)] [start (vector-ref entry 1)])
      (and (<= (vector-ref spec 0) start (vector-ref spec 1))
           (cons (vector-ref spec 2) (vector-ref spec 3))))))
(define (install-rectangle-commands!)
  (define-minor-mode! 'rectangle-mark "Rect" '() '())
  (register-command! "rectangle-mark-mode" "Toggle a visible rectangular selection, with point and mark as opposite corners." rectangle-mark-mode!)
  (bind-prefix-key! #\space "rectangle-mark-mode")
  (register-command! "copy-rectangle-as-kill" "Copy selected display columns, padding short rows." copy-rectangle!)
  (register-command! "kill-rectangle" "Kill selected display columns as an atomic edit." (lambda () (edit-rectangle! 'delete)))
  (register-command! "delete-rectangle" "Delete selected columns without changing the rectangle kill ring."
    (lambda () (let ([old rectangle-kill-ring]) (edit-rectangle! 'delete) (set! rectangle-kill-ring old))))
  (register-command! "clear-rectangle" "Replace selected columns with spaces." (lambda () (edit-rectangle! 'clear)))
  (register-command! "open-rectangle" "Insert a rectangle of spaces, shifting text right." (lambda () (edit-rectangle! 'open)))
  (register-command! "string-rectangle" "Replace selected columns on every row with a string."
    (lambda () (let ([document active-document] [table (document-table active-document)] [point cursor] [mark selection-anchor])
      (begin-prompt! "String rectangle: " (lambda (text)
        (unless (and (eq? document active-document) (eq? table (document-table document)) (= point cursor) (equal? mark selection-anchor))
          (error 'rectangle "Selection changed; try again"))
        (when (string-find text "\n" 0) (error 'rectangle "Use a single-line string")) (edit-rectangle! 'string text)) #f '()))))
  (register-command! "yank-rectangle" "Insert the rectangle kill ring at point's display column." yank-rectangle!))
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(rectangle-kill-ring))))

;; Ordinary region keys honor rectangle selection, and ordinary yank remembers
;; the shape of entries copied/killed through those keys.
(define-state rectangle-kill-entries (make-weak-eq-hashtable))
(define (rectangle-region-to-kill! delete?)
  (if delete? (edit-rectangle! 'delete) (copy-rectangle!))
  (let ([text (apply string-append (let loop ([rows rectangle-kill-ring])
                (if (null? rows) '() (cons (car rows) (if (null? (cdr rows)) '() (cons "\n" (loop (cdr rows))))))))])
    (unless (string=? text "")
      (kill-new! text #f #f)
      (hashtable-set! rectangle-kill-entries (car kill-ring) rectangle-kill-ring))))
(install-runtime-hook! 'rectangle-mark 'kill-region!
  (lambda (base) (lambda () (if (rectangle-mark-active?) (rectangle-region-to-kill! #t) (base)))))
(install-runtime-hook! 'rectangle-mark 'copy-region-as-kill!
  (lambda (base) (lambda () (if (rectangle-mark-active?) (rectangle-region-to-kill! #f) (base)))))
(install-runtime-hook! 'rectangle-mark 'yank!
  (lambda (base) (lambda ()
    (let* ([entry (and (pair? kill-ring) (list-ref kill-ring (modulo (max 0 (- (prefix-numeric-value) 1)) (length kill-ring))))]
           [rows (and entry (hashtable-ref rectangle-kill-entries entry #f))]
           [external (and rows clipboard-reader (clipboard-reader))])
      (if (and rows (or (not external) (string=? external "") (string=? external clipboard-text)))
          (let ([old rectangle-kill-ring])
            (dynamic-wind (lambda () (set! rectangle-kill-ring rows))
              (lambda () (finish-rectangle-mark!) (yank-rectangle!) (set! last-yank #f))
              (lambda () (set! rectangle-kill-ring old))))
          (let ([rectangular? (rectangle-mark-active?)])
            (base) (when rectangular? (set! last-yank #f))))))))
(install-runtime-hook! 'rectangle-mark 'insert!
  (lambda (base) (lambda (text)
    (if (rectangle-mark-active?)
        (begin (when (string-find text "\n" 0) (error 'rectangle "Use a single-line rectangle replacement"))
               (edit-rectangle! 'string text)) (base text)))))
(for-each (lambda (name)
  (install-runtime-hook! 'rectangle-mark name
    (lambda (base) (lambda () (if (rectangle-mark-active?) (edit-rectangle! 'delete) (base)))))) '(backspace! delete!))
(install-runtime-hook! 'rectangle-mark 'keyboard-quit!
  (lambda (base) (lambda () (finish-rectangle-mark!) (base))))
