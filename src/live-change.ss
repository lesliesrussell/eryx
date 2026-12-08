;; A live change owns only binding/registry replacements made during its slices.
;; Object mutation, new bindings and external effects cannot be undone by Chez.
(define-record-type live-change
  (nongenerative eryx-live-change-v1)
  (fields text document offset path snapshot states registries ownership
    (mutable tests) (mutable state) (mutable job) (mutable notes) (mutable slices)))
(define-state pending-live-change #f)
(define-state active-live-change #f)
(define-state last-live-change #f)
(define-state live-change-slice-limit 200)
(define live-change-internal? (make-parameter #f))
(define (change-source-effects forms)
  (let walk ([datum (map annotation-datum forms)])
    (cond [(not (pair? datum)) '()]
          [(memq (car datum) '(quote quasiquote syntax quasisyntax)) '()]
          [(and (memq (car datum) '(register-command! define-editor-test define-theme! set-theme-face! load-theme! define-editor-mode!
                    define-minor-mode! define-buffer-view! add-editor-hook! register-mode-line-segment! register-gutter-marker! register-message-formatter!
                    associate-live-test! bind-key! bind-mode-key! bind-global-key-sequence!))
                (pair? (cdr datum))) (list (format "~s" datum))]
          [else (append (walk (car datum)) (walk (cdr datum)))])))
(define (change-source-tests forms)
  (let walk ([datum (map annotation-datum forms)])
    (cond [(not (pair? datum)) '()]
          [(memq (car datum) '(quote quasiquote syntax quasisyntax)) '()]
          [(and (eq? (car datum) 'define-editor-test) (pair? (cdr datum)) (string? (cadr datum))) (list (cadr datum))]
          [else (append (walk (car datum)) (walk (cdr datum)))])))
(define (preview-live-change! text document offset)
  (when (or active-live-change active-evaluation extension-operation (module-reload-work?) (live-tests-running?))
    (error 'live-change "Finish or cancel active development work first"))
  (let* ([path (if document (or (document-path document) (document-name document)) "<live change>")]
         [snapshot (if document (document-text document) text)] [parsed (read-source text document offset path snapshot)])
    (when (vector-ref parsed 2) (raise (vector-ref parsed 2)))
    (let* ([names (unique-module-symbols (append '(current-theme theme-overrides)
                     (remp (lambda (name) (memq name (cons 'editor-modes extension-registry-names))) (module-definition-names parsed))))]
           [states (extension-binding-snapshots names)]
           [tests (sort string<? (delete-duplicates (append (map car live-tests) (change-source-tests (vector-ref parsed 1)))))]
           [ownership (vector #f '() #f states #f '() '() '())]
           [change (make-live-change text document offset path snapshot states (extension-registry-state) ownership
                     tests 'preview #f '() 0)])
      (set! pending-live-change change)
      (workflow-popup! "*Live Change*"
        (string-append "Eryx live change — e evaluates and tests; SPC toggles a test; q dismisses\n"
          "Existing bindings and owned registrations roll back on failure; new bindings, mutation and I/O remain.\n\n"
          (format "Source: ~a\nBindings: ~s\nCommands and registrations (statically visible):\n~a\nTests (selected):\n"
            path (module-definition-names parsed) (apply string-append (map (lambda (effect) (string-append "  " effect "\n"))
              (change-source-effects (vector-ref parsed 1)))))
          (apply string-append (map (lambda (name) (string-append "[x] " name "\n")) tests))) 'live-change))))
(define (toggle-live-change-test!)
  (unless (and pending-live-change (eq? (live-change-state pending-live-change) 'preview)) (error 'live-change "Make a fresh preview"))
  (let* ([start (line-start cursor)] [end (line-end cursor)] [line (substring buffer start end)])
    (unless (or (string-prefix? "[x] " line) (string-prefix? "[ ] " line)) (error 'live-change "Place point on a test"))
    (let* ([name (substring line 4 (string-length line))] [selected? (member name (live-change-tests pending-live-change))]
           [text (string-append (substring buffer 0 (+ start 1)) (if selected? " " "x") (substring buffer (+ start 2) (string-length buffer)))])
      (live-change-tests-set! pending-live-change (if selected? (remove name (live-change-tests pending-live-change))
                                                   (append (live-change-tests pending-live-change) (list name))))
      (document-text-set! active-document text) (document-saved-set! active-document text))))
(define (execute-live-change!)
  (let ([change pending-live-change])
    (unless (and change (eq? (live-change-state change) 'preview)) (error 'live-change "Make a fresh preview"))
    (when (or active-live-change active-evaluation extension-operation (live-tests-running?) (module-reload-work?))
      (error 'live-change "Finish or cancel active development work first"))
    (unless (pair? (live-change-tests change)) (error 'live-change "Select at least one registered or source-defined test"))
    (let ([document (live-change-document change)])
      (when (and document (or (not (memq document documents))
                             (not (table-text=? (document-table document) (live-change-snapshot change)))))
        (error 'live-change "Source changed; preview again")))
    (for-each (lambda (entry) (unless (same-binding-state? (cadr entry) (binding-value-state (car entry)))
                                (error 'live-change "Binding changed; preview again" (car entry)))) (live-change-states change))
    (unless (equal? (live-change-registries change) (extension-registry-state)) (error 'live-change "Registrations changed; preview again"))
    (set! active-live-change change) (set! pending-live-change #f) (set! last-live-change change)
    (live-change-state-set! change 'evaluating)
    (guard (condition [else (set! active-live-change #f) (live-change-state-set! change 'failed) (raise condition)])
      (parameterize ([inside-hook-engine? #t] [live-change-internal? #t])
        (call-during-reload (lambda () (evaluate-text! (live-change-text change) (live-change-document change)
          (live-change-offset change) (live-change-path change)))))
      (live-change-job-set! change last-evaluation-job))
    (message! "Live change evaluating; selected tests follow; C-g rolls back")))
(define (rollback-live-change! change reason)
  (let* ([ownership (live-change-ownership change)]
         [package (make-extension-package 'live-change "" "" '() '() #f 'enabled
                    (vector-ref ownership 6) (vector-ref ownership 7) '() '())])
    (restore-extension-contributions! package)
    (live-change-notes-set! change (cons reason (extension-package-notes package)))
    (live-change-state-set! change 'rolled-back) (set! active-live-change #f)
    (invalidate-theme!)
    (message! (string-append "Live change rolled back: " reason "; new bindings and side effects remain"))))
(define (cancel-live-change!)
  (when active-live-change
    (let ([change active-live-change])
      (when (eq? active-evaluation (live-change-job change)) (cancel-evaluation!))
      (cancel-live-tests!) (rollback-live-change! change "cancelled"))))
(define (live-change-ready?) (and active-live-change #t))
(define (service-live-change!)
  (when active-live-change
    (let ([change active-live-change])
      (case (live-change-state change)
        [(evaluating)
         (let ([job (live-change-job change)])
           (case (evaluation-job-state job)
             [(ready suspended)
              (live-change-slices-set! change (+ 1 (live-change-slices change)))
              (if (> (live-change-slices change) live-change-slice-limit) (cancel-live-change!)
                (call-during-reload (lambda () (pump-evaluation! job))))]
             [(complete)
              (guard (condition [else (rollback-live-change! change (condition-text condition))])
                (parameterize ([live-change-internal? #t]) (run-live-tests! (live-change-tests change)))
                (live-change-state-set! change 'testing))]
             [else (rollback-live-change! change (symbol->string (evaluation-job-state job)))]))]
        [(testing)
         (unless (live-tests-running?)
           (if (and (= (length live-test-results) (length (live-change-tests change)))
                    (for-all (lambda (entry) (eq? (vector-ref entry 1) 'passed)) live-test-results))
               (begin (live-change-state-set! change 'accepted) (set! active-live-change #f)
                      (message! "Live change accepted: all selected tests passed"))
               (rollback-live-change! change "selected tests failed")))]))))
(install-runtime-hook! 'live-change 'pump-evaluation!
  (lambda (base) (lambda (job)
    (if (and active-live-change (eq? job (live-change-job active-live-change)))
        (call-extension-slice! (live-change-ownership active-live-change) (lambda () (base job))) (base job)))))
(install-runtime-hook! 'live-change 'evaluate-text!
  (lambda (base) (lambda args
    (when (and active-live-change (not (live-change-internal?))) (error 'live-change "Finish or cancel the live change first"))
    (apply base args))))
(install-runtime-hook! 'live-change 'run-live-tests!
  (lambda (base) (lambda args
    (when (and active-live-change (not (live-change-internal?))) (error 'live-change "Tests are owned by the active change"))
    (apply base args))))
(for-each (lambda (name)
  (install-runtime-hook! 'live-change name
    (lambda (base) (lambda args
      (when active-live-change (error 'live-change "Finish or cancel the live change before package or module operations"))
      (apply base args))))) '(enable-extension! disable-extension! queue-module-reload!))
(install-runtime-hook! 'live-change 'cancel-development-workflows!
  (lambda (base) (lambda () (cancel-live-change!) (base))))
(define (show-live-change!)
  (unless last-live-change (error 'live-change "No live change has run"))
  (let ([change last-live-change])
    (workflow-popup! "*Live Change Report*"
      (format "Eryx live change: ~a\nSource: ~a\nSelected tests: ~s\nNotes: ~s\nOwned registrations: ~s\nBindings: ~s\n"
        (live-change-state change) (live-change-path change) (live-change-tests change) (live-change-notes change)
        (map (lambda (entry) (list (car entry) (cadr entry))) (vector-ref (live-change-ownership change) 6))
        (map car (vector-ref (live-change-ownership change) 7))) 'special)))
(define (install-live-change-commands!)
  (workflow-mode! 'live-change "Live Change" '(((#\e) . "execute-live-change") ((#\space) . "live-change-toggle-test")))
  (register-command! "preview-live-change" "Preview this buffer's bindings and registrations, then evaluate and test with rollback."
    (lambda () (preview-live-change! buffer active-document 0)))
  (register-command! "preview-live-change-region" "Preview and test the selected Scheme source."
    (lambda () (let ([span (selection-range)]) (unless span (error 'live-change "Select a region first"))
      (preview-live-change! (substring buffer (car span) (cdr span)) active-document (car span)))))
  (register-command! "execute-live-change" "Evaluate the reviewed source and run selected tests; roll back on failure." execute-live-change!)
  (register-command! "live-change-toggle-test" "Toggle this test in the pending live change." toggle-live-change-test!)
  (register-command! "show-live-change" "Inspect the latest live change's state and owned replacements." show-live-change!))
