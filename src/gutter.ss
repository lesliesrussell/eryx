(define-state line-number-mode
  (let ([value (getenv "ERYX_LINE_NUMBERS")])
    (cond [(equal? value "off") #f] [(equal? value "relative") 'relative]
          [(equal? value "visual") 'visual] [else 'absolute])))
(define-state gutter-enabled? (not (equal? (getenv "ERYX_GUTTER") "off")))
(define-state wrap-lines? #f)
(define-state window-wrap-offsets (make-weak-eq-hashtable))
(define-state window-screen-rows (make-weak-eq-hashtable))
(define-state saved-line-caches (make-weak-eq-hashtable))
(define (numbered-buffer? document)
  (and (not (document-ephemeral document)) (not (repl-buffer?))))
(define (saved-lines document)
  (let* ([text (document-saved document)] [old (hashtable-ref saved-line-caches document #f)])
    (if (and old (eq? text (car old))) (cdr old)
      (let ([lines (list->vector (text-lines text))]) (hashtable-set! saved-line-caches document (cons text lines)) lines))))
(define (gutter-error-rows document entries)
  (let ([locations (append (map (lambda (hit) (vector-ref hit 0)) project-check-hits)
                    (map (lambda (diagnostic) (vector-ref diagnostic 2)) diagnostics)
                    (if (top-level-bound? 'live-test-results)
                      (filter-map (lambda (result) (and (not (eq? (vector-ref result 1) 'passed)) (vector-ref result 3))) live-test-results) '())
                    (if (top-level-bound? 'project-jobs)
                      (apply append (map (lambda (job)
                        (if (and (eq? (project-job-state job) 'failed) (memq (project-job-kind job) '(build test)))
                          (map (lambda (entry) (vector-ref (cdr entry) 0))
                            (hashtable-ref project-job-locations (project-job-document job) '())) '())) project-jobs)) '()))])
    (filter-map (lambda (location)
      (and location (or (eq? document (location-document location))
                       (and (document-path document) (equal? (document-path document) (location-path location))))
           (table-text=? (document-table document) (location-text location))
           (line-index-row entries (location-start location)))) locations)))
(define (wrap-starts entry width)
  (let loop ([rest (line-entry-clusters entry)] [start 0] [total 0] [result '(0)])
    (if (null? rest)
        (reverse (if (= (- total start) width) (cons total result) result))
        (let* ([cluster (car rest)] [column (vector-ref cluster 4)] [n (vector-ref cluster 3)])
          (if (and (> column start) (> (+ column n) (+ start width)))
              (loop rest column total (cons column result))
              (loop (cdr rest) start (+ column n) result))))))
(define (window-source-view window document width body selected?)
  (let* ([entries (document-layout)] [count (vector-length entries)] [row (line-index-row entries cursor)]
         [entry (vector-ref entries row)] [local (- cursor (vector-ref entry 1))]
         [column (text-cell-width (substring (vector-ref entry 0) 0 local))]
         [numbered? (numbered-buffer? document)] [mode (and numbered? (buffer-local-value 'line-number-mode document line-number-mode))]
         [gutter? (and numbered? (buffer-local-value 'gutter-enabled? document gutter-enabled?))]
         [digits (min (max 2 (string-length (number->string count))) (max 1 (- width (if gutter? 6 4))))]
         [margin (if (or mode gutter?) (min (- width 3) (+ (if mode digits 0) (if gutter? 2 0) 1)) 0)]
         [content-width (max 1 (- width margin))] [wrap? (or (buffer-local-value 'wrap-lines? document wrap-lines?) (eq? mode 'visual))]
         [starts (lambda (r) (if wrap? (wrap-starts (vector-ref entries r) content-width) '(0)))]
         [point-starts (starts row)]
         [point-segment (let loop ([rest (cdr point-starts)] [n 0])
                          (if (and (pair? rest) (<= (car rest) column)) (loop (cdr rest) (+ n 1)) n))]
         [horizontal (if wrap? (list-ref point-starts point-segment) (max 0 (- column (- content-width 1))))]
         [errors (if gutter? (gutter-error-rows document entries) '())]
         [saved (and gutter? (saved-lines document))]
         [ranges (if (or selected? (and prompt-label (string=? (document-name document) "*Completions*"))) (highlight-ranges) '())] [pair (and selected? (matching-delimiters))]
         [scroll (max 0 (min scroll-row (- count 1)))]
         [sub (if wrap? (hashtable-ref window-wrap-offsets window 0) 0)] [rows '()] [point-index #f])
    (define (collect!)
      (set! rows '()) (set! point-index #f)
      (let loop ([r scroll] [s (min sub (- (length (starts scroll)) 1))] [i 0])
        (when (and (< r count) (< i body))
          (let* ([offsets (starts r)] [offset (if wrap? (list-ref offsets s) horizontal)])
            (when (and (= r row) (= s point-segment)) (set! point-index i))
            (set! rows (cons (vector r s offset) rows))
            (if (and wrap? (< (+ s 1) (length offsets))) (loop r (+ s 1) (+ i 1)) (loop (+ r 1) 0 (+ i 1)))))))
    (when (or (< row scroll) (>= row (+ scroll (max 1 body)))) (set! scroll row) (set! sub 0))
    (collect!)
    (unless point-index
      (set! scroll row) (set! sub (if wrap? (max 0 (- point-segment (max 0 (- body 1)))) 0)) (collect!))
    (set! scroll-row scroll) (editor-window-start-set! window scroll)
    (hashtable-set! window-wrap-offsets window sub)
    (let ([point-index (or point-index 0)] [result (make-vector body "")])
      (for-each
        (lambda (visible index)
          (let* ([r (vector-ref visible 0)] [s (vector-ref visible 1)] [entry (vector-ref entries r)]
                 [number (cond [(not mode) ""] [(eq? mode 'visual) (number->string (if (= index point-index) (+ row 1) (abs (- index point-index))))]
                               [(> s 0) "↪"] [(eq? mode 'relative) (number->string (if (= r row) (+ r 1) (abs (- r row))))]
                               [else (number->string (+ r 1))])]
                 [marker (cond [(memv r errors) "!"] [(and saved (or (>= r (vector-length saved))
                         (not (string=? (vector-ref entry 0) (vector-ref saved r))))) "+"] [else " "])]
                 [marker (if gutter? (editor-gutter-marker document r (vector-ref entry 0) marker) marker)]
                 [number (if (> (string-length number) digits)
                             (string-append "…" (substring number (+ 1 (- (string-length number) digits)) (string-length number))) number)]
                 [label (string-append (if gutter? (string-append marker " ") "")
                          (if mode (string-append (make-string (max 0 (- digits (string-length number))) #\space) number) "")
                          (if (> margin 0) "│" ""))]
                 [text (parameterize ([viewport-width content-width])
                         (styled-source-line entry (vector-ref visible 2) #f ranges pair))])
            (vector-set! result index (string-append (theme-style 'gutter) label (theme-style 'default) text))))
        (reverse rows) (iota (length rows)))
      (hashtable-set! window-screen-rows window (vector (list->vector (reverse rows)) margin entries))
      (vector result row column point-index (+ margin (min (- content-width 1) (- column horizontal)))))))
(define (set-line-numbers! mode)
  (unless (memq mode '(#f absolute relative visual)) (error 'line-numbers "Use off, absolute, relative, or visual"))
  (set! line-number-mode mode) (hashtable-clear! window-wrap-offsets)
  (message! (format "Line numbers: ~a" (or mode 'off))))
(define (install-gutter-commands!)
  (register-command! "line-numbers" "Choose off, absolute, relative, or visual-relative line numbers."
    (lambda () (begin-prompt! "Line numbers: " (lambda (text) (set-line-numbers! (if (string=? text "off") #f (string->symbol text))))
                 '("off" "absolute" "relative" "visual") '())))
  (register-command! "toggle-gutter" "Toggle changed-line and diagnostic gutter marks."
    (lambda () (set! gutter-enabled? (not gutter-enabled?))))
  (register-command! "toggle-line-wrap" "Toggle wrapping at window width."
    (lambda () (set! wrap-lines? (not wrap-lines?)) (hashtable-clear! window-wrap-offsets))))
(install-performance-backend!)
(define (parse-mouse-key sequence)
  (guard (condition [else 'ignored])
    (let* ([last (- (string-length sequence) 1)]
           [parts (map string->number (split-at-character (substring sequence 1 last) #\;))])
      (if (and (= (length parts) 3) (for-all (lambda (n) (and n (integer? n) (>= n 0))) parts))
          (list 'mouse (car parts) (cadr parts) (caddr parts) (char=? (string-ref sequence last) #\m)) 'ignored))))
(define (handle-mouse! event)
  (when (and (= (cadr event) 0) (not (list-ref event 4)))
    (set! prefix-pending? #f) (set! universal-argument #f)
    (let* ([x (- (caddr event) 1)] [y (- (cadddr event) 1)]
           [rectangle (find (lambda (rectangle) (and (<= (cadr rectangle) x) (< x (+ (cadr rectangle) (list-ref rectangle 3)))
                                                    (<= (caddr rectangle) y) (< y (+ (caddr rectangle) (list-ref rectangle 4))))) (window-rectangles))])
      (when rectangle
        (let* ([window (car rectangle)] [view (hashtable-ref window-screen-rows window #f)]
               [screen-row (- y (caddr rectangle))])
          (select-window! window)
          (when (top-level-bound? 'record-ui-inspection!)
            (record-ui-inspection! window (if (= screen-row (- (list-ref rectangle 4) 1)) 'mode-line 'buffer)))
          (when (and view (>= screen-row 0) (< screen-row (vector-length (vector-ref view 0))))
            (let* ([visible (vector-ref (vector-ref view 0) screen-row)] [row (vector-ref visible 0)]
                   [entry (vector-ref (vector-ref view 2) row)]
                   [column (+ (vector-ref visible 2) (max 0 (- x (cadr rectangle) (vector-ref view 1))))]
                   [position (let loop ([clusters (line-entry-clusters entry)])
                               (if (null? clusters) (string-length (vector-ref entry 0))
                                   (let ([cluster (car clusters)])
                                     (if (< column (+ (vector-ref cluster 4) (vector-ref cluster 3)))
                                         (vector-ref cluster 0) (loop (cdr clusters))))))])
              (move! (+ (vector-ref entry 1) position))
              (when (top-level-bound? 'record-ui-inspection!)
                (record-ui-inspection! window (if (< (- x (cadr rectangle)) (vector-ref view 1)) 'gutter 'source)))
              (when (and (top-level-bound? 'buffer-derived-mode?)
                         (exists buffer-derived-mode? '(compilation grep directory completion inspection live-tests project-replace git-status git-diff recovery-dashboard extensions problems live-change theme-browser buffer-diff live-versions rename)))
                (handle-key! #\return)))))))))
