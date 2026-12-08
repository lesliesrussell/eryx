;; Selected live changes become readable Scheme in one managed init section.
(define-state staged-customizations '()) ; (id expression selected? title)
(define-state saved-customization-values (make-hashtable equal-hash equal?))
(define-state binding-persistence-sources (make-eq-hashtable))
(define-state saved-customizations '())  ; (id . expression)
(define-state customization-rows (make-weak-eq-hashtable))
(define customization-start ";; BEGIN ERYX CUSTOMIZATIONS")
(define customization-end ";; END ERYX CUSTOMIZATIONS")
(define customizable-options '(line-number-mode gutter-enabled? wrap-lines? tab-width editor-accent evaluation-fuel))
(define (quoted datum) (list 'quote datum))
(define (parse-key-token text)
  (let ([upper (string-upcase text)])
    (cond [(string=? upper "SPC") #\space] [(member upper '("RET" "ENTER")) #\return]
          [(string=? upper "TAB") #\tab] [(member upper '("BACKTAB" "SHIFT-TAB" "S-TAB")) 'backtab] [(string=? upper "DEL") #\delete] [(string=? upper "ESC") 'escape]
          [(member upper '("LEFT" "RIGHT" "UP" "DOWN" "HOME" "END" "DELETE")) (string->symbol (string-downcase text))]
          [(or (string-prefix? "C-M-" text) (string-prefix? "M-C-" text))
           (let ([part (substring text 4 (string-length text))])
             (cond [(string-ci=? part "SPC") 'control-meta-space]
                   [(= (string-length part) 1) (string->symbol (string-append "control-meta-" (string-downcase part)))]
                   [else (error 'key "Invalid Control-Meta key" text)]))]
          [(string-prefix? "C-" text)
           (let ([part (substring text 2 (string-length text))])
             (cond [(member (string-upcase part) '("SPC" "@")) #\nul]
                   [(= (string-length part) 1)
                    (let ([n (char->integer (char-upcase (string-ref part 0)))])
                      (unless (<= 64 n 95) (error 'key "Invalid Control key" text)) (integer->char (- n 64)))]
                   [else (error 'key "Invalid Control key" text)]))]
          [(string-prefix? "M-" text)
           (let ([part (substring text 2 (string-length text))])
             (cond [(string-ci=? part "SPC") 'meta-space] [(string-ci=? part "RET") 'meta-return] [(string=? part "<") 'meta-less] [(string=? part ">") 'meta-greater]
                   [(string=? part ".") 'meta-dot] [(string=? part ",") 'meta-comma]
                   [(string=? part "(") 'meta-left-paren] [(string=? part "_") 'meta-redo]
                   [(string=? part "-") 'meta-minus] [(string-ci=? part "DEL") 'meta-backspace]
                   [(= (string-length part) 1) (string->symbol (string-append "meta-" part))]
                   [else (error 'key "Invalid Meta key" text)]))]
          [(= (string-length text) 1) (string-ref text 0)] [else (error 'key "Unknown key notation" text)])))
(define (parse-key-sequence text)
  (let ([sequence (map parse-key-token (filter (lambda (part) (not (string=? part ""))) (split-at-character text #\space)))])
    (unless (key-sequence? sequence) (error 'key "Enter 1–12 keys; C-g remains cancellation")) sequence))
(define (stage-customization! id expression title)
  (unless (and (configuration-datum? id) (configuration-datum? expression)) (error 'customize "Customization must have readable Scheme source"))
  (set! staged-customizations (append (remp (lambda (entry) (equal? id (car entry))) staged-customizations)
                                     (list (list id expression #t title))))
  (message! "Applied live; M-x review-customizations selects changes; save-customizations writes init."))
(define (stage-key-binding! scope sequence command . context)
  (unless (assoc command commands) (error 'key "Unknown command" command))
  (unless (key-sequence? sequence) (error 'key "Invalid key sequence" sequence))
  (let* ([document (if (pair? context) (car context) active-document)]
         [expression (cond [(eq? scope 'global) (bind-global-key-sequence! sequence command)
                              (list 'bind-global-key-sequence! (quoted sequence) command)]
                           [(and (pair? scope) (eq? (car scope) 'mode))
                            (bind-mode-key! (cadr scope) sequence command)
                            (list 'bind-mode-key! (quoted (cadr scope)) (quoted sequence) command)]
                           [(and (pair? scope) (eq? (car scope) 'buffer))
                            (bind-buffer-key! sequence command document)
                            (list 'configure-buffer-key! (quoted (cadr scope)) (quoted sequence) command)]
                           [else (error 'key "Choose global, mode, or buffer scope")])])
    (stage-customization! (list 'key scope sequence) expression
      (format "~a: ~a → ~a" scope (key-sequence-label sequence) command))))
(define (valid-global-option? name value)
  (and (memq name customizable-options)
    (case name [(evaluation-fuel) (and (integer? value) (> value 0))] [(editor-accent) (string? value)]
      [else (valid-local-value? name value)])))
(define (stage-option! name value scope . context)
  (let* ([document (if (pair? context) (car context) active-document)]
         [expression
          (cond [(eq? scope 'global)
                 (unless (valid-global-option? name value) (error 'customize "Invalid global option" name value))
                 (set-top-level-value! name value) (hashtable-clear! display-analyses) (list 'set! name (quoted value))]
                [(and (pair? scope) (eq? (car scope) 'mode)) (set-mode-default! (cadr scope) name value)
                 (list 'set-mode-default! (quoted (cadr scope)) (quoted name) (quoted value))]
                [(and (pair? scope) (eq? (car scope) 'buffer)) (set-buffer-local! name value document)
                 (list 'configure-buffer-option! (quoted (cadr scope)) (quoted name) (quoted value))]
                [else (error 'customize "Invalid option scope")])])
    (stage-customization! (list 'option scope name) expression (format "~a: ~a = ~s" scope name value))))
(define (source-top-level-forms text path . at)
  (let ([parsed (read-source text #f 0 path text)])
    (let* ([position (and (pair? at) (car at))]
           [contains? (lambda (node) (and position (annotation? node)
             (<= (source-object-bfp (annotation-source node)) position)
             (< position (source-object-efp (annotation-source node)))))]
           [root (and position (find contains? (vector-ref parsed 1)))]
           [nodes (let flatten ([forms (if root (list root) (vector-ref parsed 1))])
                    (apply append (map (lambda (form)
                      (let ([datum (annotation-datum form)])
                        (if (and (pair? datum) (eq? (car datum) 'begin)) (flatten (cdr (node-expression form))) (list form)))) forms)))])
      (map annotation-datum (append (filter contains? nodes) (reverse (remp contains? nodes)))))))
(define (persist-binding! name)
  (let* ([name (if (symbol? name) name (string->symbol name))] [entry (assq name definition-locations)]
         [value (and (top-level-bound? name) (top-level-value name))]
         [tracked (hashtable-ref binding-persistence-sources name #f)]
         [form (or (and (equal? (hashtable-ref saved-customization-values (list 'binding name) #f) (cons 'value value))
                         (assoc (list 'binding name) saved-customizations)
                         (cdr (assoc (list 'binding name) saved-customizations)))
                   (and entry (cadr entry)
                 (find (lambda (datum) (and (pair? datum) (memq (car datum) '(define define-state define-syntax set!))
                                            (memq name (defined-names datum))))
                   (source-top-level-forms (location-text (cadr entry)) (location-path (cadr entry)) (location-start (cadr entry))))))])
    (when (and tracked (not (eq? value (car tracked))) (not (configuration-datum? value))
               (not (equal? (hashtable-ref saved-customization-values (list 'binding name) #f) (cons 'value value))))
      (error 'persist "Binding changed without a top-level definition; evaluate a restartable definition first" name))
    (unless (or form (and (top-level-bound? name) (configuration-datum? value)))
      (error 'persist "No restartable top-level source; evaluate a top-level definition first" name))
    (stage-customization! (list 'binding name) (if (and (top-level-bound? name) (configuration-datum? value)) (list 'define name (quoted value)) form) (format "Binding ~a" name))))
(define (persist-command! name)
  (let* ([entry (assoc name commands)] [location (and entry (procedure-source-location (caddr entry)))]
         [form (or (and entry (equal? (hashtable-ref saved-customization-values (list 'command name) #f) (cons 'value (caddr entry)))
                         (assoc (list 'command name) saved-customizations) (cdr (assoc (list 'command name) saved-customizations)))
                   (and location (find (lambda (datum)
                  (and (list? datum) (>= (length datum) 4) (eq? (car datum) 'register-command!) (equal? (cadr datum) name)))
                 (source-top-level-forms (location-text location) (location-path location) (location-start location)))))])
    (unless form (error 'persist "No top-level register-command! source; evaluate a top-level command registration first" name))
    (stage-customization! (list 'command name) form (string-append "Command " name))))
(define (persist-mode! name)
  (let* ([name (if (symbol? name) name (string->symbol name))] [mode (mode-record name)])
    (unless mode (error 'persist "Unknown mode" name))
    (stage-customization! (list 'mode name)
      (list 'define-editor-mode! (quoted name) (vector-ref mode 0) (quoted (vector-ref mode 1))
            (quoted (vector-ref mode 2)) (quoted (vector-ref mode 3))) (format "Mode ~a" name))))
(define (apply-saved-customization! id expression)
  (eval expression (interaction-environment))
  (hashtable-clear! display-analyses)
  (case (car id)
    [(binding) (when (top-level-bound? (cadr id))
      (hashtable-set! saved-customization-values id (cons 'value (top-level-value (cadr id)))))]
    [(command) (let ([entry (assoc (cadr id) commands)])
      (when entry (hashtable-set! saved-customization-values id (cons 'value (caddr entry)))))] [else (void)])
  (set! saved-customizations (append (remp (lambda (entry) (equal? id (car entry))) saved-customizations) (list (cons id expression)))))
(define (init-managed-section text)
  (let* ([start (string-find text customization-start 0)] [end (string-find text customization-end 0)])
    (when (or (and start (not end)) (and end (not start))
              (and start end (< end start))
              (and start (string-find text customization-start (+ start (string-length customization-start))))
              (and end (string-find text customization-end (+ end (string-length customization-end)))))
      (error 'customize "Malformed or duplicate managed init markers; init was preserved"))
    (if start (vector start (+ end (string-length customization-end))
                     (substring text (+ start (string-length customization-start)) end)) #f)))
(define (managed-customizations text)
  (let ([section (init-managed-section text)])
    (if (not section) '()
      (let ([port (open-input-string (vector-ref section 2))])
        (let loop ([entries '()])
          (let ([form (read port)])
            (if (eof-object? form) (reverse entries)
              (begin
                (unless (and (list? form) (= (length form) 3) (eq? (car form) 'apply-saved-customization!)
                             (list? (cadr form)) (= (length (cadr form)) 2) (eq? (caadr form) 'quote)
                             (list? (caddr form)) (= (length (caddr form)) 2) (eq? (caaddr form) 'quote)
                             (configuration-datum? (cadadr form)) (configuration-datum? (cadr (caddr form))))
                  (error 'customize "Unrecognized code in the managed init section; init was preserved"))
                (loop (cons (cons (cadadr form) (cadr (caddr form))) entries))))))))))
(define (customization-rank entry)
  (case (caar entry) [(binding) 0] [(mode) 1] [(command) 2] [(option) 3] [(key) 4] [else 5]))
(define (ordered-customizations entries)
  ;; Stable category order, with mode parents before their selected children.
  (let* ([sorted (sort (lambda (a b) (< (customization-rank a) (customization-rank b))) entries)] [done '()] [result '()])
    (define (visit entry visiting)
      (unless (member (car entry) done)
        (when (member (car entry) visiting) (error 'customize "Saved mode dependency cycle"))
        (when (eq? (caar entry) 'mode)
          (let* ([form (cdr entry)] [parent (and (list? form) (> (length form) 3) (cadr (list-ref form 3)))]
                 [dependency (and parent (assoc (list 'mode parent) sorted))])
            (when dependency (visit dependency (cons (car entry) visiting)))))
        (set! done (cons (car entry) done)) (set! result (cons entry result))))
    (for-each (lambda (entry) (visit entry '())) sorted) (reverse result)))
(define (save-customizations!)
  (let* ([selected (filter caddr staged-customizations)] [path (absolute-path init-path)]
         [document (find (lambda (document) (equal? path (document-path document))) documents)])
    (when (null? selected) (error 'customize "No selected changes; stage a binding, option, command, or mode first"))
    (when (and document (not (table-text=? (document-table document) (document-saved document))))
      (error 'customize "Save or discard the init buffer's unsaved edits first"))
    (when (file-symbolic-link? path) (error 'customize "Open the init symlink target explicitly before writing customizations"))
    (ensure-directory! (path-parent path))
    (with-file-lock! path
      (lambda ()
        (let* ([text (if (file-exists? path) (read-text-file path) "")]
               [existing (managed-customizations text)] [section (init-managed-section text)]
               [entries (ordered-customizations (append
                          (remp (lambda (entry) (assoc (car entry) selected)) existing)
                          (map (lambda (entry) (cons (car entry) (cadr entry))) selected)))]
               [block (string-append customization-start "\n"
                        (apply string-append (map (lambda (entry)
                          (format "~s\n" (list 'apply-saved-customization! (quoted (car entry)) (quoted (cdr entry))))) entries)) customization-end)]
               [candidate (if section (string-append (substring text 0 (vector-ref section 0)) block (substring text (vector-ref section 1) (string-length text)))
                              (string-append text (if (or (string=? text "") (char=? (string-ref text (- (string-length text) 1)) #\newline)) "" "\n") "\n" block "\n"))]
               [parsed (read-source candidate #f 0 path candidate)])
          (when (vector-ref parsed 2) (raise (vector-ref parsed 2)))
          (atomic-write! path candidate)
          (set! saved-customizations entries)
          (set! staged-customizations (remp (lambda (entry) (caddr entry)) staged-customizations))
          (when document
            (document-text-set! document candidate) (document-saved-set! document candidate)
            (document-disk-text-set! document candidate) (document-disk-exists-set! document #t))
          (message! (format "Saved ~a selected customizations to ~a" (length selected) path)))))))
(define (review-customizations!)
  (let* ([text (string-append "Eryx customizations — SPC toggles; v shows source; s saves selected; q dismisses\n\n"
                  (if (null? staged-customizations) "No pending changes. Use rebind-key, customize-option, persist-binding, persist-command, or persist-mode.\n"
                    (apply string-append (map (lambda (entry) (format "[~a] ~a\n" (if (caddr entry) "x" " ") (list-ref entry 3))) staged-customizations)))
                  (format "\n~a customizations already saved in init.\n" (length saved-customizations)))]
         [document (popup-text! "*Customizations*" text)]
         [window (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))])
    (hashtable-set! customization-rows document (list->vector (map car staged-customizations)))
    (document-point-set! document (+ 2 (or (string-find text "\n\n" 0) 0)))
    (when window (editor-window-point-set! window (document-point document)) (select-window! window))))
(define (customization-key! key)
  (and (not prefix-pending?) (string=? (document-name active-document) "*Customizations*")
    (case key
      [(#\s) (save-customizations!) (review-customizations!) #t]
      [(#\space #\v)
       (let* ([rows (hashtable-ref customization-rows active-document '#())] [index (- (cursor-row) 2)])
         (unless (<= 0 index (- (vector-length rows) 1)) (error 'customize "No change on this line"))
         (let* ([id (vector-ref rows index)] [entry (assoc id staged-customizations)])
           (if (eqv? key #\v) (popup-text! "*Customization Source*" (format "~s\n" (cadr entry)))
             (begin (set! staged-customizations (map (lambda (old) (if (equal? id (car old)) (list (car old) (cadr old) (not (caddr old)) (list-ref old 3)) old)) staged-customizations))
                    (review-customizations!) (move! (line-position buffer (+ index 3))))))) #t]
      [else #f])))
(define (prompt-customization-scope! callback)
  (let ([document active-document] [mode (document-mode active-document)] [key (document-configuration-key active-document)])
    (begin-prompt! "Scope (global/mode/buffer): "
      (lambda (text) (unless (memq (string->symbol text) '(global mode buffer)) (error 'customize "Choose global, mode, or buffer"))
        (callback (case (string->symbol text) [(global) 'global] [(mode) (list 'mode mode)] [else (list 'buffer key)]) document))
      '("global" "mode" "buffer") '())))
(define (rebind-key!)
  (prompt-customization-scope! (lambda (scope document)
    (begin-prompt! "Key sequence (e.g. C-c j): "
      (lambda (text) (let ([sequence (parse-key-sequence text)])
        (begin-prompt! "Assign command: " (lambda (name) (stage-key-binding! scope sequence name document)) (map car commands) '()))) #f '()))))
(define (customize-option!)
  (prompt-customization-scope! (lambda (scope document)
    (begin-prompt! "Option: " (lambda (text)
      (let ([name (string->symbol text)])
        (unless (memq name customizable-options) (error 'customize "Unknown customization option" name))
        (begin-prompt! "Value (Scheme data, e.g. relative or #t): "
          (lambda (value) (let* ([port (open-input-string value)] [datum (read port)])
            (unless (eof-object? (read port)) (error 'customize "Enter one Scheme datum"))
            (stage-option! name datum scope document))) #f '())))
      (map symbol->string customizable-options) '()))))
(define (install-customization-commands!)
  (register-command! "rebind-key" "Assign a command globally, for a mode, or for this buffer; stage it for init." rebind-key!)
  (register-command! "customize-option" "Apply a scoped option and stage its readable value for init." customize-option!)
  (register-command! "review-customizations" "Select live changes and review the Scheme that will be saved." review-customizations!)
  (register-command! "save-customizations" "Write selected changes into the managed section of init.ss." save-customizations!)
  (register-command! "persist-binding" "Stage an evaluated top-level binding's source or readable value."
    (lambda () (begin-prompt! "Persist binding: " persist-binding! (environment-names) '())))
  (register-command! "persist-command" "Stage the evaluated top-level registration of a live command."
    (lambda () (begin-prompt! "Persist command: " persist-command! (map car commands) '())))
  (register-command! "persist-mode" "Stage a mode's label, inheritance, keymap and defaults."
    (lambda () (begin-prompt! "Persist mode: " persist-mode! (map (lambda (entry) (symbol->string (car entry))) editor-modes) '()))))

(install-runtime-hook! 'customization 'record-definition!
  (lambda (base) (lambda (form)
    (base form)
    (for-each (lambda (name)
      (when (top-level-bound? name)
        (hashtable-set! binding-persistence-sources name (list (top-level-value name) (assq name definition-locations)))))
      (defined-names (annotation-datum form))))))
(define (refresh-binding-persistence-source! name)
  (when (and (top-level-bound? name) (assq name definition-locations))
    (hashtable-set! binding-persistence-sources name (list (top-level-value name) (assq name definition-locations)))))
(install-runtime-hook! 'customization 'restore-binding!
  (lambda (base) (lambda (name)
    (let ([result (base name)]) (refresh-binding-persistence-source! (if (symbol? name) name (string->symbol name))) result))))
(install-runtime-hook! 'customization 'restore-change-group!
  (lambda (base) (lambda (group kind)
    (let ([result (base group kind)])
      (for-each (lambda (change) (when (car (cadr change)) (refresh-binding-persistence-source! (car change)))) (vector-ref group 3)) result))))
