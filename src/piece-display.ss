;; Rendering consumes piece tables and line-sized strings, preserving the public string API.
(define (table-character table position)
  (let loop ([pieces (piece-table-pieces table)] [offset 0])
    (let* ([piece (car pieces)] [end (+ offset (piece-length piece))])
      (if (< position end) (string-ref (vector-ref piece 0) (+ (vector-ref piece 1) (- position offset)))
          (loop (cdr pieces) end)))))
(define (table-text=? table text)
  (and (= (piece-table-length table) (string-length text))
    (let loop ([pieces (piece-table-pieces table)] [offset 0])
      (or (null? pieces)
        (let* ([piece (car pieces)] [source (vector-ref piece 0)] [start (vector-ref piece 1)] [n (piece-length piece)])
          (and (or (and (eq? source text) (= start offset))
                   (let compare ([i 0]) (or (= i n) (and (char=? (string-ref source (+ start i)) (string-ref text (+ offset i))) (compare (+ i 1))))))
               (loop (cdr pieces) (+ offset n))))))))
(define (dirty?) (not (table-text=? (document-table active-document) saved-buffer)))
(define (table-lines table)
  (let ([lines '()] [out (open-output-string)] [offset 0] [start 0])
    (for-each (lambda (piece)
      (let ([source (vector-ref piece 0)] [a (vector-ref piece 1)] [n (piece-length piece)])
        (do ([i 0 (+ i 1)]) [(= i n)]
          (let ([c (string-ref source (+ a i))])
            (if (char=? c #\newline)
                (begin (set! lines (cons (vector (get-output-string out) start #f '() 0 0 #f) lines))
                       (set! start (+ offset 1)))
                (write-char c out))
            (set! offset (+ offset 1)))))) (piece-table-pieces table))
    (list->vector (reverse (cons (vector (get-output-string out) start #f '() 0 0 #f) lines)))))
(define (initial-table-layout table scheme?)
  (let* ([plain (table-lines table)] [count (vector-length plain)])
    (if (not scheme?) plain
      (let loop ([first 0] [chunks '()])
        (if (= first count) (list->vector (apply append (reverse chunks)))
          (let lex ([stop (min count (+ first 128))])
            (let* ([start (vector-ref (vector-ref plain first) 1)]
                   [end (if (= stop count) (piece-table-length table) (vector-ref (vector-ref plain stop) 1))]
                   [text (piece-table-substring table start end)] [lexed (scan-scheme text)])
              (if (and (< stop count) (not (lexically-complete? lexed (string-length text))))
                  (lex (min count (+ stop (max 1 (- stop first)))))
                  (let* ([entries (build-line-entries text start lexed)]
                         [n (- (vector-length entries) (if (< stop count) 1 0))])
                    (loop stop (cons (let walk ([i 0]) (if (= i n) '() (cons (vector-ref entries i) (walk (+ i 1))))) chunks)))))))))))
(define (display-analysis document)
  (let* ([table (document-table document)] [old (hashtable-ref display-analyses document #f)]
         [scheme? (scheme-display-document? document)])
    (if (and old (eq? table (vector-ref old 0)) (eq? scan-scheme (vector-ref old 2)) (eq? scheme? (vector-ref old 3))) old
      (let* ([entries (initial-table-layout table scheme?)] [analysis (vector table entries scan-scheme scheme?)])
        (set! performance-last-relex-lines (vector-length entries))
        (hashtable-set! display-analyses document analysis) analysis))))
(define (table-display-change! document old-table table start end replacement)
  (let ([analysis (hashtable-ref display-analyses document #f)])
    (if (not (and analysis (eq? old-table (vector-ref analysis 0)) (eq? scan-scheme (vector-ref analysis 2))
                  (eq? (scheme-display-document? document) (vector-ref analysis 3))))
        (hashtable-delete! display-analyses document)
      (let* ([entries (vector-ref analysis 1)] [scheme? (vector-ref analysis 3)]
             [row (line-index-row entries start)] [last-row (line-index-row entries end)]
             [first (let restart ([r row]) (let ([d (vector-ref (vector-ref entries r) 4)]) (if (= d 0) r (restart (- r d)))))]
             [a (vector-ref (vector-ref entries first) 1)] [delta (- (string-length replacement) (- end start))]
             [initial-stop (min (vector-length entries) (+ 1 last-row (vector-ref (vector-ref entries last-row) 5)))])
        (let relex ([stop initial-stop])
          (let* ([stop (let neutral ([s stop])
                        (if (and (< s (vector-length entries)) (> (vector-ref (vector-ref entries s) 4) 0))
                            (neutral (min (vector-length entries) (+ s 1 (vector-ref (vector-ref entries s) 5)))) s))]
                 [b (if (= stop (vector-length entries)) (piece-table-length old-table) (vector-ref (vector-ref entries stop) 1))]
                 [chunk (piece-table-substring table a (+ b delta))] [lexed (if scheme? (scan-scheme chunk) '())])
            (if (and (< stop (vector-length entries)) (not (lexically-complete? lexed (string-length chunk))))
                (relex (min (vector-length entries) (+ stop (max 1 (- stop first)))))
                (let* ([middle (build-line-entries chunk a lexed)]
                       [n (- (vector-length middle) (if (< stop (vector-length entries)) 1 0))]
                       [result (make-vector (+ first n (- (vector-length entries) stop)))])
                  (do ([i 0 (+ i 1)]) [(= i first)] (vector-set! result i (vector-ref entries i)))
                  (do ([i 0 (+ i 1)]) [(= i n)] (vector-set! result (+ first i) (vector-ref middle i)))
                  (do ([i stop (+ i 1)] [to (+ first n) (+ to 1)]) [(= i (vector-length entries))]
                    (let ([copy (vector-copy (vector-ref entries i))])
                      (vector-set! copy 1 (+ delta (vector-ref copy 1))) (vector-set! result to copy)))
                  (set! performance-last-relex-lines n)
                  (hashtable-set! display-analyses document (vector table result scan-scheme scheme?))))))))))
;; The public getter may later materialize a compatibility string. Its old
;; invalidation callback must leave a current table analysis intact.
(define (incremental-display-change! document old new edit)
  (let ([analysis (hashtable-ref display-analyses document #f)])
    (unless (and analysis (eq? (document-table document) (vector-ref analysis 0)))
      (hashtable-delete! display-analyses document))))
(define (highlight-ranges)
  (filter-map (lambda (item) (and (car item) (list (caar item) (cdar item) (cdr item))))
    (list (cons (and (not (and (top-level-bound? 'rectangle-mark-active?) (rectangle-mark-active?))) (selection-range)) (theme-style 'selection)) (cons search-highlight (theme-style 'search))
          (cons evaluation-highlight (theme-style 'selection))
          (cons (and diagnostic-highlight (eq? (location-document diagnostic-highlight) active-document)
                     (table-text=? (document-table active-document) (location-text diagnostic-highlight))
                     (cons (location-start diagnostic-highlight) (location-end diagnostic-highlight))) (theme-style 'error)))))
(define (performance-matching-delimiters)
  (and (scheme-display-document? active-document)
       (let* ([entries (performance-document-layout)]
              [position (cond [(and (< cursor (document-length active-document)) (memv (table-character (document-table active-document) cursor) '(#\( #\) #\[ #\]))) cursor]
                              [(and (> cursor 0) (memv (table-character (document-table active-document) (- cursor 1)) '(#\) #\]))) (- cursor 1)] [else #f])])
         (and position
              (let* ([row (line-index-row entries position)] [entry (vector-ref entries row)]
                     [relative (- position (vector-ref entry 1))]
                     [target (find (lambda (token) (and (memq (vector-ref token 2) '(open close))
                                                        (<= (vector-ref token 0) relative) (< relative (vector-ref token 1)))) (vector-ref entry 3))])
                (and target
                     (let* ([forward? (eq? (vector-ref target 2) 'open)]
                            [direction (if forward? 1 -1)]
                            [mate (lambda (c) (case c [(#\() #\)] [(#\[) #\]] [(#\)) #\(] [(#\]) #\[]))])
                       (let rows ([r row] [stack (list (mate (table-character (document-table active-document) position)))])
                         (and (<= 0 r) (< r (vector-length entries))
                              (let* ([entry (vector-ref entries r)]
                                     [delimiters (filter (lambda (token) (memq (vector-ref token 2) '(open close))) (vector-ref entry 3))])
                                (let walk ([rest (if forward? delimiters (reverse delimiters))] [stack stack])
                                  (if (null? rest) (rows (+ r direction) stack)
                                      (let* ([token (car rest)]
                                             [p (+ (vector-ref entry 1) (if (eq? (vector-ref token 2) 'open) (- (vector-ref token 1) 1) (vector-ref token 0)))]
                                             [c (table-character (document-table active-document) p)] [opening? (memv c '(#\( #\[))])
                                        (cond [(if forward? (<= p position) (>= p position)) (walk (cdr rest) stack)]
                                              [(if forward? opening? (not opening?)) (walk (cdr rest) (cons (mate c) stack))]
                                              [(not (char=? c (car stack))) #f]
                                              [(null? (cdr stack)) (if forward? (cons position p) (cons p position))]
                                              [else (walk (cdr rest) (cdr stack))]))))))))))))))
