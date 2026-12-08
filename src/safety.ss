(define-state evaluation-change-history '())
(define-state evaluation-change-jobs (make-weak-eq-hashtable))
(define-state next-evaluation-change-id 1)
(define-state evaluation-preview #f)
(define (prepare-evaluation-change! job forms custom?)
  (unless (or custom? reload-evaluating? (module-reload-work?))
    (let ([names (unique-module-symbols (append reload-registry-names
                   (apply append (map (lambda (form) (defined-names (annotation-datum form))) forms))))])
      (hashtable-set! evaluation-change-jobs job
        (vector next-evaluation-change-id 'running
          (map (lambda (name) (cons name (binding-value-state name))) names) '() '() definition-locations))
      (set! next-evaluation-change-id (+ 1 next-evaluation-change-id)))))
(define (finish-evaluation-change! job)
  (let ([group (and job (hashtable-ref evaluation-change-jobs job #f))])
    (when (and group (memq (evaluation-job-state job) '(complete failed cancelled)))
      (vector-set! group 1 (evaluation-job-state job))
      (vector-set! group 3 (filter-map (lambda (entry)
        (let ([after (binding-value-state (car entry))])
          (and (not (same-binding-state? (cdr entry) after)) (list (car entry) (cdr entry) after)))) (vector-ref group 2)))
      (when (pair? (vector-ref group 3))
        (set! evaluation-change-history (cons group (if (> (length evaluation-change-history) 19)
                                                  (list-head evaluation-change-history 19) evaluation-change-history))))
      (hashtable-delete! evaluation-change-jobs job))))
(install-runtime-hook! 'safety 'pump-evaluation!
  (lambda (base) (lambda (job) (let ([result (base job)]) (finish-evaluation-change! job) result))))
(install-runtime-hook! 'safety 'cancel-evaluation!
  (lambda (base) (lambda () (let ([job active-evaluation]) (base) (finish-evaluation-change! job)))))
(define (show-evaluation-changes!)
  (popup-text! "*Evaluation Changes*"
    (string-append "Eryx evaluation changes\nM-x restore-evaluation-change restores a group's previous bindings.\n"
      "New bindings, syntax, shared-object mutations, and external effects remain.\n\n"
      (apply string-append (map (lambda (group)
        (string-append (format "Group ~a: ~a\n" (vector-ref group 0) (vector-ref group 1))
          (apply string-append (map (lambda (change)
            (format "  ~a\n    Before: ~a\n    After: ~a\n" (car change)
              (change-value-summary (cadr change)) (change-value-summary (caddr change)))) (vector-ref group 3))))) evaluation-change-history)))))
(define (restore-evaluation-change! id)
  (let ([group (find (lambda (group) (= id (vector-ref group 0))) evaluation-change-history)])
    (unless group (error 'evaluation-change "Unknown evaluation group" id))
    (restore-change-group! group "evaluation")))
(define (preview-evaluation! text document offset)
  (when (or active-evaluation (module-reload-work?)) (error 'preview "Finish or cancel the current evaluation"))
  (let* ([snapshot (if document (document-text document) text)]
         [path (if document (or (document-path document) (document-name document)) "<preview>")]
         [parsed (read-source text document offset path snapshot)]
         [names (module-definition-names parsed)] [states (map (lambda (name) (cons name (binding-value-state name))) names)])
    (when (vector-ref parsed 2) (raise (vector-ref parsed 2)))
    (set! evaluation-preview (vector text document offset path snapshot states))
    (let* ([preview (popup-text! "*Evaluation Preview*"
                     (string-append (format "Evaluation preview: ~a\n\n" path)
                       (if (null? states) "No direct top-level definitions or assignments found.\n"
                         (apply string-append (map (lambda (entry)
                           (format "~a  ~a\n" (if (car (cdr entry)) "REPLACE" "NEW / SYNTAX") (car entry))) states)))
                       "\ne executes this snapshot; q dismisses. C-g cancels.\n"
                       "Preview covers direct definitions/assignments; evaluated code can have other effects.\n\n" text))]
           [window (find (lambda (window) (eq? preview (editor-window-document window))) (window-leaves window-root))])
      (when window (select-window! window)))))
(define (execute-evaluation-preview!)
  (unless evaluation-preview (error 'preview "No pending evaluation preview"))
  (let* ([preview evaluation-preview] [document (vector-ref preview 1)])
    (when (and document (or (not (memq document documents))
                           (not (table-text=? (document-table document) (vector-ref preview 4)))))
      (error 'preview "Source changed; make a new evaluation preview"))
    (for-each (lambda (entry)
      (unless (same-binding-state? (cdr entry) (binding-value-state (car entry)))
        (error 'preview "A binding changed; make a new evaluation preview" (car entry)))) (vector-ref preview 5))
    (set! evaluation-preview #f)
    (quit-window!)
    (evaluate-text! (vector-ref preview 0) document (vector-ref preview 2) (vector-ref preview 3))))
(define (evaluation-preview-key! key)
  (and (string=? (document-name active-document) "*Evaluation Preview*")
       (case key [(#\e) (execute-evaluation-preview!) #t] [(#\q) (set! evaluation-preview #f) (quit-window!) #t] [else #f])))
(define (install-safety-commands!)
  (register-command! "preview-eval-buffer" "Preview direct definition replacements before evaluating this buffer."
    (lambda () (preview-evaluation! buffer active-document 0)))
  (register-command! "preview-eval-region" "Preview evaluation of the selected region."
    (lambda () (let ([span (selection-range)]) (unless span (error 'preview "Select a region first"))
                 (preview-evaluation! (substring buffer (car span) (cdr span)) active-document (car span)))))
  (register-command! "preview-eval-expression" "Preview evaluation of the expression at point."
    (lambda () (let ([span (structural-expression)])
                 (preview-evaluation! (substring buffer (car span) (cdr span)) active-document (car span)))))
  (register-command! "execute-evaluation-preview" "Evaluate the unchanged source and bindings from the pending preview." execute-evaluation-preview!)
  (register-command! "show-evaluation-changes" "Inspect ordinary evaluation changes as recoverable groups." show-evaluation-changes!)
  (register-command! "restore-evaluation-change" "Restore prior bindings from an evaluation group, checking later changes."
    (lambda () (begin-prompt! "Restore evaluation group: "
      (lambda (text) (let ([id (string->number text)])
        (unless (and id (integer? id)) (error 'restore "Enter a group number")) (restore-evaluation-change! id)))
      (map (lambda (group) (number->string (vector-ref group 0))) evaluation-change-history) '())))
  (set! scheme-keymap (cons '(#\p . "preview-eval-buffer") (filter (lambda (entry) (not (eqv? (car entry) #\p))) scheme-keymap))))
