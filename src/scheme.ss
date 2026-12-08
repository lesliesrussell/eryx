;; Tokens carry character offsets. The Chez reader validates expression spans;
;; lexing supplies display colors and delimiters even for incomplete source.
(define-state evaluation-highlight #f)
(define (filter-map procedure items)
  (let loop ([items items] [result '()])
    (if (null? items) (reverse result)
        (let ([value (procedure (car items))])
          (loop (cdr items) (if value (cons value result) result))))))
(define (delimiter? c)
  (or (char-whitespace? c) (memv c '(#\( #\) #\[ #\] #\" #\; #\' #\` #\,))))
(define (reader-end text start)
  (guard (c [else #f])
    (let* ([port (open-input-string (substring text start (string-length text)))]
           [datum (read port)])
      (and (not (eof-object? datum)) (+ start (port-position port))))))
(define (scan-scheme text)
  (let ([n (string-length text)])
    (define (at? i c) (and (< i n) (char=? (string-ref text i) c)))
    (define (quoted-end start quote)
      (let loop ([i (+ start 1)])
        (cond [(>= i n) n] [(at? i #\\) (loop (min n (+ i 2)))]
              [(at? i quote) (+ i 1)] [else (loop (+ i 1))])))
    (define (block-end start)
      (let loop ([i (+ start 2)] [depth 1])
        (cond [(>= i n) n]
              [(and (at? i #\#) (at? (+ i 1) #\|)) (loop (+ i 2) (+ depth 1))]
              [(and (at? i #\|) (at? (+ i 1) #\#))
               (if (= depth 1) (+ i 2) (loop (+ i 2) (- depth 1)))]
              [else (loop (+ i 1) depth)])))
    (let loop ([i 0] [tokens '()])
      (if (>= i n) (reverse tokens)
          (let* ([c (string-ref text i)]
                 [kind
                  (cond [(char-whitespace? c) 'space]
                        [(or (char=? c #\;)
                             (and (char=? c #\#) (or (at? (+ i 1) #\|) (at? (+ i 1) #\;)))) 'comment]
                        [(char=? c #\") 'string]
                        [(memv c '(#\( #\[)) 'open]
                        [(and (char=? c #\#) (or (at? (+ i 1) #\() (at? (+ i 1) #\[))) 'open]
                        [(memv c '(#\) #\])) 'close]
                        [(memv c '(#\' #\` #\,)) 'prefix]
                        [else 'atom])]
                 [end
                  (cond
                    [(char=? c #\;) (let skip ([j i]) (if (or (= j n) (at? j #\newline)) j (skip (+ j 1))))]
                    [(and (char=? c #\#) (at? (+ i 1) #\|)) (block-end i)]
                    [(and (char=? c #\#) (at? (+ i 1) #\;)) (or (reader-end text (+ i 2)) n)]
                    [(memv c '(#\" #\|)) (quoted-end i c)]
                    [(and (char=? c #\#) (at? (+ i 1) #\\))
                     (let skip ([j (min n (+ i 3))])
                       (if (or (= j n) (delimiter? (string-ref text j))) j (skip (+ j 1))))]
                    [(eq? kind 'open) (if (char=? c #\#) (+ i 2) (+ i 1))]
                    [(memq kind '(space close)) (+ i 1)]
                    [(eq? kind 'prefix) (if (and (char=? c #\,) (at? (+ i 1) #\@)) (+ i 2) (+ i 1))]
                    [else (let skip ([j (+ i 1)])
                            (if (or (= j n) (delimiter? (string-ref text j))) j (skip (+ j 1))))])])
            (loop end (if (eq? kind 'space) tokens
                          (cons (vector i end kind (substring text i end)) tokens))))))))
(define (tokens)
  (cached-analysis scan-scheme (lambda () (scan-scheme buffer))))
(define (expression-spans)
  (cached-analysis expression-spans
    (lambda ()
      (let* ([parsed (document-source active-document)] [seen (make-eq-hashtable)] [spans '()])
        (define (walk object)
          (unless (hashtable-contains? seen object)
            (when (or (annotation? object) (pair? object) (vector? object))
              (hashtable-set! seen object #t))
            (cond [(annotation? object)
                   (let ([source (annotation-source object)])
                     (set! spans (cons (cons (source-object-bfp source) (source-object-efp source)) spans)))
                   (walk (annotation-expression object))]
                  [(pair? object) (walk (car object)) (walk (cdr object))]
                  [(vector? object) (vector-for-each walk object)])))
        (for-each walk (vector-ref parsed 1))
        (let ([complete (reverse spans)])
          (if (not (vector-ref parsed 2)) complete
              ;; Preserve useful motion in an incomplete final form. Balanced
              ;; regions are structural candidates; evaluation still reads them.
              (append complete
                (let ([pairs (delimiter-pairs)] [start (vector-ref parsed 3)])
                  (filter-map
                    (lambda (token)
                      (and (>= (vector-ref token 0) start)
                           (case (vector-ref token 2)
                             [(open) (let ([pair (assv (- (vector-ref token 1) 1) pairs)])
                                       (and pair (cons (vector-ref token 0) (+ 1 (cdr pair)))))]
                             [(atom string)
                              (and (reader-end (vector-ref token 3) 0) (cons (vector-ref token 0) (vector-ref token 1)))]
                             [(prefix)
                              (let ([end (reader-end buffer (vector-ref token 0))])
                                (and end (cons (vector-ref token 0) end)))]
                             [else #f]))) (tokens))))))))))
(define (expression-at-point)
  (let* ([spans (expression-spans)]
         [inside (filter (lambda (span) (and (<= (car span) cursor) (< cursor (cdr span)))) spans)]
         [candidates (if (pair? inside) inside
                         (filter (lambda (span) (= cursor (cdr span))) spans))])
    (and (pair? candidates)
         (car (sort (lambda (a b) (< (- (cdr a) (car a)) (- (cdr b) (car b)))) candidates)))))
(define (evaluate-at-point!)
  (let ([span (expression-at-point)])
    (if span
        (begin (set! evaluation-highlight span)
               (evaluate-text! (substring buffer (car span) (cdr span)) active-document (car span)))
        (message! "No complete expression at point"))))
(define (forward-expression!)
  (let* ([spans (expression-spans)]
         [at (filter (lambda (span) (= (car span) cursor)) spans)]
         [next (filter (lambda (span) (> (car span) cursor)) spans)]
         [choices (if (pair? at) at next)])
    (when (pair? choices) (move! (cdr (car choices))))))
(define (backward-expression!)
  (let ([spans (filter (lambda (span) (< (car span) cursor)) (expression-spans))])
    (when (pair? spans)
      (let* ([ends (filter (lambda (span) (<= (cdr span) cursor)) spans)]
             [choices (if (pair? ends) ends spans)]
             [end (apply max (map cdr choices))]
             [same (filter (lambda (span) (= (cdr span) end)) choices)])
        (move! (apply min (map car same)))))))
(define (up-expression!)
  (let ([spans (filter (lambda (span) (and (< (car span) cursor) (< cursor (cdr span))))
                       (expression-spans))])
    (when (pair? spans) (move! (apply max (map car spans))))))
(define (delimiter-pairs)
  (cached-analysis delimiter-pairs (lambda ()
  (let loop ([rest (tokens)] [stack '()] [pairs '()])
    (if (null? rest) pairs
        (let* ([token (car rest)] [kind (vector-ref token 2)])
          (cond [(eq? kind 'open) (loop (cdr rest) (cons token stack) pairs)]
                [(and (eq? kind 'close) (pair? stack))
                 (let* ([open (car stack)]
                        [open-char (string-ref buffer (- (vector-ref open 1) 1))]
                        [close-char (string-ref buffer (vector-ref token 0))])
                   (if (or (and (char=? open-char #\() (char=? close-char #\)))
                           (and (char=? open-char #\[) (char=? close-char #\])))
                       (loop (cdr rest) (cdr stack)
                             (cons (cons (- (vector-ref open 1) 1) (vector-ref token 0)) pairs))
                       (loop (cdr rest) '() pairs)))]
                [else (loop (cdr rest) stack pairs)])))))))
(define (matching-delimiters)
  (find (lambda (pair) (or (= cursor (car pair)) (= cursor (cdr pair))
                            (= (- cursor 1) (cdr pair)))) (delimiter-pairs)))
(define-state indentation-rules
  '("define" "define-syntax" "define-record-type" "define-state" "lambda" "case-lambda"
    "let" "let*" "letrec" "letrec*" "let-values" "let*-values" "let-syntax" "letrec-syntax"
    "if" "cond" "case" "when" "unless" "begin" "begin0" "do" "guard" "parameterize"
    "dynamic-wind" "with-exception-handler" "syntax-rules" "syntax-case" "library" "module"))
(define (indentation-column open closing?)
  (let* ([p (- (vector-ref open 1) 1)]
         [base (text-cell-width (substring buffer (line-start p) p))]
         [line-end-position (line-end p)]
         [following (filter (lambda (token) (and (>= (vector-ref token 0) (vector-ref open 1))
                                                  (< (vector-ref token 0) line-end-position)
                                                  (not (eq? (vector-ref token 2) 'comment)))) (tokens))])
    (cond [closing? base]
          [(null? following) (+ base 2)]
          [(eq? (vector-ref (car following) 2) 'open) (+ base 1)]
          [(member (vector-ref (car following) 3) indentation-rules) (+ base 2)]
          [(and (pair? (cdr following)) (not (eq? (vector-ref (cadr following) 2) 'close)))
           (text-cell-width (substring buffer (line-start p) (vector-ref (cadr following) 0)))]
          [else (+ base 2)])))
(define (indent-line!)
  (let* ([start (line-start cursor)] [end (line-end cursor)]
         [literal? (find (lambda (token)
                           (and (memq (vector-ref token 2) '(string comment))
                                (< (vector-ref token 0) start) (< start (vector-ref token 1)))) (tokens))]
         [first (let loop ([p start])
                  (if (and (< p end) (memv (string-ref buffer p) '(#\space #\tab)))
                      (loop (+ p 1)) p))]
         [before (filter (lambda (token) (< (vector-ref token 0) start)) (tokens))]
         [stack (let loop ([rest before] [stack '()])
                  (if (null? rest) stack
                      (case (vector-ref (car rest) 2)
                        [(open) (loop (cdr rest) (cons (car rest) stack))]
                        [(close) (loop (cdr rest) (if (pair? stack) (cdr stack) stack))]
                        [else (loop (cdr rest) stack)])))]
         [indent (if (null? stack) 0
                     (let* ([open (car stack)] [p (- (vector-ref open 1) 1)]
                            [closing? (and (< first end) (memv (string-ref buffer first) '(#\) #\])))])
                       (indentation-column open closing?)))]
         [point-offset (- cursor first)])
    (unless (or literal? (string=? (substring buffer start first) (make-string indent #\space)))
      (replace-range! start first (make-string indent #\space))
      (move! (+ start indent (max 0 point-offset))))))
(define (newline-and-indent!)
  (with-edit-group! (lambda () (insert! "\n") (indent-line!))))
