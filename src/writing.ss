(define (auto-fill-needed? character)
  (and (char-whitespace? character) (not (char=? character #\newline))
    (buffer-local-value 'auto-fill? active-document #f)
    (> (+ 1 (text-cell-width (substring buffer (max (point-min) (line-start cursor)) cursor)))
       (buffer-local-value 'fill-column active-document 70))))
(define (auto-fill-line!)
  (let* ([start (max (point-min) (line-start cursor))] [end (min (point-max) (line-end cursor))]
         [text (substring buffer start end)] [width (buffer-local-value 'fill-column active-document 70)]
         [indent (let loop ([i 0]) (if (and (< i (string-length text)) (memv (string-ref text i) '(#\space #\tab))) (loop (+ i 1)) i))]
         [break (let loop ([clusters (display-clusters text)] [found #f])
           (if (null? clusters) found
             (let ([cluster (car clusters)])
               (if (> (vector-ref cluster 4) width) found
                 (loop (cdr clusters) (if (and (>= (vector-ref cluster 0) indent)
                   (memv (string-ref text (vector-ref cluster 0)) '(#\space #\tab))) (vector-ref cluster 0) found))))))])
    (when (and break (> break indent))
      (let ([marker (make-marker active-document cursor #t)]
            [stop (let loop ([p break]) (if (and (< p (string-length text)) (memv (string-ref text p) '(#\space #\tab))) (loop (+ p 1)) p))])
        (replace-range! (+ start break) (+ start stop) (string-append "\n" (substring text 0 indent)))
        (move! (text-marker-position marker)) (detach-marker! marker)))))
(define (self-insert-text! character)
  (let ([region (selection-range)])
    (if (and (not region) (buffer-local-value 'overwrite? active-document #f)
         (< cursor (point-max)) (not (char=? (string-ref buffer cursor) #\newline))
         (not (combining-character? character)) (not (char=? character #\newline)))
        (replace-range! cursor (next-character-position cursor) (string character))
        (insert! (string character)))))
(define (delete-trailing-whitespace!)
  (let loop ([p (point-min)] [edits '()])
    (let* ([end (min (point-max) (line-end p))]
           [start (let trim ([i end]) (if (and (> i p) (memv (string-ref buffer (- i 1)) '(#\space #\tab))) (trim (- i 1)) i))]
           [edits (if (< start end) (cons (list start end "") edits) edits)])
      (if (= end (point-max)) (local-text-batch! edits) (loop (+ end 1) edits)))))
(define (tab-to-tab-stop!)
  (let* ([column (text-cell-width (substring buffer (line-start cursor) cursor))]
         [width (buffer-local-value 'tab-width active-document tab-width)])
    (insert! (make-string (- width (modulo column width)) #\space))))
(define (install-writing-commands!)
  (define-minor-mode! 'overwrite "Ovw" '() '((overwrite? . #t)))
  (define-minor-mode! 'auto-fill "Fill" '() '((auto-fill? . #t)))
  ;; Use familiar public command names as well as the generated minor-mode names.
  (register-command! "overwrite-mode" "Toggle overwriting the next grapheme while typing." (lambda () (toggle-minor-mode! 'overwrite active-document)))
  (register-command! "auto-fill-mode" "Toggle automatic line wrapping at fill-column while typing whitespace." (lambda () (toggle-minor-mode! 'auto-fill active-document)))
  (register-command! "delete-trailing-whitespace" "Remove spaces/tabs before line ends in the accessible buffer as one group." delete-trailing-whitespace!)
  (register-command! "tab-to-tab-stop" "Insert spaces through the next buffer-local tab stop." tab-to-tab-stop!))
