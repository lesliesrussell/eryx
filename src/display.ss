;; Terminal cell widths use the platform Unicode tables when available.
(define-state tab-width 4)
(define native-cell-width
  (guard (c [else #f])
    (let* ([mac? (memq (machine-type) '(a6osx ta6osx arm64osx tarm64osx))]
           [library (if mac? "/usr/lib/libSystem.B.dylib" "libc.so.6")])
      (load-shared-object library)
      ((foreign-procedure "setlocale" (int string) string) (if mac? 2 0) "")
      (foreign-procedure "wcwidth" (unsigned-32) int))))
(define (combining-character? c)
  (or (memq (char-general-category c) '(Mn Mc Me))
      (<= #x1f3fb (char->integer c) #x1f3ff)))
(define (regional-indicator? c) (<= #x1f1e6 (char->integer c) #x1f1ff))
(define (character-cell-width c)
  (cond [(combining-character? c) 0]
        [(= (char->integer c) #x200d) 0]
        [(or (char<? c #\space) (char=? c #\delete)) 1]
        [(and native-cell-width
              (let ([width (native-cell-width (char->integer c))])
                ;; A C locale reports -1 for non-ASCII. Use the fallback table.
                (and (>= width 0) width))) => values]
        [(or (<= #x1100 (char->integer c) #x115f)
             (<= #x2e80 (char->integer c) #xa4cf)
             (<= #xac00 (char->integer c) #xd7a3)
             (<= #xf900 (char->integer c) #xfaff)
             (<= #xff01 (char->integer c) #xff60)
             (<= #x1f300 (char->integer c) #x1faff)
             (<= #x20000 (char->integer c) #x3ffff)) 2]
        [else 1]))
(define (cluster-cell-width text)
  (let ([characters (string->list text)])
    (if (or (memv #\x200d characters) (memv #\xfe0f characters) (memv #\x20e3 characters)
            (and (= (length characters) 2) (for-all regional-indicator? characters)))
        (max 2 (apply max (map character-cell-width characters)))
        (apply + (map character-cell-width characters)))))
(define (display-clusters text)
  ;; Keep combining sequences, emoji modifiers, flags and ZWJ emoji together.
  (let ([n (string-length text)]
        [tab-width (if (top-level-bound? 'buffer-local-value) (buffer-local-value 'tab-width active-document tab-width) tab-width)])
    (let loop ([start 0] [column 0] [clusters '()])
      (if (= start n) (reverse clusters)
          (let* ([first (string-ref text start)]
                 [end (let extend ([i (+ start 1)] [regional-count (if (regional-indicator? first) 1 0)])
                        (if (= i n) i
                            (let ([c (string-ref text i)] [previous (string-ref text (- i 1))])
                              (if (and (not (char-whitespace? first))
                                       (or (combining-character? c) (= (char->integer c) #x200d)
                                           (= (char->integer previous) #x200d)
                                           (and (= regional-count 1) (regional-indicator? c))))
                                  (extend (+ i 1) (if (regional-indicator? c) (+ regional-count 1) regional-count)) i))))]
                 [raw (substring text start end)]
                 [width (if (char=? first #\tab) (- tab-width (modulo column tab-width)) (cluster-cell-width raw))]
                 [visible (cond [(char=? first #\tab) (make-string width #\space)]
                                [(or (char<? first #\space) (char=? first #\delete)) " "]
                                [else raw])])
            (loop end (+ column width) (cons (vector start end visible width column) clusters)))))))
(define (text-cell-width text)
  (apply + (map (lambda (cluster) (vector-ref cluster 3)) (display-clusters text))))
(define (cell-slice text offset width)
  (let ([out (open-output-string)])
    (for-each
      (lambda (cluster)
        (let* ([start (vector-ref cluster 4)] [end (+ start (vector-ref cluster 3))]
               [left (max start offset)] [right (min end (+ offset width))])
          (when (< left right)
            (display (if (and (= left start) (= right end)) (vector-ref cluster 2)
                         (make-string (- right left) #\space)) out))))
      (display-clusters text))
    (get-output-string out)))
(define (previous-character-position position)
  (if (= position 0) 0
      (let* ([start (line-start position)]
             [clusters (display-clusters (substring buffer start position))])
        (if (null? clusters) (- position 1)
            (+ start (vector-ref (car (reverse clusters)) 0))))))
(define (next-character-position position)
  (if (= position (string-length buffer)) position
      (let ([end (line-end position)])
        (if (= position end) (+ position 1)
            (+ position (vector-ref (car (display-clusters (substring buffer position end))) 1))))))
(define (position-at-column start column)
  (let loop ([clusters (display-clusters (substring buffer start (line-end start)))])
    (cond [(null? clusters) (line-end start)]
          [(>= (vector-ref (car clusters) 4) column) (+ start (vector-ref (car clusters) 0))]
          [else (loop (cdr clusters))])))
(set! clip (lambda (text) (cell-slice (safe-text text) 0 screen-columns)))

(define native-window-size
  (guard (c [else #f]) (foreign-procedure "ioctl" (int unsigned-long void*) int)))
(define-state window-size-storage (foreign-alloc 8))
(define (read-terminal-window-size)
  (and native-window-size
       (let ([request (if (memq (machine-type) '(a6osx ta6osx arm64osx tarm64osx)) #x40087468 #x5413)])
         (and (= 0 (native-window-size 0 request window-size-storage))
              (let ([rows (foreign-ref 'unsigned-16 window-size-storage 0)]
                    [columns (foreign-ref 'unsigned-16 window-size-storage 2)])
                (and (>= rows 4) (>= columns 11) (cons rows columns)))))))
(define (poll-terminal-size!)
  (let ([size (read-terminal-window-size)])
    (and size (or (not (= screen-rows (car size))) (not (= screen-columns (cdr size))))
         (begin (set! screen-rows (car size)) (set! screen-columns (cdr size)) #t))))
(let ([fallback terminal-size!])
  (set! terminal-size!
    (lambda ()
      (let ([size (read-terminal-window-size)])
        (if size (begin (set! screen-rows (car size)) (set! screen-columns (cdr size)))
            (fallback))))))
