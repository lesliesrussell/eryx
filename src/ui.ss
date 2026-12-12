;; This layer exposes replaceable UI hooks. The event loop captures its
;; defaults lexically so C-g still works after those hooks are replaced.
(define (token-color token)
  (case (vector-ref token 2)
    [(comment) (theme-style 'comment)] [(string) (theme-style 'string)]
    [(open close prefix) (theme-style 'delimiter)]
    [else
     (let ([text (vector-ref token 3)])
       (cond [(or (string->number text) (member text '("#t" "#f"))) (theme-style 'number)]
             [(member text '("define" "define-syntax" "lambda" "let" "let*" "letrec"
                             "if" "cond" "case" "begin" "set!" "quote" "import"
                             "guard" "when" "unless" "syntax-rules")) (theme-style 'keyword)]
             [else "\x1b;[0m"]))]))
(define-state previous-frame #f)
(define-state previous-cursor #f)
(define-state plain-style-cache-key (gensym "plain-styles"))
(define (base-syntax-styles)
  (let ([scheme? (member (buffer-mode-name active-document) '("Scheme" "Scheme REPL"))])
  (cached-analysis (if scheme? token-color plain-style-cache-key)
    (lambda ()
      (let ([styles (make-vector (string-length buffer) "\x1b;[0m")])
        (for-each
          (lambda (token)
            (let ([color (if scheme? (token-color token) "\x1b;[0m")])
              (do ([i (vector-ref token 0) (+ i 1)]) [(= i (vector-ref token 1))]
                (vector-set! styles i color)))) (tokens))
        styles)))))
(define (highlight-ranges)
  (filter-map (lambda (item) (and (car item) (list (caar item) (cdar item) (cdr item))))
    (list (cons (and (not (and (top-level-bound? 'rectangle-mark-active?) (rectangle-mark-active?))) (selection-range)) (theme-style 'selection))
          (cons search-highlight (theme-style 'search))
          (cons evaluation-highlight (theme-style 'selection))
          (cons (and diagnostic-highlight
                     (eq? (location-document diagnostic-highlight) active-document)
                     (string=? buffer (location-text diagnostic-highlight))
                     (cons (location-start diagnostic-highlight) (location-end diagnostic-highlight)))
                (theme-style 'error)))))
(define (style-at position styles ranges pair)
  (let ([range (find (lambda (range) (<= (car range) position (- (cadr range) 1))) ranges)])
    (cond [range (caddr range)]
          [(and pair (or (= position (car pair)) (= position (cdr pair)))) (theme-style 'match)]
          [(and (top-level-bound? 'overlay-property-at) (overlay-property-at position 'face)) => theme-style]
          [else (if (procedure? styles) (styles position) (vector-ref styles position))])))
(define (syntax-styles)
  (let ([styles (base-syntax-styles)] [ranges (highlight-ranges)] [pair (matching-delimiters)])
    (let ([result (make-vector (vector-length styles))])
      (do ([i 0 (+ i 1)]) [(= i (vector-length styles)) result]
        (vector-set! result i (style-at i styles ranges pair))))))
(define (document-layout)
  (cached-analysis document-layout
    (lambda ()
      (let loop ([lines (buffer-lines)] [offset 0] [result '()])
        (if (null? lines) (list->vector (reverse result))
            (let ([line (car lines)])
              (loop (cdr lines) (+ offset 1 (string-length line))
                    (cons (vector line offset (display-clusters line)) result))))))))
(define (styled-source-line entry horizontal styles ranges pair . rectangle)
  (let* ([out (open-output-string)] [last-style #f] [bounds (and (pair? rectangle) (car rectangle))]
         [limit (+ horizontal (viewport-width))] [total 0]
         [styles (or styles (let ([local (line-base-styles entry)])
                              (lambda (position) (vector-ref local (- position (vector-ref entry 1))))))])
    (define (emit! text style)
      (unless (equal? style last-style) (display style out) (set! last-style style))
      (display text out))
    (for-each
      (lambda (cluster)
        (let* ([start (vector-ref cluster 4)] [end (+ start (vector-ref cluster 3))]
               [left (max start horizontal)] [right (min end limit)]
               [style (if (and (> (vector-length cluster) 5) (vector-ref cluster 5)) (theme-style (vector-ref cluster 5))
                          (style-at (+ (vector-ref entry 1) (vector-ref cluster 0)) styles ranges pair))])
          (set! total (max total end))
          (when (< left right)
            (let* ([selected-left (and bounds (max left (car bounds)))]
                   [selected-right (and bounds (min right (cdr bounds)))]
                   [whole? (and (= left start) (= right end))])
              (if (and bounds (< selected-left selected-right))
                  (begin
                    (when (< left selected-left) (emit! (make-string (- selected-left left) #\space) style))
                    (emit! (if (and whole? (= selected-left start) (= selected-right end)) (vector-ref cluster 2)
                               (make-string (- selected-right selected-left) #\space)) (theme-style 'selection))
                    (when (< selected-right right) (emit! (make-string (- right selected-right) #\space) style)))
                  (emit! (if whole? (vector-ref cluster 2) (make-string (- right left) #\space)) style))))))
      (line-entry-clusters entry))
    ;; Short lines still show the rectangle's virtual columns without editing text.
    (when bounds
      (let ([left (max total horizontal (car bounds))] [right (min limit (cdr bounds))])
        (when (< left right)
          (when (> left (max total horizontal)) (emit! (make-string (- left (max total horizontal)) #\space) (theme-style 'default)))
          (emit! (make-string (- right left) #\space) (theme-style 'selection)))))
    (display "\x1b;[0m" out)
    (get-output-string out)))
(define (wrapped-output width)
  (apply append
    (map (lambda (line)
           (let loop ([clusters (display-clusters (safe-text line))]
                      [output (open-output-string)] [column 0] [parts '()])
             (cond [(null? clusters) (reverse (cons (get-output-string output) parts))]
                   [(and (> column 0) (> (+ column (vector-ref (car clusters) 3)) width))
                    (loop clusters (open-output-string) 0 (cons (get-output-string output) parts))]
                   [else
                    (display (vector-ref (car clusters) 2) output)
                    (loop (cdr clusters) output (+ column (vector-ref (car clusters) 3)) parts)]))) evaluation-lines)))
(define (make-frame!) (render-windows-frame!))
(define render-buffer!
  (lambda ()
    (let-values ([(frame row column) (make-frame!)])
      (let* ([full? (or (not previous-frame) (not (= (vector-length frame) (vector-length previous-frame))))]
             [changed (let loop ([i 0] [rows '()])
                        (if (= i (vector-length frame)) (reverse rows)
                            (loop (+ i 1) (if (or full? (not (string=? (vector-ref frame i) (vector-ref previous-frame i))))
                                             (cons i rows) rows))))]
             [point (list row column screen-columns)])
        (unless (and (null? changed) (equal? point previous-cursor))
          (display "\x1b;[?25l")
          (when full? (display "\x1b;[2J"))
          (for-each (lambda (i)
                      (display (format "\x1b;[~a;1H" (+ i 1)))
                      (display (vector-ref frame i)) (display "\x1b;[0m\x1b;[K")) changed)
          (display (format "\x1b;[~a;~aH\x1b;[?25h" row column))
          (flush-output-port))
        (set! previous-frame frame)
        (set! previous-cursor point)))))
(define request-quit!
  (lambda ()
    (if (and (any-dirty?) (not quit-armed?))
        (begin (set! quit-armed? #t)
               (message! "Unsaved source files. Repeat C-x C-c to exit; work is retained in recovery/session."))
        (begin
          (autosave!)
          (set! running? #f)))))
(define (handle-key! key) (eryx-handle-key! key))
(define (read-with-timeout milliseconds)
  (let loop ([remaining milliseconds])
    (cond [(char-ready?) (read-char)]
          [(<= remaining 0) #f]
          [else (sleep (make-time 'time-duration 1000000 0)) (loop (- remaining 1))])))
(define read-key
  (lambda ()
    (let ([c (read-char)])
      (if (eqv? c #\esc)
          (let ([next (read-with-timeout 40)])
            (if (memv next '(#\[ #\O))
                (let loop ([sequence ""] [count 0])
                  (let ([c (read-with-timeout 40)])
                    (cond [(or (not c) (eof-object? c) (> count 12)) 'ignored]
                          [(or (char-alphabetic? c) (char=? c #\~))
                           (let ([sequence (string-append sequence (string c))])
                             (cond [(string=? sequence "Z") 'backtab]
                                   [(string=? sequence "A") 'up] [(string=? sequence "B") 'down]
                                   [(string=? sequence "C") 'right] [(string=? sequence "D") 'left]
                                   [(member sequence '("H" "1~" "7~")) 'home]
                                   [(member sequence '("F" "4~" "8~")) 'end]
                                   [(string=? sequence "3~") 'delete]
                                   [(string=? sequence "1;2A") 'shift-up]
                                   [(string=? sequence "1;2B") 'shift-down]
                                   [(string=? sequence "1;2C") 'shift-right]
                                   [(string=? sequence "1;2D") 'shift-left]
                                   [(string=? sequence "200~") (read-bracketed-paste)]
                                   [(and (string-prefix? "<" sequence) (memv c '(#\M #\m))) (parse-mouse-key sequence)]
                                   [else 'ignored]))]
                          [else (loop (string-append sequence (string c)) (+ count 1))])))
                (case next
                  [(#\return) 'meta-return] [(#\space) 'meta-space]
                  [(#\.) 'meta-dot] [(#\,) 'meta-comma] [(#\<) 'meta-less] [(#\>) 'meta-greater]
                  [(#\_) 'meta-redo] [(#\-) 'meta-minus] [(#\delete #\backspace) 'meta-backspace]
                  [(#\nul) 'control-meta-space] [(#\() 'meta-left-paren]
                  [(#\x18) 'control-meta-x] [(#\x06) 'control-meta-f]
                  [(#\x02) 'control-meta-b] [(#\x15) 'control-meta-u]
                  [(#\x07) 'emergency-reset]
                           [else (cond [(or (not next) (eof-object? next)) 'escape]
                              [(and (char? next) (< 0 (char->integer next) 32)) (string->symbol (string-append "control-meta-" (string (integer->char (+ 96 (char->integer next))))))]
                              [(char? next) (string->symbol (string-append "meta-" (string next)))]
                              [else 'ignored])]))) c))))
(install-performance-backend!)
(install-default-commands!)
(define (read-bracketed-paste)
  (let ([output (open-output-string)] [terminator "\x1b;[201~"])
    (let loop ([pending ""])
      (let ([c (read-with-timeout 1000)])
        (cond [(or (not c) (eof-object? c)) (cons 'paste (string-append (get-output-string output) pending))]
              [else
               (let process ([pending (string-append pending (string c))])
                 (cond [(string=? pending terminator) (cons 'paste (get-output-string output))]
                       [(string-prefix? pending terminator) (loop pending)]
                       [else (display (string-ref pending 0) output)
                             (process (substring pending 1 (string-length pending)))]))])))))
(define-state restore-editor! #f)
(define-state capture-editor-defaults! #f)
(define-state hook-fuel 20000000)
(define (call-with-hook-budget thunk)
  ((make-engine (lambda () (parameterize ([inside-hook-engine? #t]) (thunk)))) hook-fuel
    (lambda (ticks . results) (apply values results))
    (lambda (engine) (error 'editor-hook "Hook exceeded its execution budget; restoring the UI"))))
(define run-editor!
  (let ([default-render render-buffer!] [default-handler handle-key!]
        [default-commands commands] [default-keymap keymap] [default-prefix prefix-keymap]
        [default-help help-keymap] [default-scheme scheme-keymap]
        [default-accent editor-accent] [reader read-key]
        [prompt-handler handle-prompt-key!] [cancel cancel-prompt!]
        [bounded call-with-hook-budget] [cancel-job cancel-evaluation!]
        [describe-condition condition-text] [log log-evaluation!])
    (define (capture-defaults!)
      (set! default-commands commands) (set! default-keymap keymap) (set! default-prefix prefix-keymap)
      (set! default-help help-keymap) (set! default-scheme scheme-keymap)
      (set! prompt-handler handle-prompt-key!) (set! cancel cancel-prompt!) (set! cancel-job cancel-evaluation!))
    (define (restore!)
      (when (top-level-bound? 'minibuffer-stack) (set! minibuffer-stack '()))
      (when (top-level-bound? 'display-buffer-rules) (set! display-buffer-rules '()) (hashtable-clear! window-dedications))
      (when (top-level-bound? 'editor-advice) (set! editor-advice '()))
      (when (top-level-bound? 'editor-overlays) (set! editor-overlays '()))
      (when (top-level-bound? 'cancel-development-workflows!) (cancel-development-workflows!))
      (when (top-level-bound? 'reset-editor-components!) (reset-editor-components!))
      (when (top-level-bound? 'reset-mode-customizations!) (reset-mode-customizations!))
      (set! render-buffer! default-render)
      (set! handle-key! default-handler)
      (set! commands default-commands)
      (set! keymap default-keymap)
      (set! prefix-keymap default-prefix)
      (set! help-keymap default-help) (set! scheme-keymap default-scheme)
      (set! universal-argument #f) (set! argument-digits? #f)
      (set! editor-accent default-accent)
      (set! evaluation-highlight #f)
      (set! previous-frame #f)
      (set! previous-cursor #f)
      (set! selection-anchor #f)
      (cancel-keyboard-macro!) (cancel-module-reload!) (cancel-project-check!)
      (cancel-job)
      (cancel #t)
      (set! quit-armed? #f)
      (set! status "Restored default UI and commands; buffers preserved. M-x reload-init to retry init."))
    (set! restore-editor! restore!)
    (set! capture-editor-defaults! capture-defaults!)
    (lambda ()
      (let ([settings (list->string
                        (filter (lambda (c) (not (char-whitespace? c)))
                          (string->list (shell-output "stty -g < /dev/tty"))))]
            [last-maintenance 0] [warned-path #f])
        (define (maintenance!)
          (guard (c [else (log (describe-condition c)) (set! status "Recovery/disk check failed; see output")])
            (terminal-size!)
            (when (top-level-bound? 'poll-project-index!) (poll-project-index!))
            (start-idle-checkpoint!)
            (if (disk-changed?)
                (unless (equal? warned-path filename)
                  (set! warned-path filename)
                  (set! status "File changed on disk. Save blocked; revert-buffer or save-as to resolve."))
                (set! warned-path #f))))
        (terminal-size!)
        (set! previous-frame #f)
        (dynamic-wind
          (lambda ()
            (unless (= 0 (system "stty raw -echo < /dev/tty")) (error 'eryx "Cannot enter raw mode"))
            (display "\x1b;[?1049h\x1b;[?2004h\x1b;[?1000h\x1b;[?1002h\x1b;[?1006h"))
          (lambda ()
            (let loop ()
              (when running?
                (guard (c [else (log (describe-condition c))]) (service-checkpoint!))
                (guard (c [else (cancel-development-workflows!) (cancel-module-reload!) (cancel-project-check!) (report-error! c)]) (service-workbench!))
                (when (and active-evaluation (eq? (evaluation-job-state active-evaluation) 'ready))
                  (guard (c [else (log (describe-condition c)) (restore!)])
                    (pump-evaluation! active-evaluation)))
                (guard (c [else (log (describe-condition c)) (restore!) (default-render)])
                  (bounded (lambda () (render-buffer!))))
                (let ([key
                       (let wait ()
                         (let ([now (time-second (current-time))])
                           (cond [(poll-terminal-size!) 'maintenance]
                                 [(char-ready?) (reader)]
                                 [(and checkpoint-job (input-port-ready? (vector-ref checkpoint-job 0))) 'maintenance]
                                 [(macro-work-ready?) (cons 'macro-event (next-macro-event!))]
                                 [(or (and (top-level-bound? 'directory-operation-ready?) (directory-operation-ready?))
                                      (and (top-level-bound? 'clipboard-work-ready?) (clipboard-work-ready?))
                                      (and (top-level-bound? 'process-work-ready?) (process-work-ready?))
                                      (and (top-level-bound? 'regexp-work-ready?) (regexp-work-ready?))
                                      (and (top-level-bound? 'lsp-work-ready?) (lsp-work-ready?))
                                      (and (top-level-bound? 'semantic-work-ready?) (semantic-work-ready?))
                                      (and (top-level-bound? 'project-index-ready?) (project-index-ready?)) (live-change-ready?) (module-reload-work?) (project-check-running?)
                                      (and (top-level-bound? 'live-tests-ready?) (live-tests-ready?))
                                      (and (top-level-bound? 'extension-work-ready?) (extension-work-ready?))) 'workbench]
                                 [(>= (- now last-maintenance) 2)
                                  (set! last-maintenance now) (maintenance!) 'maintenance]
                                 [(and (top-level-bound? 'jobs-ready?) (jobs-ready?)) 'workbench]
                                 [else (sleep (make-time 'time-duration 20000000 0)) (wait)])))])
                  (let* ([macro? (and (pair? key) (eq? (car key) 'macro-event))]
                         [event (if macro? (cdr key) key)])
                    (dynamic-wind
                      (lambda () (set! macro-dispatching? macro?))
                      (lambda ()
                        (guard (c [else (finish-macro-playback! #f) (log (describe-condition c)) (restore!)])
                          (unless (memq event '(maintenance workbench macro-finished)) (record-keyboard-event! event))
                          (cond [(memq event '(maintenance workbench macro-finished)) (void)]
                                [(eof-object? event) (autosave!) (set! running? #f)]
                                [(eqv? event #\x07) (keyboard-quit!)]
                                [(eq? event 'emergency-reset) (restore!)]
                                [prompt-label (bounded (lambda () (prompt-handler event)))]
                                [else (bounded (lambda () (handle-key! event)))])))
                      (lambda () (set! macro-dispatching? #f)))))
                (loop))))
          (lambda ()
            (when (top-level-bound? 'cancel-process-work!) (cancel-process-work!))
            (when (top-level-bound? 'language-servers) (for-each lsp-stop! language-servers))
            (if (top-level-bound? 'cancel-all-workspace-jobs!) (cancel-all-workspace-jobs!)
                (when (top-level-bound? 'cancel-project-jobs!) (cancel-project-jobs!)))
            (display "\x1b;[0m\x1b;[?25h\x1b;[?1000l\x1b;[?1002l\x1b;[?1006l\x1b;[?2004l\x1b;[?1049l")
            (flush-output-port)
            (system (string-append "stty " settings " < /dev/tty"))))))))
