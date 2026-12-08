(define-state evaluation-lines '())
(define-state echo-message "")
(define-state messages-return-document #f)
(define-state evaluation-visible? #t)
(define-state evaluation-scroll 0)
(define (text-lines text)
  (let loop ([i 0] [start 0] [lines '()])
    (cond [(= i (string-length text)) (reverse (cons (substring text start i) lines))]
          [(char=? (string-ref text i) #\newline)
           (loop (+ i 1) (+ i 1) (cons (substring text start i) lines))]
          [else (loop (+ i 1) start lines)])))
(define (log-evaluation! text)
  (let ([lines (filter (lambda (line)
                         (and (not (string=? line ""))
                              (not (string-prefix? "; done" line))
                              (not (string-prefix? "> " line)))) (text-lines text))])
    (when (pair? lines)
      (set! echo-message (car (reverse lines)))
      (message! echo-message)))
  (set! evaluation-lines (append evaluation-lines (text-lines text)))
  (when (> (length evaluation-lines) 2000)
    (set! evaluation-lines (list-tail evaluation-lines (- (length evaluation-lines) 2000))))
  (set! evaluation-scroll 0))
(define (report-error! condition)
  (when (and (top-level-bound? 'macro-play-vector) macro-play-vector) (finish-macro-playback! #f))
  (let ([text (condition-text condition)])
    (log-evaluation! text)
    (set! evaluation-visible? #t)
    (message! text))
  #f)
(define-state evaluation-fuel 1000000)
(define-state active-evaluation #f)
(define-state last-evaluation-job #f)
(define-state inside-hook-engine? (make-parameter #f))
(define-state diagnostics '())
(define-state diagnostic-index 0)
(define-state diagnostic-frame-index 0)
(define-state diagnostic-highlight #f)
(define-record-type evaluation-job
  (nongenerative eryx-evaluation-v1)
  (fields (mutable engine) output (mutable state) (mutable location) (mutable snapshots)))
(define (capture-stack condition)
  (guard (c [else '()])
    (if (not (continuation-condition? condition)) '()
        (let loop ([frame (inspect/object (condition-continuation condition))] [n 0] [frames '()])
          (if (or (= n 40) (not (eq? (frame 'type) 'continuation))) (reverse frames)
              (let* ([source (frame 'source-object)]
                     [location (and source (source-location (if (source-object? source) source (source 'value))))]
                     [name (guard (c [else #f]) ((frame 'code) 'name))])
                (if (> (frame 'depth) 1)
                    (loop (frame 'link) (+ n 1) (cons (vector (or name "<anonymous>") location frame) frames))
                    (reverse (cons (vector (or name "<anonymous>") location frame) frames)))))))))
(define (record-diagnostic! condition fallback)
  (let* ([frames (capture-stack condition)]
         [located (find (lambda (frame) (vector-ref frame 1)) frames)]
         [syntax-source
          (and (syntax-violation? condition)
               (guard (c [else #f])
                 (let* ([object (syntax-violation-subform condition)]
                        [annotation (or (and (annotation? object) object) (syntax->annotation object))])
                   (and annotation (source-location (annotation-source annotation))))))]
         [location (or syntax-source (and located (vector-ref located 1)) fallback)]
         [message (condition-text condition)]
         [frames (if (and location (not located)) (cons (vector "evaluated form" location #f) frames) frames)])
    (set! diagnostics (cons (vector message frames location)
                           (if (> (length diagnostics) 31) (list-head diagnostics 31) diagnostics)))
    (set! diagnostic-index 0) (set! diagnostic-frame-index 0)
    (set! diagnostic-highlight location)
    (log-evaluation! (format "Error: ~a~a" message
                      (if location (string-append "\n" (location-label location)) "")))
    (for-each (lambda (frame)
                (log-evaluation! (format "  ~a~a" (vector-ref frame 0)
                   (if (vector-ref frame 1) (string-append " at " (location-label (vector-ref frame 1))) "")))) frames)))
(define (show-diagnostics!)
  (unless (pair? diagnostics) (error 'diagnostics "No evaluation errors"))
  (set! evaluation-visible? #t)
  (let* ([diagnostic (list-ref diagnostics diagnostic-index)] [frames (vector-ref diagnostic 1)])
    (log-evaluation! (vector-ref diagnostic 0))
    (do ([rest frames (cdr rest)] [n 0 (+ n 1)]) [(null? rest)]
      (log-evaluation! (format "~a: ~a ~a" n (vector-ref (car rest) 0)
                        (if (vector-ref (car rest) 1) (location-label (vector-ref (car rest) 1)) "[source unavailable]"))))))
(define (jump-diagnostic! . index)
  (unless (pair? diagnostics) (error 'diagnostics "No evaluation errors"))
  (when (pair? index) (set! diagnostic-index (modulo (car index) (length diagnostics))))
  (let ([location (vector-ref (list-ref diagnostics diagnostic-index) 2)])
    (unless location (error 'diagnostics "This error has no source location"))
    (visit-source! location)))
(define (next-diagnostic-frame!)
  (unless (pair? diagnostics) (error 'diagnostics "No evaluation errors"))
  (let* ([frames (vector-ref (list-ref diagnostics diagnostic-index) 1)] [n (length frames)])
    (let loop ([attempt 0])
      (when (= attempt n) (error 'diagnostics "No frame has available source"))
      (set! diagnostic-frame-index (modulo (+ diagnostic-frame-index 1) n))
      (let ([location (vector-ref (list-ref frames diagnostic-frame-index) 1)])
        (if location (visit-source! location) (loop (+ attempt 1)))))))
(define (pump-evaluation! job)
  (set! active-evaluation job)
  (set! evaluation-visible? #t)
  (let ([prior-status status] [prior-echo echo-message])
  (evaluation-job-state-set! job 'running)
  ((evaluation-job-engine job)
    (if (top-level-bound? 'buffer-local-value)
        (buffer-local-value 'evaluation-fuel (or (location-document (evaluation-job-location job)) active-document) evaluation-fuel)
        evaluation-fuel)
    (lambda (ticks . values)
      (evaluation-job-engine-set! job #f)
      (unless (eq? (evaluation-job-state job) 'failed) (evaluation-job-state-set! job 'complete)))
    (lambda (engine)
      (evaluation-job-engine-set! job engine)
      (evaluation-job-state-set! job 'suspended)))
  (let ([output (get-output-string (evaluation-job-output job))])
    (unless (string=? output "") (log-evaluation! output)))
  (case (evaluation-job-state job)
    [(suspended)
     (unless (and (top-level-bound? 'reload-evaluating?) reload-evaluating?)
       (log-evaluation! "; evaluation paused: resume-evaluation continues; C-g cancels")
       (message! "Evaluation paused: resume-evaluation continues; C-g cancels.")) 'suspended]
    [(failed) (set! active-evaluation #f)
     (set! echo-message (if (pair? diagnostics) (vector-ref (car diagnostics) 0) "Evaluation failed"))
     (message! echo-message) #f]
    [else (set! active-evaluation #f)
     (log-evaluation! "; done")
     (message! (cond [(not (string=? echo-message prior-echo)) echo-message]
                      [(not (string=? status prior-status)) status]
                      [else "Evaluation complete"])) #t])))
(define (cancel-evaluation!)
  (when active-evaluation
    (evaluation-job-engine-set! active-evaluation #f)
    (evaluation-job-state-set! active-evaluation 'cancelled)
    (set! active-evaluation #f)
    (log-evaluation! "; evaluation cancelled; earlier effects remain")
    (message! "Evaluation cancelled")))
(define (resume-evaluation!)
  (unless (and active-evaluation (eq? (evaluation-job-state active-evaluation) 'suspended))
    (error 'resume "No suspended evaluation"))
  (if (inside-hook-engine?)
      (begin (evaluation-job-state-set! active-evaluation 'ready) 'queued)
      (pump-evaluation! active-evaluation)))
(define (evaluate-text! text . context)
  (when active-evaluation (error 'evaluate "Resume or cancel the previous evaluation first"))
  (let* ([document (and (pair? context) (car context))]
         [offset (if (> (length context) 1) (cadr context) 0)]
         [path (if (> (length context) 2) (caddr context)
                   (if document (or (document-path document) (document-name document)) "<REPL>"))]
         [custom-evaluator (and (> (length context) 3) (list-ref context 3))]
         [snapshot (if document (document-text document) text)]
         [output (open-output-string)]
         [job (make-evaluation-job #f output 'ready
                (vector path document snapshot offset (+ offset (string-length text))) '())])
    (set! last-evaluation-job job)
    (set! diagnostic-highlight #f)
    (evaluation-job-engine-set! job
      (make-engine
        (lambda ()
          (parameterize ([inside-hook-engine? #f]
                         [current-output-port output] [current-error-port output]
                         [generate-inspector-information #t]
                         [generate-procedure-source-information #t] [optimize-level 0]
                         [debug-level 3] [enable-error-source-expression #t])
            (guard (condition [else
                    (remember-binding-changes! (evaluation-job-snapshots job))
                    (evaluation-job-state-set! job 'failed)
                    (let ([printed (get-output-string output)])
                      (unless (string=? printed "") (log-evaluation! printed)))
                    (record-diagnostic! condition (evaluation-job-location job))])
              (let* ([parsed (read-source text document offset path snapshot)]
                     [forms (vector-ref parsed 1)])
                (when (top-level-bound? 'prepare-evaluation-change!)
                  (prepare-evaluation-change! job forms custom-evaluator))
                (for-each
                  (lambda (form)
                    (when (annotation? form)
                      (evaluation-job-location-set! job (source-location (annotation-source form))))
                    (evaluation-job-snapshots-set! job (if custom-evaluator '() (capture-bindings form)))
                    (let ([values (call-with-values (lambda () (if custom-evaluator (custom-evaluator form) (eval form (interaction-environment)))) list)])
                      (remember-binding-changes! (evaluation-job-snapshots job))
                      (evaluation-job-snapshots-set! job '())
                      (unless custom-evaluator (record-definition! form))
                      (for-each (lambda (value) (unless (eq? value (void)) (pretty-print value output))) values)))
                  forms)
                (when (vector-ref parsed 2)
                  (evaluation-job-location-set! job
                    (vector path document snapshot (vector-ref parsed 3) (+ offset (string-length text))))
                  (raise (vector-ref parsed 2)))))))))
    ;; Chez engines cannot nest. UI commands queue work for the outer event
    ;; loop, which runs it after the command's own engine has returned.
    (if (inside-hook-engine?)
        (begin (set! active-evaluation job) 'queued)
        (pump-evaluation! job))))
(define-state init-path
  (or (getenv "ERYX_INIT")
      (string-append (or (getenv "XDG_CONFIG_HOME")
                         (string-append (or (getenv "HOME") ".") "/.config"))
                     "/eryx/init.ss")))
(define (reload-init!)
  (if (file-exists? init-path)
      (begin (log-evaluation! (string-append "; Loading " init-path))
             (evaluate-text! (read-text-file init-path) #f 0 init-path))
      (message! (string-append "No init file: " init-path))))

(define (evaluate-buffer!) (evaluate-text! buffer active-document 0))
(define (evaluate-last-form!)
  ;; Chez's reader handles comments, strings, quoting, and nested expressions.
  ;; Select the last complete top-level datum ending at or before point.
  (guard (c [else (message! (condition-text c)) #f])
    (let ([port (open-input-string (substring buffer 0 cursor))])
      (let loop ([last #f])
        (let* ([start (port-position port)] [form (read port)])
          (if (eof-object? form)
              (if last (evaluate-text! (cdr last) active-document (car last))
                  (begin (message! "No complete form before cursor") #f))
              (loop (cons start (substring buffer start (port-position port))))))))))

(define (show-messages!)
  (unless (string=? (document-name active-document) "*Messages*")
    (set! messages-return-document active-document))
  (show-text-buffer! "*Messages*"
    (apply string-append (map (lambda (line) (string-append line "\n")) evaluation-lines)))
  (move! (string-length buffer)))
(define (toggle-messages!)
  (if (and (string=? (document-name active-document) "*Messages*")
           messages-return-document (memq messages-return-document documents))
      (activate-document! messages-return-document)
      (show-messages!)))
