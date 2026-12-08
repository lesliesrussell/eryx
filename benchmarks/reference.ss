;; Reproduce the previous full-buffer display strategy on the current editing
;; backend. This is a comparison implementation, not the production renderer.
(define optimized-document-layout document-layout)
(define optimized-matching-delimiters matching-delimiters)
(define optimized-cursor-row cursor-row)
(define optimized-styled-source-line styled-source-line)
(define (reference-document-layout)
  (cached-analysis reference-document-layout
    (lambda ()
      (let loop ([lines (buffer-lines)] [offset 0] [result '()])
        (if (null? lines) (list->vector (reverse result))
            (let ([line (car lines)])
              (loop (cdr lines) (+ offset 1 (string-length line))
                (cons (vector line offset (display-clusters line)) result))))))))
(define (use-reference-renderer!)
  (set! document-layout reference-document-layout)
  (set! matching-delimiters
    (lambda () (find (lambda (pair) (or (= cursor (car pair)) (= cursor (cdr pair)) (= (- cursor 1) (cdr pair)))) (delimiter-pairs))))
  (set! cursor-row
    (lambda () (let loop ([i 0] [row 0])
                 (if (= i cursor) row (loop (+ i 1) (+ row (if (char=? (string-ref buffer i) #\newline) 1 0)))))))
  (set! styled-source-line
    (lambda (entry horizontal styles ranges pair)
      (optimized-styled-source-line entry horizontal (base-syntax-styles) ranges pair))))
(define (use-optimized-renderer!)
  (set! document-layout optimized-document-layout)
  (set! matching-delimiters optimized-matching-delimiters)
  (set! cursor-row optimized-cursor-row)
  (set! styled-source-line optimized-styled-source-line))
