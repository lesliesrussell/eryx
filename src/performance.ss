;; Retain immutable strings at the public boundary, but reuse line analysis,
;; glyph layouts and lexical fragments outside the edited lexical region.
(define-state display-analyses (make-weak-eq-hashtable))
(define-state performance-last-relex-lines 0)
(define (line-index-row entries position)
  (let loop ([lo 0] [hi (vector-length entries)])
    (if (>= (+ lo 1) hi) lo
        (let ([mid (quotient (+ lo hi) 2)])
          (if (<= (vector-ref (vector-ref entries mid) 1) position) (loop mid hi) (loop lo mid))))))
(define (unescaped-ending? text c)
  (let ([n (string-length text)])
    (and (> n 1) (char=? (string-ref text (- n 1)) c)
         (even? (let loop ([i (- n 2)] [count 0])
                  (if (and (>= i 0) (char=? (string-ref text i) #\\)) (loop (- i 1) (+ count 1)) count))))))
(define (unfinished-lexical-token? token)
  (let ([kind (vector-ref token 2)] [text (vector-ref token 3)])
    (cond [(eq? kind 'string) (not (unescaped-ending? text #\"))]
          [(and (eq? kind 'atom) (> (string-length text) 0) (char=? (string-ref text 0) #\|))
           (not (unescaped-ending? text #\|))]
          [(and (eq? kind 'comment) (string-prefix? "#|" text))
           (let loop ([i 2] [depth 1])
             (cond [(>= i (string-length text)) (> depth 0)]
                   [(and (< (+ i 1) (string-length text)) (string=? (substring text i (+ i 2)) "#|"))
                    (loop (+ i 2) (+ depth 1))]
                   [(and (< (+ i 1) (string-length text)) (string=? (substring text i (+ i 2)) "|#"))
                    (loop (+ i 2) (- depth 1))]
                   [else (loop (+ i 1) depth)]))]
          [(and (eq? kind 'comment) (string-prefix? "#;" text)) (not (reader-end text 2))]
          [else #f])))
(define (lexically-complete? tokens length)
  (or (null? tokens)
      (let ([last (car (reverse tokens))])
        (or (< (vector-ref last 1) length) (not (unfinished-lexical-token? last))))))
(define (build-line-entries text offset tokens)
  (let* ([entries
          (list->vector
            (let loop ([i 0] [start 0] [entries '()])
              (cond [(= i (string-length text))
                     (reverse (cons (vector (substring text start i) (+ offset start) #f '() 0 0 #f) entries))]
                    [(char=? (string-ref text i) #\newline)
                     (loop (+ i 1) (+ i 1) (cons (vector (substring text start i) (+ offset start) #f '() 0 0 #f) entries))]
                    [else (loop (+ i 1) start entries)])))]
         [n (string-length text)])
    (for-each
      (lambda (token)
        (let* ([start (vector-ref token 0)] [end (vector-ref token 1)]
               [first (line-index-row entries (+ offset start))]
               [last (line-index-row entries (+ offset (max start (- end 1))))]
               [last (if (and (= end n) (unfinished-lexical-token? token)) (- (vector-length entries) 1) last)])
          (do ([row first (+ row 1)]) [(> row last)]
            (let* ([entry (vector-ref entries row)] [line-start (- (vector-ref entry 1) offset)]
                   [a (max start line-start)] [b (min end (+ line-start (string-length (vector-ref entry 0))))])
              (when (< a b)
                (vector-set! entry 3 (cons (vector (- a line-start) (- b line-start) (vector-ref token 2) (vector-ref token 3)) (vector-ref entry 3))))
              (vector-set! entry 4 (max (vector-ref entry 4) (- row first)))
              (vector-set! entry 5 (max (vector-ref entry 5) (- last row))))))) tokens)
    (do ([row 0 (+ row 1)]) [(= row (vector-length entries))]
      (let ([entry (vector-ref entries row)]) (vector-set! entry 3 (reverse (vector-ref entry 3)))))
    entries))
(define (scheme-display-document? document)
  (and (member (buffer-mode-name document) '("Scheme" "Scheme REPL")) #t))
(define (display-analysis document)
  (let* ([text (document-text document)] [old (hashtable-ref display-analyses document #f)]
         [scheme? (scheme-display-document? document)])
    (if (and old (eq? text (vector-ref old 0)) (eq? scan-scheme (vector-ref old 2)) (eq? scheme? (vector-ref old 3))) old
        (let* ([entries (build-line-entries text 0 (if scheme? (scan-scheme text) '()))]
               [analysis (vector text entries scan-scheme scheme?)])
          (set! performance-last-relex-lines (vector-length entries))
          (hashtable-set! display-analyses document analysis) analysis))))
(define (incremental-display-change! document old-text new-text edit)
  (let ([analysis (hashtable-ref display-analyses document #f)])
    (if (not (and analysis edit (eq? old-text (vector-ref analysis 0))
                  (eq? scan-scheme (vector-ref analysis 2)) (eq? (scheme-display-document? document) (vector-ref analysis 3))))
        (hashtable-delete! display-analyses document)
        (let* ([entries (vector-ref analysis 1)] [scheme? (vector-ref analysis 3)]
               [row (line-index-row entries (vector-ref edit 1))]
               [last-row (line-index-row entries (vector-ref edit 2))]
               [first (let restart ([row row])
                        (let ([distance (vector-ref (vector-ref entries row) 4)])
                          (if (= distance 0) row (restart (- row distance)))))]
               [start (vector-ref (vector-ref entries first) 1)]
               [delta (- (string-length new-text) (string-length old-text))]
               [initial-stop (min (vector-length entries) (+ 1 last-row (vector-ref (vector-ref entries last-row) 5)))])
          (let relex ([stop initial-stop])
            (let* ([stop (let neutral-boundary ([stop stop])
                           (if (and (< stop (vector-length entries)) (> (vector-ref (vector-ref entries stop) 4) 0))
                               (neutral-boundary (min (vector-length entries) (+ stop 1 (vector-ref (vector-ref entries stop) 5)))) stop))]
                   [end (if (= stop (vector-length entries)) (string-length old-text) (vector-ref (vector-ref entries stop) 1))]
                   [end (+ end delta)] [chunk (substring new-text start end)]
                   [lexed (if scheme? (scan-scheme chunk) '())])
              (if (and (< stop (vector-length entries)) (not (lexically-complete? lexed (string-length chunk))))
                  (relex (min (vector-length entries) (+ stop (max 1 (- stop first)))))
                  (let* ([middle (build-line-entries chunk start lexed)]
                         [middle-count (- (vector-length middle) (if (< stop (vector-length entries)) 1 0))]
                         [result (make-vector (+ first middle-count (- (vector-length entries) stop)))])
                    (do ([i 0 (+ i 1)]) [(= i first)] (vector-set! result i (vector-ref entries i)))
                    (do ([i 0 (+ i 1)]) [(= i middle-count)] (vector-set! result (+ first i) (vector-ref middle i)))
                    (do ([i stop (+ i 1)] [to (+ first middle-count) (+ to 1)]) [(= i (vector-length entries))]
                      (let* ([old (vector-ref entries i)] [copy (vector-copy old)])
                        (vector-set! copy 1 (+ delta (vector-ref old 1)))
                        (vector-set! result to copy)))
                    (set! performance-last-relex-lines middle-count)
                    (hashtable-set! display-analyses document (vector new-text result scan-scheme scheme?))))))))))
(define (performance-document-layout)
  (let ([entries (vector-ref (display-analysis active-document) 1)])
    (if (top-level-bound? 'restricted-display-layout) (restricted-display-layout entries) entries)))
(define (line-entry-clusters entry)
  (or (vector-ref entry 2)
      (let ([clusters (display-clusters (vector-ref entry 0))]) (vector-set! entry 2 clusters) clusters)))
(define (line-base-styles entry)
  (let* ([scheme? (scheme-display-document? active-document)] [key (if scheme? token-color plain-style-cache-key)]
         [old (vector-ref entry 6)])
    (if (and old (eq? key (car old))) (cdr old)
        (let ([styles (make-vector (string-length (vector-ref entry 0)) "\x1b;[0m")])
          (when scheme?
            (for-each (lambda (token)
                        (let ([color (token-color token)])
                          (do ([i (vector-ref token 0) (+ i 1)]) [(= i (vector-ref token 1))] (vector-set! styles i color)))) (vector-ref entry 3)))
          (vector-set! entry 6 (cons key styles)) styles))))
(define (performance-cursor-row) (line-index-row (performance-document-layout) cursor))
(define (performance-matching-delimiters)
  (and (scheme-display-document? active-document)
       (let* ([entries (performance-document-layout)]
              [position (cond [(and (< cursor (string-length buffer)) (memv (string-ref buffer cursor) '(#\( #\) #\[ #\]))) cursor]
                              [(and (> cursor 0) (memv (string-ref buffer (- cursor 1)) '(#\) #\]))) (- cursor 1)] [else #f])])
         (and position
              (let* ([row (line-index-row entries position)] [entry (vector-ref entries row)]
                     [relative (- position (vector-ref entry 1))]
                     [target (find (lambda (token) (and (memq (vector-ref token 2) '(open close))
                                                        (<= (vector-ref token 0) relative) (< relative (vector-ref token 1)))) (vector-ref entry 3))])
                (and target
                     (let* ([forward? (eq? (vector-ref target 2) 'open)]
                            [direction (if forward? 1 -1)]
                            [mate (lambda (c) (case c [(#\() #\)] [(#\[) #\]] [(#\)) #\(] [(#\]) #\[]))])
                       (let rows ([r row] [stack (list (mate (string-ref buffer position)))])
                         (and (<= 0 r) (< r (vector-length entries))
                              (let* ([entry (vector-ref entries r)]
                                     [delimiters (filter (lambda (token) (memq (vector-ref token 2) '(open close))) (vector-ref entry 3))])
                                (let walk ([rest (if forward? delimiters (reverse delimiters))] [stack stack])
                                  (if (null? rest) (rows (+ r direction) stack)
                                      (let* ([token (car rest)]
                                             [p (+ (vector-ref entry 1) (if (eq? (vector-ref token 2) 'open) (- (vector-ref token 1) 1) (vector-ref token 0)))]
                                             [c (string-ref buffer p)] [opening? (memv c '(#\( #\[))])
                                        (cond [(if forward? (<= p position) (>= p position)) (walk (cdr rest) stack)]
                                              [(if forward? opening? (not opening?)) (walk (cdr rest) (cons (mate c) stack))]
                                              [(not (char=? c (car stack))) #f]
                                              [(null? (cdr stack)) (if forward? (cons position p) (cons p position))]
                                              [else (walk (cdr rest) (cdr stack))]))))))))))))))
(define (install-performance-backend!)
  (set! document-layout performance-document-layout)
  (set! cursor-row performance-cursor-row)
  (set! matching-delimiters performance-matching-delimiters))
(when (top-level-bound? 'document-layout) (install-performance-backend!))
