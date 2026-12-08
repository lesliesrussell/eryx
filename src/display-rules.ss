;; Named display rules choose a window without imposing a permanent output pane.
(define-state display-buffer-rules '()) ; name . #(predicate action options)
(define-state window-dedications (make-weak-eq-hashtable))
(define-state window-side-slots (make-weak-eq-hashtable))
(define (window-dedicated? window) (and (hashtable-ref window-dedications window #f) #t))
(define (set-window-dedicated! window enabled?)
  (unless (and (memq window (window-leaves window-root)) (boolean? enabled?)) (error 'window "Invalid window dedication"))
  (if enabled? (hashtable-set! window-dedications window #t) (hashtable-delete! window-dedications window)))
(define (add-display-rule! name predicate action . options)
  (unless (and (symbol? name) (procedure? predicate) (memq action '(same-window other-window left right above below)))
    (error 'display "Use a named predicate and a supported display action"))
  (let ([options (if (pair? options) (car options) '())])
    (unless (list? options) (error 'display "Options must be an association list"))
    (set! display-buffer-rules (append (remp (lambda (entry) (eq? name (car entry))) display-buffer-rules)
      (list (cons name (vector predicate action options)))))))
(define (remove-display-rule! name) (set! display-buffer-rules (remp (lambda (entry) (eq? name (car entry))) display-buffer-rules)))
(define (display-rule-option entry key default)
  (let ([option (assq key (vector-ref (cdr entry) 2))]) (if option (cdr option) default)))
(define (assign-display-window! window document)
  (if (eq? window selected-window)
      (let ([dedicated? (window-dedicated? window)])
        (dynamic-wind (lambda () (hashtable-delete! window-dedications window))
          (lambda () (activate-document! document))
          (lambda () (when dedicated? (hashtable-set! window-dedications window #t)))))
      (unless (eq? document (editor-window-document window))
        (editor-window-previous-set! window (editor-window-document window))
        (editor-window-document-set! window document) (editor-window-point-set! window (document-point document))
        (editor-window-start-set! window (document-scroll document)))) window)
(define (make-side-display-window! entry document side)
  (let* ([slot (display-rule-option entry 'slot (car entry))]
         [existing (find (lambda (window) (let ([value (hashtable-ref window-side-slots window #f)]) (and value (equal? slot (car value))))) (window-leaves window-root))])
    (if existing (assign-display-window! existing document)
      (let* ([ratio (display-rule-option entry 'size 1/3)]
             [axis (if (memq side '(left right)) 'right 'below)]
             [first? (memq side '(left above))]
             [window (make-editor-window document (document-point document) 0 active-document)]
             [candidate (list axis (if first? ratio (- 1 ratio)) (if first? window window-root) (if first? window-root window))]
             [old window-root])
        (unless (and (real? ratio) (exact? ratio) (< 0 ratio 1)) (error 'display "Side window size must be an exact fraction between zero and one"))
        (dynamic-wind (lambda () (set! window-root candidate))
          (lambda () (when (exists (lambda (rectangle) (or (< (list-ref rectangle 3) 11) (< (list-ref rectangle 4) 3))) (window-rectangles))
            (error 'display "Terminal is too small for this side window")))
          (lambda () (set! window-root old)))
        (record-window-configuration!) (set! window-root candidate)
        (hashtable-set! window-side-slots window (cons slot side)) window))))
(define (display-buffer-by-rule! document)
  (ensure-windows!)
  (let ([entry (find (lambda (entry) (invoke-editor-provider 'display-buffer-rules entry
    (lambda () ((vector-ref (cdr entry) 0) document)) #f)) display-buffer-rules)])
    (and entry
      (let* ([action (vector-ref (cdr entry) 1)]
             [window (case action
               [(same-window) (when (and (window-dedicated? selected-window) (not (eq? document active-document))) (error 'display "Selected window is dedicated"))
                 (assign-display-window! selected-window document)]
               [(other-window) (let ([window (or (find (lambda (window) (and (not (eq? window selected-window)) (not (window-dedicated? window)))) (window-leaves window-root))
                    (split-window! 'below))]) (assign-display-window! window document))]
               [else (make-side-display-window! entry document action)])])
        (when (display-rule-option entry 'dedicated? (not (memq action '(same-window other-window)))) (set-window-dedicated! window #t))
        (when (or (eq? window selected-window) (display-rule-option entry 'select? #f)) (select-window! window)) window))))
(define (install-display-rule-commands!)
  (register-command! "toggle-window-dedicated" "Protect this window from automatic buffer replacement."
    (lambda () (set-window-dedicated! selected-window (not (window-dedicated? selected-window)))
      (message! (if (window-dedicated? selected-window) "Window dedicated" "Window no longer dedicated"))))
  (register-command! "list-display-rules" "Inspect named automatic buffer display policies."
    (lambda () (workflow-popup! "*Display Rules*" (string-append "Eryx display rules (first matching rule wins)\n"
      (apply string-append (map (lambda (entry) (format "~s ~s ~s\n" (car entry) (vector-ref (cdr entry) 1) (vector-ref (cdr entry) 2))) display-buffer-rules))) 'special))))
(set! extension-registry-names (unique-module-symbols (append extension-registry-names '(display-buffer-rules))))
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(display-buffer-rules))))
