;; Native frame inspectors preserve lexical locations and variable bindings.
(define-state debugger-diagnostic #f)
(define-state debugger-selected-frame 0)
(define-state debugger-results '())
(define-state debugger-evaluation #f)
(define-state evaluation-transcripts (make-weak-eq-hashtable))
(define-state transcript-job #f)
(define (debugger-frames)
  (unless debugger-diagnostic (error 'debugger "Run debug-last-error first"))
  (vector-ref debugger-diagnostic 1))
(define (debugger-frame)
  (let ([frames (debugger-frames)])
    (unless (< debugger-selected-frame (length frames)) (error 'debugger "Frame index out of range"))
    (list-ref frames debugger-selected-frame)))
(define (debugger-inspector)
  (let ([frame (debugger-frame)])
    (unless (and (> (vector-length frame) 2) (vector-ref frame 2))
      (error 'debugger "This frame has no inspectable continuation"))
    (vector-ref frame 2)))
(define (debugger-local-inspectors)
  (let ([frame (debugger-inspector)])
    (filter-map
      (lambda (index)
        (guard (condition [else #f])
          (let* ([variable (frame 'ref index)] [type (variable 'type)]
                 [name (and (eq? type 'variable) (variable 'name))]
                 [value (if (eq? type 'variable) (variable 'ref) variable)])
            (cons (if name (symbol->string name) (format "%~a" index)) value))))
      (iota (frame 'length)))))
(define (debugger-locals)
  (map (lambda (entry) (cons (car entry) ((cdr entry) 'value))) (debugger-local-inspectors)))
(define (debugger-text)
  (let* ([frames (debugger-frames)]
         [locals (guard (condition [else (list (cons "unavailable" (condition-text condition)))]) (debugger-locals))])
    (string-append "Eryx debugger\n" (vector-ref debugger-diagnostic 0) "\n"
      (format "Selected frame ~a: ~a\n\n" debugger-selected-frame (vector-ref (debugger-frame) 0))
      "Locals:\n"
      (if (null? locals) "  No live local bindings retained in this frame.\n"
          (apply string-append (map (lambda (entry) (format "  ~a = ~a" (car entry) (object-summary (cdr entry)))) locals)))
      (apply string-append debugger-results)
      "\nn/p select frames; e evaluates; i inspects; RET/v visits source; q dismisses.\n\nStack:\n"
      (apply string-append
        (map (lambda (frame index)
               (format "~a ~a: ~a ~a\n" (if (= index debugger-selected-frame) ">" " ") index (vector-ref frame 0)
                       (if (vector-ref frame 1) (location-label (vector-ref frame 1)) "[source unavailable]"))) frames (iota (length frames)))))))
(define (refresh-debugger!)
  (let ([document (find (lambda (document) (string=? (document-name document) "*Debugger*")) documents)])
    (when document
      (let ([text (debugger-text)])
        (document-text-set! document text) (document-saved-set! document text)
        (document-point-set! document 0) (document-scroll-set! document 0)
        (when (and selected-window (eq? document (editor-window-document selected-window)))
          (editor-window-point-set! selected-window 0) (editor-window-start-set! selected-window 0))))))
(define (debug-last-error!)
  (unless (pair? diagnostics) (error 'debugger "No evaluation errors"))
  (set! debugger-diagnostic (car diagnostics))
  (let ([frames (debugger-frames)])
    (set! debugger-selected-frame
      (let loop ([rest frames] [index 0])
        (cond [(null? rest) 0] [(and (> (vector-length (car rest)) 2) (vector-ref (car rest) 1)) index]
              [else (loop (cdr rest) (+ index 1))]))))
  (set! debugger-results '())
  (let* ([document (popup-text! "*Debugger*" (debugger-text))]
         [window (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))])
    (when window (select-window! window))
    (refresh-debugger!)))
(define (select-debugger-frame! index)
  (unless (and (integer? index) (<= 0 index) (< index (length (debugger-frames))))
    (error 'debugger "Invalid frame index" index))
  (set! debugger-selected-frame index)
  (refresh-debugger!)
  (message! (format "Selected stack frame ~a" index)))
(define (debugger-visit-source!) (visit-source! (vector-ref (debugger-frame) 1)))
(define (debugger-evaluate! text)
  (when (or active-evaluation debugger-evaluation) (error 'debugger "Finish or cancel the current evaluation"))
  (let ([frame (debugger-inspector)])
    (evaluate-text! text #f 0 "<debugger frame>"
      (lambda (form) (frame 'eval (annotation-datum form))))
    (set! debugger-evaluation (list last-evaluation-job text debugger-selected-frame))))
(define (service-debugger-evaluation!)
  (when (and debugger-evaluation
             (memq (evaluation-job-state (car debugger-evaluation)) '(complete failed cancelled)))
    (let* ([job (car debugger-evaluation)] [text (cadr debugger-evaluation)]
           [output (hashtable-ref evaluation-transcripts job '())])
      (set! debugger-results (append debugger-results
        (list (format "\nEval in frame ~a: ~a\n~a\n" (caddr debugger-evaluation) text
                (apply string-append (map (lambda (line) (string-append line "\n")) output))))))
      (set! debugger-evaluation #f)
      (refresh-debugger!))))
(define (debugger-key! key)
  (and (string=? (document-name active-document) "*Debugger*")
       (case key
         [(#\n) (select-debugger-frame! (min (- (length (debugger-frames)) 1) (+ debugger-selected-frame 1))) #t]
         [(#\p) (select-debugger-frame! (max 0 (- debugger-selected-frame 1))) #t]
         [(#\return #\v) (debugger-visit-source!) #t]
         [(#\l) (refresh-debugger!) #t]
         [(#\e) (begin-prompt! "Eval in frame: " debugger-evaluate!
                    (map car (debugger-local-inspectors)) '()) #t]
         [(#\i) (begin-prompt! "Inspect local: "
                    (lambda (name)
                      (let ([entry (assoc name (debugger-local-inspectors))])
                        (unless entry (error 'debugger "Unknown local" name))
                        (set! inspector-focus (cdr entry)) (set! inspector-history '()) (describe-inspector!)))
                    (map car (debugger-local-inspectors)) '()) #t]
         [else #f])))
(define (install-debugger-hook! name build) (install-runtime-hook! 'debugger name build))
(install-debugger-hook! 'log-evaluation!
  (lambda (base)
    (lambda (text)
      (when transcript-job
        (hashtable-set! evaluation-transcripts transcript-job
          (append (hashtable-ref evaluation-transcripts transcript-job '()) (text-lines text))))
      (base text))))
(install-debugger-hook! 'pump-evaluation!
  (lambda (base)
    (lambda (job)
      (let ([prior transcript-job])
        (dynamic-wind (lambda () (set! transcript-job job))
          (lambda () (base job)) (lambda () (set! transcript-job prior)))))))
(define (install-debugger-commands!)
  (for-each (lambda (entry) (apply register-command! entry))
    (list
      (list "debug-last-error" "Select error frames and inspect their locals in *Debugger*." debug-last-error!)
      (list "debug-select-frame" "Select an error frame by index."
            (lambda () (begin-prompt! "Stack frame index: "
                         (lambda (text) (select-debugger-frame! (string->number text))) #f '())))
      (list "debug-eval-expression" "Evaluate Scheme with the selected frame's lexical bindings."
            (lambda () (begin-prompt! "Eval in frame: " debugger-evaluate! (map car (debugger-local-inspectors)) '())))
      (list "debug-show-locals" "Refresh the locals displayed in *Debugger*." refresh-debugger!)
      (list "debug-visit-source" "Visit the selected frame's source." debugger-visit-source!))))
