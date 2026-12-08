(define-state editor-inspection-context #f)
(define-state editor-inspection-target #f)
(define-state editor-inspection-links (make-weak-eq-hashtable))
(define editor-provider-files
  '((window-source-view . "gutter") (gutter-error-rows . "gutter") (wrap-starts . "gutter")
    (styled-source-line . "ui") (render-windows-frame! . "windows") (buffer-mode-name . "modes")
    (workbench-mode-status . "workbench") (make-editor-document . "model") (document-text . "model")
    (replace-range! . "core") (document-mode . "modes") (scoped-key! . "modes")
    (effective-key-bindings . "modes") (bind-buffer-key! . "modes") (bind-mode-key! . "modes")
    (complete-identifier! . "completion") (scheme-completion-candidates . "completion") (choose-completion! . "completion")))
(define (record-ui-inspection! window area)
  (set! editor-inspection-context (vector (editor-window-document window) cursor area)))
(define (editor-binding-source name)
  (let* ([entry (assq name definition-locations)]
         [current (and (top-level-bound? name) (top-level-value name))]
         [implementation (if (eq? current (hashtable-ref runtime-hook-installed name #f)) (hashtable-ref runtime-hook-bases name current) current)]
         [native (and (procedure? implementation) (procedure-source-location implementation))]
         [provider (assq name editor-provider-files)])
    (or (and entry (cadr entry)) native
        (and provider (let* ([path (string-append root "/src/" (cdr provider) ".ss")] [text (read-text-file path)]
                            [entry (assq name (source-definition-entries (read-source text #f 0 path text)))])
                        (and entry (cadr entry))))
        (let ([entry (assq name (repository-definitions))]) (and entry (cadr entry))))))
(define (binding-scope-label sequence document)
  (cond [(assoc sequence (hashtable-ref document-local-keys document '())) "buffer override"]
        [(find (lambda (name) (assoc sequence (vector-ref (mode-record name) 2))) (mode-chain (document-mode document)))
         => (lambda (name) (format "~a mode" name))]
        [(assoc sequence global-key-overrides) "global override"] [else "global keymap"]))
(define (inspect-editor-component! component . context)
  (let* ([document (if (pair? context) (car context) active-document)]
         [detail (and (> (length context) 1) (cadr context))]
         [mode (document-mode document)]
         [names (case component
                  [(gutter) '(window-source-view gutter-error-rows wrap-starts styled-source-line editor-gutter-marker register-gutter-marker!)]
                  [(mode-line) '(render-windows-frame! buffer-mode-name workbench-mode-status editor-mode-line register-mode-line-segment!)]
                  [(keymap) '(scoped-key! effective-key-bindings bind-buffer-key! bind-mode-key!)]
                  [(completion) '(complete-identifier! scheme-completion-candidates choose-completion!)]
                  [(binding) (list (if (symbol? detail) detail (string->symbol detail)))]
                  [(command key) '()]
                  [else '(make-editor-document document-text replace-range! document-mode)])]
         [command (and (memq component '(command key))
                   (let ([name (if (eq? component 'key)
                               (let ([entry (assoc detail (effective-key-bindings document))]) (and entry (cdr entry))) detail)])
                     (and name (assoc name commands))))]
         [header (string-append (format "Eryx editor inspector — ~a\nBuffer: ~a\nMode: ~a (~a)\nInheritance: ~s\n"
                   component (document-name document) (buffer-mode-name document) mode (mode-chain mode))
                   (format "Point: ~a / ~a; read-only: ~a\nLocal settings: ~s\n"
                     (document-point document) (document-length document) (buffer-read-only? document)
                     (hashtable-ref document-local-values document '()))
                   (if (eq? component 'key) (format "Key: ~a\nBinding scope: ~a\n" (key-sequence-label detail) (binding-scope-label detail document)) "")
                   (if command (format "Command: ~a\n~a\n" (car command) (cadr command)) "")
                   (if (and (memq component '(key command)) (not command)) "No active command binding.\n" "")
                   "\nRET visits source; i inspects the live value; g refreshes; q dismisses.\n\n")]
         [links '()] [rows '()] [line (- (length (text-lines header)) 1)])
    (for-each (lambda (name)
      (let ([location (editor-binding-source name)])
        (set! links (cons (cons line (vector 'binding name location)) links))
        (set! rows (cons (format "~a — ~a\n" name (if location (location-label location) "source unavailable")) rows))
        (set! line (+ line 1)))) names)
    (when command
      (let ([location (procedure-source-location (caddr command))])
        (set! links (cons (cons line (vector 'command (car command) location)) links))
        (set! rows (cons (format "~a — ~a\n" (car command) (if location (location-label location) "source unavailable")) rows))))
    (let* ([inspector (popup-text! "*Editor Inspector*" (string-append header (apply string-append (reverse rows))))]
           [window (find (lambda (window) (eq? inspector (editor-window-document window))) (window-leaves window-root))])
      (hashtable-set! editor-inspection-links inspector (reverse links))
      (set! editor-inspection-target (list component document detail))
      (document-point-set! inspector (string-length header))
      (when window (editor-window-point-set! window (document-point inspector)) (select-window! window)))))
(define (inspect-editor-at-point!)
  (cond [(and editor-inspection-context (eq? active-document (vector-ref editor-inspection-context 0))
              (= cursor (vector-ref editor-inspection-context 1))
              (memq (vector-ref editor-inspection-context 2) '(gutter mode-line)))
         (inspect-editor-component! (vector-ref editor-inspection-context 2))]
        [else (let ([name (and (mode-derived? (document-mode active-document) 'scheme) (identifier-at-point))])
                (if (and name (top-level-bound? (string->symbol name)))
                    (inspect-editor-component! 'binding active-document name)
                    (inspect-editor-component! 'buffer)))]))
(define (editor-inspector-key! key)
  (and (not prefix-pending?) (string=? (document-name active-document) "*Editor Inspector*")
    (case key
      [(#\g) (when editor-inspection-target (apply inspect-editor-component! editor-inspection-target)) #t]
      [(#\n #\p) (move-line! (if (eqv? key #\n) 1 -1)) #t]
      [(#\return #\i)
       (let ([entry (assv (cursor-row) (hashtable-ref editor-inspection-links active-document '()))])
         (unless entry (error 'inspect "No provider on this line"))
         (let ([link (cdr entry)])
           (if (eqv? key #\return) (visit-source! (vector-ref link 2))
             (let ([value (if (eq? (vector-ref link 0) 'command)
                            (let ([entry (assoc (vector-ref link 1) commands)]) (unless entry (error 'inspect "Command is no longer registered")) (caddr entry))
                            (let ([name (vector-ref link 1)]) (unless (top-level-bound? name) (error 'inspect "Binding has no value" name)) (top-level-value name)))])
               (set! inspector-focus (inspect/object value)) (set! inspector-history '()) (describe-inspector!)
               (popup-text! "*Help*" (string-append (object-summary value)
                 (if (procedure? value) (arity-description value) "") "\nM-x inspect-child / inspect-back navigate the selected value.\n")))))) #t]
      [else #f])))
(define (install-editor-inspection-commands!)
  (register-command! "inspect-editor-at-point" "Inspect the Scheme behind the current buffer, binding, or last clicked UI area." inspect-editor-at-point!)
  (register-command! "inspect-editor" "Choose a live UI component and discover its Scheme providers."
    (lambda () (let ([document active-document])
      (begin-prompt! "Inspect component: " (lambda (text) (inspect-editor-component! (string->symbol text) document))
        '("buffer" "gutter" "mode-line" "keymap" "completion") '()))))
  (register-command! "inspect-gutter" "Show the Scheme that renders this buffer's gutter." (lambda () (inspect-editor-component! 'gutter)))
  (register-command! "inspect-mode-line" "Show the Scheme behind this buffer's mode line." (lambda () (inspect-editor-component! 'mode-line)))
  (register-command! "inspect-key-binding" "Explain an effective key binding's scope and registered implementation."
    (lambda () (let ([document active-document])
      (begin-prompt! "Inspect key sequence: " (lambda (text) (inspect-editor-component! 'key document (parse-key-sequence text))) #f '()))))
  (set! help-keymap (cons '(#\i . "inspect-editor-at-point") (filter (lambda (entry) (not (eqv? (car entry) #\i))) help-keymap))))
