;; A mode can replace a boundary algorithm without replacing its commands.
(define-state motion-boundary-providers '())
(define (register-boundary-provider! mode kind procedure)
  (unless (and (mode-record mode) (memq kind '(word sentence paragraph page)) (procedure? procedure))
    (error 'motion "Invalid boundary provider"))
  (let ([key (list mode kind)])
    (set! motion-boundary-providers (cons (cons key procedure) (remp (lambda (entry) (equal? key (car entry))) motion-boundary-providers)))))
(define (boundary-provider kind)
  (let loop ([modes (mode-chain (document-mode active-document))])
    (and (pair? modes) (let ([entry (assoc (list (car modes) kind) motion-boundary-providers)])
      (if entry (cdr entry) (loop (cdr modes)))))))
(define (blank-line? position)
  (let loop ([p (line-start position)] [end (line-end position)])
    (or (= p end) (and (char-whitespace? (string-ref buffer p)) (loop (+ p 1) end)))))
(define (paragraph-position p direction)
  (if (> direction 0)
      (let skip ([p (line-start p)])
        (cond [(= p (string-length buffer)) p]
              [(blank-line? p) (skip (min (string-length buffer) (+ 1 (line-end p))))]
              [else (let scan ([p p])
                (let ([end (line-end p)])
                  (cond [(= end (string-length buffer)) end]
                        [(blank-line? (+ end 1)) (+ end 1)] [else (scan (+ end 1))])))]))
      (let skip ([p (if (and (> p 0) (= p (line-start p))) (- p 1) p)])
        (cond [(= p 0) 0] [(blank-line? p) (skip (max 0 (- (line-start p) 1)))]
              [else (let scan ([p (line-start p)])
                (cond [(= p 0) 0] [(blank-line? (- p 1)) p] [else (scan (line-start (- p 1)))]))]))))
(define (sentence-forward-position p)
  (let ([n (string-length buffer)])
    (let scan ([p p])
      (cond [(>= p n) n]
            [(memv (string-ref buffer p) '(#\. #\? #\!))
             (let close ([q (+ p 1)])
               (cond [(and (< q n) (memv (string-ref buffer q) '(#\" #\' #\) #\]))) (close (+ q 1))]
                     [(or (= q n) (char-whitespace? (string-ref buffer q))) q] [else (scan q)]))]
            [else (scan (+ p 1))]))))
(define (sentence-backward-position p)
  (let ([n (string-length buffer)])
    (let loop ([start 0] [previous 0])
      (let skip ([start start])
        (if (and (< start n) (char-whitespace? (string-ref buffer start))) (skip (+ start 1))
          (if (>= start p) previous
            (let ([end (sentence-forward-position start)])
              (if (or (>= end p) (= end n)) start (loop end start)))))))))
(define (default-boundary-position kind p direction)
  (case kind
    [(word) ((if (> direction 0) forward-word-position backward-word-position) p)]
    [(paragraph) (paragraph-position p direction)]
    [(sentence) ((if (> direction 0) sentence-forward-position sentence-backward-position) p)]
    [(page) (if (> direction 0)
      (let scan ([p p]) (cond [(= p (string-length buffer)) p] [(char=? (string-ref buffer p) #\page) (+ p 1)] [else (scan (+ p 1))]))
      (let scan ([p (max 0 (- p 1))]) (cond [(= p 0) 0] [(char=? (string-ref buffer (- p 1)) #\page) p] [else (scan (- p 1))])))]
    [else (error 'motion "Unknown boundary" kind)]))
(define (boundary-position kind p direction)
  (let* ([provider (boundary-provider kind)] [next (if provider (provider p direction) (default-boundary-position kind p direction))])
    (unless (and (integer? next) (<= 0 next (string-length buffer))
                 (if (> direction 0) (>= next p) (<= next p)))
      (error 'motion "Boundary provider returned an invalid position" next)) next))
(define (counted-boundary kind p count)
  (let loop ([p p] [n (abs count)])
    (if (= n 0) p (loop (boundary-position kind p (if (< count 0) -1 1)) (- n 1)))))
(define (move-boundary! kind direction) (move! (counted-boundary kind cursor (* direction (prefix-numeric-value)))))
(define (mark-boundary! kind)
  (let ([point cursor]) (move-boundary! kind 1) (push-mark! point #t)))
(define (kill-boundary! kind direction) (kill-range! cursor (counted-boundary kind cursor (* direction (prefix-numeric-value)))))
(define (goto-number! label action)
  (begin-prompt! label (lambda (text)
    (let ([n (string->number text)]) (unless (and (integer? n) (exact? n) (>= n 0)) (error 'goto "Enter a nonnegative integer"))
      (push-mark! cursor #f) (action n))) #f '()))
(define (goto-line! n)
  (unless (> n 0) (error 'goto-line "Lines start at 1"))
  (move! (let loop ([p 0] [remaining (- n 1)])
    (if (or (= remaining 0) (= p (string-length buffer))) p
      (loop (min (string-length buffer) (+ 1 (line-end p))) (- remaining 1))))))
(define (top-level-source-spans)
  (let ([parsed (read-source buffer active-document 0 (or filename (document-name active-document)) buffer)])
    (when (vector-ref parsed 2) (error 'defun "Source must be complete for definition motion"))
    (map (lambda (node) (cons (node-start node) (node-end node))) (vector-ref parsed 1))))
(define (definition-motion! direction end?)
  (let ([spans (top-level-source-spans)])
    (do ([i 0 (+ i 1)]) [(= i (abs (prefix-numeric-value)))]
      (let* ([forward? (if (< (prefix-numeric-value) 0) (not (> direction 0)) (> direction 0))]
             [positions (map (if end? cdr car) spans)]
             [choices (filter (lambda (p) (if forward? (> p cursor) (< p cursor))) positions)])
        (move! (if (null? choices) (if forward? (string-length buffer) 0)
          (apply (if forward? min max) choices)))))))
(define (install-motion-commands!)
  (for-each (lambda (kind)
    (let ([name (symbol->string kind)])
      (register-command! (string-append "forward-" name) "Move forward by mode-defined boundaries; honor signed counts." (lambda () (move-boundary! kind 1)))
      (register-command! (string-append "backward-" name) "Move backward by mode-defined boundaries; honor signed counts." (lambda () (move-boundary! kind -1)))
      (register-command! (string-append "mark-" name) "Mark through counted mode-defined boundaries." (lambda () (mark-boundary! kind)))
      (register-command! (string-append "kill-" name) "Kill through counted mode-defined boundaries." (lambda () (kill-boundary! kind 1))))) '(sentence paragraph page))
  (register-command! "backward-kill-sentence" "Kill backward by sentences." (lambda () (kill-boundary! 'sentence -1)))
  (register-command! "goto-line" "Go to an absolute one-based buffer line." (lambda () (goto-number! "Goto line: " goto-line!)))
  (register-command! "goto-char" "Go to a one-based character position." (lambda () (goto-number! "Goto character: " (lambda (n) (unless (> n 0) (error 'goto "Characters start at 1")) (move! (- n 1))))))
  (register-command! "move-to-column" "Move to a zero-based display column on this line." (lambda () (goto-number! "Display column: " (lambda (n) (move! (position-at-column (line-start cursor) n))))))
  (register-command! "back-to-indentation" "Move to the first nonblank character on this line."
    (lambda () (move! (let loop ([p (line-start cursor)] [end (line-end cursor)])
      (if (and (< p end) (memv (string-ref buffer p) '(#\space #\tab))) (loop (+ p 1) end) p)))))
  (register-command! "beginning-of-defun" "Move backward to a top-level Scheme form." (lambda () (definition-motion! -1 #f)))
  (register-command! "end-of-defun" "Move forward to a top-level Scheme form's end." (lambda () (definition-motion! 1 #t)))
  (for-each (lambda (entry) (bind-key! (car entry) (cdr entry)))
    '((meta-a . "backward-sentence") (meta-e . "forward-sentence") (meta-m . "back-to-indentation") (meta-g . "goto-prefix"))))
(bind-key! (string->symbol "meta-{") "backward-paragraph")
(bind-key! (string->symbol "meta-}") "forward-paragraph")
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(jump-history jump-forward-history))))
(set! extension-registry-names (unique-module-symbols (append extension-registry-names '(motion-boundary-providers))))
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(motion-boundary-providers))))

(define (delimited-source-spans)
  (structural-valid! buffer)
  (let ([pairs (delimiter-pairs)])
    (filter-map (lambda (token) (and (eq? (vector-ref token 2) 'open)
      (let ([pair (assv (- (vector-ref token 1) 1) pairs)])
        (and pair (vector (vector-ref token 0) (vector-ref token 1) (cdr pair)))))) (tokens))))
(define (list-motion-once! forward? inside?)
  (let* ([spans (delimited-source-spans)]
         [choices (filter (lambda (span) (if forward? (>= (vector-ref span 0) cursor) (<= (+ 1 (vector-ref span 2)) cursor))) spans)]
         [choices (sort (lambda (a b) (if forward? (< (vector-ref a 0) (vector-ref b 0)) (> (vector-ref a 2) (vector-ref b 2)))) choices)])
    (unless (pair? choices) (error 'list "No complete list in this direction"))
    (let* ([span (car choices)] [point (if forward? (if inside? (vector-ref span 1) (+ 1 (vector-ref span 2)))
      (if inside? (vector-ref span 2) (vector-ref span 0)))])
      (unless (<= (point-min) point (point-max)) (error 'list "List motion crosses the accessible buffer")) (move! point))))
(define (kill-expressions!)
  (let* ([point cursor] [count (prefix-numeric-value)]
         [target (let loop ([p point] [n (abs count)])
           (if (= n 0) p
             (let* ([span (structural-sibling p (>= count 0))] [next (if (< count 0) (car span) (cdr span))])
               (unless (<= (point-min) next (point-max)) (error 'sexp "Expression crosses the accessible buffer"))
               (loop next (- n 1)))))])
    (kill-range! point target)))
(define (subword-boundary? p)
  (and (> p 0) (< p (string-length buffer))
    (let ([before (string-ref buffer (- p 1))] [here (string-ref buffer p)])
      (or (not (or (char-alphabetic? before) (char-numeric? before) (memq (char-general-category before) '(Mn Mc Me))))
          (not (or (char-alphabetic? here) (char-numeric? here) (memq (char-general-category here) '(Mn Mc Me))))
          (and (or (char-lower-case? before) (char-numeric? before)) (char-upper-case? here))
          (and (char-upper-case? before) (char-upper-case? here) (< (+ p 1) (string-length buffer)) (char-lower-case? (string-ref buffer (+ p 1))))))))
(define (subword-position p direction)
  (if (> direction 0)
    (let skip ([p p])
      (cond [(>= p (point-max)) (point-max)] [(not (or (char-alphabetic? (string-ref buffer p)) (char-numeric? (string-ref buffer p)))) (skip (+ p 1))]
        [else (let scan ([p (+ p 1)]) (if (or (= p (point-max)) (subword-boundary? p)) p (scan (+ p 1))))]))
    (let skip ([p p])
      (cond [(<= p (point-min)) (point-min)] [(not (or (char-alphabetic? (string-ref buffer (- p 1))) (char-numeric? (string-ref buffer (- p 1))))) (skip (- p 1))]
        [else (let scan ([p (- p 1)]) (if (or (= p (point-min)) (subword-boundary? p)) p (scan (- p 1))))]))))
(define (install-list-motion-commands!)
  (register-command! "down-list" "Enter following lists; negative counts enter preceding lists."
    (lambda () (repeat-motion! (lambda () (list-motion-once! #t #t)) (lambda () (list-motion-once! #f #t)))))
  (register-command! "forward-list" "Move past following complete delimited lists."
    (lambda () (repeat-motion! (lambda () (list-motion-once! #t #f)) (lambda () (list-motion-once! #f #f)))))
  (register-command! "backward-list" "Move before preceding complete delimited lists."
    (lambda () (repeat-motion! (lambda () (list-motion-once! #f #f)) (lambda () (list-motion-once! #t #f)))))
  (register-command! "up-list" "Move after enclosing lists."
    (lambda () (repeat-motion! (lambda () (move! (+ 1 (vector-ref (structural-list) 2)))) up-expression!)))
  (register-command! "kill-sexp" "Kill counted complete Scheme expressions." kill-expressions!)
  (register-command! "backward-kill-sexp" "Kill preceding complete Scheme expressions."
    (lambda () (let ([count (- (prefix-numeric-value))]) (parameterize ([current-prefix-argument count]) (kill-expressions!)))))
  (register-command! "mark-defun" "Select the enclosing or following complete top-level Scheme form."
    (lambda () (let* ([spans (top-level-source-spans)] [span (or (find (lambda (span) (<= (car span) cursor (cdr span))) spans)
      (find (lambda (span) (>= (car span) cursor)) spans))])
      (unless span (error 'mark "No complete top-level form")) (move! (cdr span)) (push-mark! (car span) #t))))
  (register-command! "subword-forward" "Move forward through camel-case/acronym subwords."
    (lambda () (repeat-motion! (lambda () (move! (subword-position cursor 1))) (lambda () (move! (subword-position cursor -1))))))
  (register-command! "subword-backward" "Move backward through camel-case/acronym subwords."
    (lambda () (repeat-motion! (lambda () (move! (subword-position cursor -1))) (lambda () (move! (subword-position cursor 1))))))
  (for-each (lambda (entry) (bind-key! (car entry) (cdr entry)))
    '((control-meta-a . "beginning-of-defun") (control-meta-e . "end-of-defun") (control-meta-d . "down-list")
      (control-meta-n . "forward-list") (control-meta-p . "backward-list") (control-meta-t . "transpose-sexps")
      (control-meta-k . "kill-sexp") (control-meta-i . "complete-identifier")))
  (bind-prefix-key! #\[ "backward-page") (bind-prefix-key! #\] "forward-page")
  ;; The legacy goto prefix stores one key rather than full sequences.
  (set! project-goto-keymap (cons '(#\g . "goto-line") (cons '(#\c . "goto-char")
    (remp (lambda (entry) (memv (car entry) '(#\g #\c))) project-goto-keymap)))))
