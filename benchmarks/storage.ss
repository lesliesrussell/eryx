(import (chezscheme))
(define root ".")
(load "src/bootstrap.ss")
(define (measure label thunk)
  (collect)
  (let ([start (current-time 'time-monotonic)] [before (statistics)])
    (let ([result (thunk)])
      (let ([elapsed (time-difference (current-time 'time-monotonic) start)]
            [stats (sstats-difference (statistics) before)])
        (printf "~a: ~,3f ms, ~a allocated bytes\n" label
          (+ (* 1000 (time-second elapsed)) (/ (time-nanosecond elapsed) 1000000.0)) (sstats-bytes stats)))
      result)))
(define initial (make-string 100000 #\a))
(define reference
  (measure "100,000 characters / 100 edits + retained string snapshots"
    (lambda ()
      (let loop ([n 0] [text initial] [history '()])
        (if (= n 100) (cons text history)
            (let ([next (make-string (+ 1 (string-length text)))] [point (+ 50000 n)])
              (string-copy! text 0 next 0 point)
              (string-set! next point #\x)
              (string-copy! text point next (+ 1 point) (- (string-length text) point))
              (loop (+ n 1) (string->immutable-string next) (cons text history))))))))
(define persistent
  (measure "100,000 characters / 100 edits + retained piece snapshots"
    (lambda ()
      (let loop ([n 0] [table (text-table initial)] [history '()])
        (if (= n 100) (cons table history)
            (loop (+ n 1) (piece-table-replace table (+ 50000 n) (+ 50000 n) "x") (cons table history)))))))
(unless (string=? (car reference) (piece-table-string (car persistent))) (error 'benchmark "Text differs"))
(printf "Final pieces: ~a; snapshots: ~a; compatibility materialization is excluded from storage timing.\n"
  (length (piece-table-pieces (car persistent))) (length (cdr persistent)))
