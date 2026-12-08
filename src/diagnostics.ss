;; Parse checks never evaluate project code. One reader engine is serviced per slice.
(define-state project-check-plan '())
(define-state project-check-engine #f)
(define-state project-check-hits '())
(define-state project-check-count 0)
(define-state project-check-total 0)
(define (project-check-running?) (or project-check-engine (pair? project-check-plan)))
(define (show-project-diagnostics!)
  (show-project-results! "*Diagnostics*"
    (format "Project parse checks: ~a/~a files, ~a errors~a" project-check-count project-check-total
      (length project-check-hits) (if (project-check-running?) " (running)" "")) project-check-hits))
(define (refresh-project-diagnostics!)
  (let ([document (find (lambda (document) (string=? (document-name document) "*Diagnostics*")) documents)])
    (when document
      (let* ([title (format "Project parse checks: ~a/~a files, ~a errors~a" project-check-count project-check-total
                       (length project-check-hits) (if (project-check-running?) " (running)" ""))]
             [text (string-append title "\n\n" (apply string-append
               (map (lambda (hit) (format "~a:~a:~a: ~a\n" (safe-text (project-display-path (location-path (vector-ref hit 0))))
                     (vector-ref hit 1) (vector-ref hit 2) (vector-ref hit 3))) project-check-hits)))])
        (document-text-set! document text) (document-saved-set! document text)
        (hashtable-set! project-results document (list->vector project-check-hits))))))
(define (check-project!)
  (cancel-project-check!)
  (let* ([directory (project-root)]
         [paths (map (lambda (path) (string-append directory "/" path)) (filter scheme-source-file? (project-files)))]
         [visiting (filter (lambda (document)
                             (and (not (document-ephemeral document))
                               (if (document-path document)
                                   (and (project-path? (document-path document) directory) (scheme-source-file? (document-path document)))
                                   (string=? (buffer-mode-name document) "Scheme")))) documents)])
    (set! project-check-plan
      (append (map (lambda (document) (cons (or (document-path document) (document-name document)) document)) visiting)
        (map (lambda (path) (cons path #f))
             (filter (lambda (path) (not (exists (lambda (document) (equal? path (document-path document))) visiting))) paths))))
    (set! project-check-total (length project-check-plan)) (set! project-check-count 0) (set! project-check-hits '())
    (show-project-diagnostics!)
    (message! "Project parse checks queued; C-g cancels")))
(define (cancel-project-check!)
  (when (project-check-running?)
    (set! project-check-plan '()) (set! project-check-engine #f)
    (refresh-project-diagnostics!)
    (message! "Project parse checks cancelled")))
(define (service-project-check!)
  (when (and (not project-check-engine) (pair? project-check-plan))
    (let* ([entry (car project-check-plan)] [path (car entry)] [document (cdr entry)])
      (set! project-check-plan (cdr project-check-plan))
      (set! project-check-engine
        (make-engine
          (lambda ()
            (let ([text ""])
              (guard (condition [else
                        (let ([hit (make-project-hit path (cons document text) 0 0)])
                          (vector-set! hit 3 (safe-text (condition-text condition))) hit)])
                (set! text (if document (document-text document) (read-text-file path)))
                (let* ([parsed (read-source text document 0 path text)] [condition (vector-ref parsed 2)])
                  (and condition
                    (let* ([point (min (string-length text) (vector-ref parsed 3))]
                           [hit (make-project-hit path (cons document text) point point)])
                      (vector-set! hit 3 (safe-text (condition-text condition))) hit))))))))))
  (when project-check-engine
    (project-check-engine 100000
      (lambda (remaining hit)
        (set! project-check-engine #f)
        (set! project-check-count (+ 1 project-check-count))
        (when hit (set! project-check-hits (append project-check-hits (list hit))))
        (refresh-project-diagnostics!)
        (unless (project-check-running?)
          (message! (format "Project parse checks complete: ~a errors; M-x show-project-diagnostics" (length project-check-hits)))))
      (lambda (engine) (set! project-check-engine engine)))))
(define (install-project-diagnostic-commands!)
  (register-command! "check-project" "Parse project Scheme files and unsaved buffers without evaluating them." check-project!)
  (register-command! "show-project-diagnostics" "Show navigable project parse errors." show-project-diagnostics!)
  (set! project-keymap (cons '(#\c . "check-project")
    (filter (lambda (entry) (not (eqv? (car entry) #\c))) project-keymap))))
