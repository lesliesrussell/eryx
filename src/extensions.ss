(define-record-type extension-package
  (nongenerative eryx-extension-v1)
  (fields name directory description requires files documentation
          (mutable state) (mutable changes) (mutable bindings) (mutable module-names) (mutable notes)))
(define-state extension-packages '())
(define-state extension-operation #f) ; queue, completed, current
(define-state extension-buffer-rows (make-weak-eq-hashtable))
(define extension-registry-names
  '(commands keymap prefix-keymap help-keymap scheme-keymap project-keymap project-goto-keymap global-key-overrides
    binding-documentation live-tests))
(define (extension-record name)
  (let ([entry (assq (if (symbol? name) name (string->symbol name)) extension-packages)])
    (or (and entry (cdr entry)) (error 'extension "Unknown extension" name))))
(define (extension-path directory relative)
  (unless (and (string? relative) (not (path-absolute? relative))) (error 'extension "Package paths must be relative" relative))
  (let ([path (absolute-path (string-append directory "/" relative))])
    (unless (and (project-path? path directory) (file-exists? path) (not (file-directory? path)))
      (error 'extension "Missing package file or path outside package" relative)) path))
(define (register-extension! directory)
  (let* ([directory (absolute-path directory)] [data (read-state-datum (string-append directory "/.eryx-package.scm"))])
    (unless (and (list? data) (>= (length data) 3) (eq? (car data) 'eryx-package) (equal? (cadr data) 1)
      (for-all (lambda (field) (and (list? field) (= (length field) 2) (memq (car field) '(name version description requires modules tests documentation)))) (cddr data))
      (= (length (cddr data)) (length (unique-module-symbols (map car (cddr data)))))) (error 'extension "Invalid package manifest"))
    (let* ([field (lambda (name fallback) (let ([entry (assq name (cddr data))]) (if entry (cadr entry) fallback)))]
           [name (field 'name #f)] [description (field 'description "")] [requires (map extension-dependency-name (field 'requires '()))]
           [modules (field 'modules '())] [tests (field 'tests '())] [documentation (field 'documentation #f)]
           [existing (assq name extension-packages)])
      (unless (and (symbol? name) (string? description) (list? requires) (for-all symbol? requires)
                   (list? modules) (for-all string? modules) (list? tests) (for-all string? tests)
                   (or (not documentation) (string? documentation))) (error 'extension "Invalid package fields"))
      (let ([files (map (lambda (path) (extension-path directory path)) (append modules tests))]
            [documentation (and documentation (extension-path directory documentation))])
        (unless (and existing (let ([package (cdr existing)])
                  (and (equal? directory (extension-package-directory package)) (equal? description (extension-package-description package))
                       (equal? requires (extension-package-requires package)) (equal? files (extension-package-files package))
                       (equal? documentation (extension-package-documentation package)))))
          (when (and existing (or (not (eq? (extension-package-state (cdr existing)) 'disabled)) (extension-pending? name)))
            (error 'extension "Disable the package before replacing its manifest" name))
          (set! extension-packages (cons (cons name (make-extension-package name directory description requires files documentation
            'disabled '() '() '() '())) (remp (lambda (entry) (eq? (car entry) name)) extension-packages)))))
      name)))
(define (extension-order names)
  (let ([done '()] [visiting '()] [ordered '()])
    (define (visit name)
      (when (memq name visiting) (error 'extension "Package dependency cycle" name))
      (unless (memq name done)
        (let ([package (extension-record name)])
          (set! visiting (cons name visiting)) (for-each visit (extension-package-requires package))
          (set! visiting (remq name visiting)) (set! done (cons name done)) (set! ordered (cons package ordered)))))
    (for-each visit names) (reverse ordered)))
(define (extension-registry-state)
  (append (map (lambda (name) (cons name (top-level-value name))) extension-registry-names)
    (list (cons 'editor-modes (map (lambda (entry) (cons (car entry) (vector-copy (cdr entry)))) editor-modes)))))
;; A change is registry, key, previous entry/value, installed entry/value.
(define (extension-alist-changes registry before after)
  (filter-map (lambda (key)
    (let ([a (assoc key before)] [b (assoc key after)])
      (and (not (equal? a b)) (list registry key a b)))) (delete-duplicates (append (map car before) (map car after)))))
(define (extension-registry-changes before after)
  (append
    (apply append (map (lambda (name) (extension-alist-changes name (cdr (assq name before)) (cdr (assq name after)))) extension-registry-names))
    (apply append (map (lambda (name)
      (let* ([a (assq name (cdr (assq 'editor-modes before)))] [b (assq name (cdr (assq 'editor-modes after)))])
        (if (or (not a) (not b)) (if (equal? a b) '() (list (list 'editor-modes name a b)))
          (append
            (filter-map (lambda (i) (and (not (equal? (vector-ref (cdr a) i) (vector-ref (cdr b) i)))
              (list 'mode-field (list name i) (vector-ref (cdr a) i) (vector-ref (cdr b) i)))) '(0 1))
            (map (lambda (change) (list 'mode-keys (list name (cadr change)) (caddr change) (cadddr change)))
              (extension-alist-changes 'keys (vector-ref (cdr a) 2) (vector-ref (cdr b) 2)))
            (map (lambda (change) (list 'mode-defaults (list name (cadr change)) (caddr change) (cadddr change)))
              (extension-alist-changes 'defaults (vector-ref (cdr a) 3) (vector-ref (cdr b) 3)))))))
      (delete-duplicates (append (map car (cdr (assq 'editor-modes before))) (map car (cdr (assq 'editor-modes after)))))))))
(define (extension-change-current change)
  (let ([registry (car change)] [key (cadr change)])
    (case registry
      [(editor-modes) (let ([entry (assq key editor-modes)]) (and entry (cons key (vector-copy (cdr entry)))))]
      [(mode-field) (let ([mode (mode-record (car key))]) (and mode (vector-ref mode (cadr key))))]
      [(mode-keys mode-defaults) (let ([mode (mode-record (car key))])
                                 (and mode (assoc (cadr key) (vector-ref mode (if (eq? registry 'mode-keys) 2 3)))))]
      [else (assoc key (top-level-value registry))])))
(define (restore-extension-change! change)
  (let ([registry (car change)] [key (cadr change)] [previous (caddr change)])
    (case registry
      [(editor-modes) (set! editor-modes (append (if previous (list (cons key (vector-copy (cdr previous)))) '())
                                      (remp (lambda (entry) (eq? key (car entry))) editor-modes)))]
      [(mode-field) (let ([mode (mode-record (car key))]) (when mode (vector-set! mode (cadr key) previous)))]
      [(mode-keys mode-defaults)
       (let* ([mode (mode-record (car key))] [index (if (eq? registry 'mode-keys) 2 3)])
         (when mode (vector-set! mode index (append (if previous (list previous) '())
                         (remp (lambda (entry) (equal? (car entry) (cadr key))) (vector-ref mode index))))))]
      [else (set-top-level-value! registry (append (if previous (list previous) '())
                        (remp (lambda (entry) (equal? key (car entry))) (top-level-value registry))))])))
(define (extension-binding-snapshots names)
  (map (lambda (name) (list name (binding-value-state name) (assq name definition-locations))) (unique-module-symbols names)))
(define (finish-extension-bindings before)
  (map (lambda (entry) (append entry (list (binding-value-state (car entry))))) before))
(define (restore-extension-contributions! package)
  (let ([notes '()] [changes (extension-package-changes package)])
    (for-each (lambda (change)
      (if (equal? (extension-change-current change) (cadddr change)) (restore-extension-change! change)
          (set! notes (cons (format "Preserved later edit: ~a ~s" (car change) (cadr change)) notes)))) (reverse changes))
    (for-each (lambda (binding)
      (when (car (cadr binding))
        (if (same-binding-state? (binding-value-state (car binding)) (list-ref binding 3))
            (begin (set-top-level-value! (car binding) (cdr (cadr binding)))
                   (set! definition-locations (remp (lambda (entry) (eq? (car entry) (car binding))) definition-locations))
                   (when (caddr binding) (set! definition-locations (cons (caddr binding) definition-locations))))
            (set! notes (cons (format "Preserved later binding: ~a" (car binding)) notes))))) (extension-package-bindings package))
    (set! eryx-modules (remp (lambda (entry) (memq (car entry) (extension-package-module-names package))) eryx-modules))
    (extension-package-notes-set! package (reverse notes)) (hashtable-clear! display-analyses)))
(define (extension-disable-preflight! package)
  (let* ([name (extension-package-name package)]
         [dependents (filter (lambda (entry) (and (eq? (extension-package-state (cdr entry)) 'enabled)
                                               (memq name (extension-package-requires (cdr entry))))) extension-packages)]
         [removed-modes (filter-map (lambda (change) (and (eq? (car change) 'editor-modes) (not (caddr change))
              (equal? (extension-change-current change) (cadddr change)) (cadr change))) (extension-package-changes package))])
    (when (pair? dependents) (error 'extension "Disable dependent packages first" (map car dependents)))
    (for-each (lambda (entry)
      (when (and (not (memq (car entry) removed-modes)) (memq (vector-ref (cdr entry) 1) removed-modes))
        (error 'extension "A retained mode depends on this package" (car entry)))) editor-modes)
    (for-each (lambda (entry)
      (when (and (not (memq (car entry) (extension-package-module-names package)))
                 (exists (lambda (name) (memq name (extension-package-module-names package))) (eryx-module-dependencies (cdr entry))))
        (error 'extension "Another module depends on this package" (car entry)))) eryx-modules)))
(define (disable-extension! name)
  (when (or extension-operation live-test-current) (error 'extension "Finish or cancel package loading or live tests first"))
  (let ([package (extension-record name)])
    (when (eq? (extension-package-state package) 'enabled)
      (extension-disable-preflight! package) (restore-extension-contributions! package)
      (extension-package-state-set! package 'disabled)
      (message! (format "Disabled extension ~a; ~a later edits preserved" (extension-package-name package) (length (extension-package-notes package)))))))
(define (extension-pending? name)
  (and extension-operation (or (exists (lambda (item) (eq? (extension-package-name (car item)) name)) (vector-ref extension-operation 0))
    (and (vector-ref extension-operation 2) (eq? (extension-package-name (vector-ref (vector-ref extension-operation 2) 0)) name)))))
(define (enable-extension! name)
  (when (or (module-reload-work?) (live-tests-running?)) (error 'extension "Finish or cancel active development work first"))
  (let* ([packages (filter (lambda (package) (and (not (eq? (extension-package-state package) 'enabled)) (not (extension-pending? (extension-package-name package)))))
                          (extension-order (list (if (symbol? name) name (string->symbol name)))))]
         [plan (map (lambda (package)
                      (cons package (map (lambda (path)
                        (let* ([document (workflow-document path)] [text (if document (document-text document) (read-text-file path))]
                               [parsed (read-source text #f 0 path text)])
                          (when (vector-ref parsed 2) (raise (vector-ref parsed 2)))
                          (vector path text (module-definition-names parsed)))) (extension-package-files package)))) packages)])
    (if extension-operation (vector-set! extension-operation 0 (append (vector-ref extension-operation 0) plan))
        (set! extension-operation (vector plan '() #f)))
    (message! (format "Extension enable queued: ~a" (map extension-package-name packages)))))
(define (extension-work-ready?) (and extension-operation
  (or (and (vector-ref extension-operation 2) (vector-ref (vector-ref extension-operation 2) 4))
      (not active-evaluation))))
(define (merge-extension-changes old fresh)
  (fold-left (lambda (changes change)
    (let* ([previous (find (lambda (entry) (and (eq? (car entry) (car change)) (equal? (cadr entry) (cadr change)))) changes)]
           [merged (list (car change) (cadr change) (if previous (caddr previous) (caddr change)) (cadddr change))]
           [others (remp (lambda (entry) (and (eq? (car entry) (car change)) (equal? (cadr entry) (cadr change)))) changes)])
      (if (equal? (caddr merged) (cadddr merged)) others (append others (list merged))))) old fresh))
(define (merge-extension-bindings old fresh)
  (fold-left (lambda (bindings binding)
    (let* ([previous (assq (car binding) bindings)]
           [merged (list (car binding) (if previous (cadr previous) (cadr binding))
                         (if previous (caddr previous) (caddr binding)) (list-ref binding 3))]
           [others (remp (lambda (entry) (eq? (car entry) (car binding))) bindings)])
      (if (same-binding-state? (cadr merged) (list-ref merged 3)) others (append others (list merged))))) old fresh))
(define (call-extension-slice! current thunk)
  ;; Attribute effects only while package code runs, excluding user edits between slices.
  (let ([registries (extension-registry-state)]
        [bindings (extension-binding-snapshots (map car (vector-ref current 3)))])
    (dynamic-wind (lambda () (void))
      (lambda () (call-during-reload thunk))
      (lambda ()
        (vector-set! current 6 (merge-extension-changes (vector-ref current 6)
          (extension-registry-changes registries (extension-registry-state))))
        (vector-set! current 7 (merge-extension-bindings (vector-ref current 7)
          (filter (lambda (binding) (not (same-binding-state? (cadr binding) (list-ref binding 3)))) (finish-extension-bindings bindings))))))))
(define (cancel-extension-operation!)
  (when extension-operation
    (let* ([operation extension-operation] [current (vector-ref operation 2)])
      (when current
        (when (and (vector-ref current 4) (eq? active-evaluation (vector-ref current 4))) (cancel-evaluation!))
        (let ([package (vector-ref current 0)])
          (extension-package-changes-set! package (vector-ref current 6))
          (extension-package-bindings-set! package (vector-ref current 7))
          (restore-extension-contributions! package) (extension-package-state-set! package 'disabled)
          (extension-package-notes-set! package (cons
            (if (and (vector-ref current 4) (eq? (evaluation-job-state (vector-ref current 4)) 'failed))
                (if (pair? diagnostics) (vector-ref (car diagnostics) 0) "Enable failed") "Enable cancelled")
            (extension-package-notes package)))))
      (for-each (lambda (package) (restore-extension-contributions! package) (extension-package-state-set! package 'disabled)) (vector-ref operation 1))
      (set! extension-operation #f) (message! "Extension loading stopped; owned registrations restored; other effects may remain"))))
(define (complete-extension-package! current)
  (let* ([package (vector-ref current 0)] [names '()] [previous #f]
         [dependencies (filter-map (lambda (name) (let ([modules (extension-package-module-names (extension-record name))])
                          (and (pair? modules) (car (reverse modules))))) (extension-package-requires package))])
    (for-each (lambda (file index)
      (let ([name (string->symbol (format "extension/~a/~a" (extension-package-name package) index))])
        (register-module! name (vector-ref file 0) (if previous (list previous) dependencies))
        (let ([module (module-record name)]) (eryx-module-loaded-text-set! module (vector-ref file 1)) (eryx-module-definitions-set! module (vector-ref file 2)))
        (set! previous name) (set! names (append names (list name))))) (vector-ref current 5) (iota (length (vector-ref current 5))))
    (extension-package-module-names-set! package names)
    (extension-package-changes-set! package (vector-ref current 6))
    (extension-package-bindings-set! package (vector-ref current 7))
    (extension-package-state-set! package 'enabled) (extension-package-notes-set! package '())))
(define (service-extension-operation!)
  (when extension-operation
    (let ([current (vector-ref extension-operation 2)])
      (cond
        [current
         (let ([job (vector-ref current 4)])
           (cond
             [job
              (case (evaluation-job-state job)
                [(ready suspended) (call-extension-slice! current (lambda () (pump-evaluation! job)))]
                [(complete) (vector-set! current 4 #f)]
                [else (cancel-extension-operation!)])]
             [(pair? (vector-ref current 1))
              (let ([file (car (vector-ref current 1))])
                (vector-set! current 1 (cdr (vector-ref current 1)))
                (call-extension-slice! current (lambda ()
                  (evaluate-text! (vector-ref file 1) #f 0 (vector-ref file 0))))
                (vector-set! current 4 last-evaluation-job))]
             [else
              (complete-extension-package! current)
              (vector-set! extension-operation 1 (cons (vector-ref current 0) (vector-ref extension-operation 1)))
              (vector-set! extension-operation 2 #f)
              (when (null? (vector-ref extension-operation 0))
                (let ([names (map extension-package-name (reverse (vector-ref extension-operation 1)))])
                  (set! extension-operation #f) (message! (format "Extensions enabled: ~a" names))))]))]
        [(and (not active-evaluation) (pair? (vector-ref extension-operation 0)))
         (let* ([item (car (vector-ref extension-operation 0))] [package (car item)] [files (cdr item)]
                [current (vector package files (extension-registry-state)
                           (extension-binding-snapshots (apply append (map (lambda (file) (vector-ref file 2)) files))) #f files '() '())])
           (extension-package-state-set! package 'loading)
           (vector-set! extension-operation 0 (cdr (vector-ref extension-operation 0))) (vector-set! extension-operation 2 current))]
        [(and (not active-evaluation) (null? (vector-ref extension-operation 0))) (set! extension-operation #f)]))))
(install-runtime-hook! 'extensions 'queue-module-reload!
  (lambda (base) (lambda (names)
    (when (exists (lambda (name) (exists (lambda (entry) (memq name (extension-package-module-names (cdr entry)))) extension-packages)) names)
      (error 'extension "Use reload-extension so package ownership remains accurate"))
    (base names))))
(define (extensions-buffer!)
  (let* ([packages (sort (lambda (a b) (string<? (symbol->string (car a)) (symbol->string (car b)))) extension-packages)]
         [text (string-append "Eryx extension packages\ne enables; d disables; t tests; RET documentation; g refreshes; q dismisses\n"
                 (apply string-append (map (lambda (entry) (format "~a  ~a@~a — ~a\n" (extension-package-state (cdr entry)) (car entry) (extension-version (car entry)) (safe-text (extension-package-description (cdr entry))))) packages)))]
         [document (workflow-popup! "*Extensions*" text 'extensions (line-position text 3))])
    (hashtable-set! extension-buffer-rows document (list->vector (map car packages)))))
(define (extension-at-point)
  (let* ([rows (hashtable-ref extension-buffer-rows active-document '#())] [index (- (cursor-row) 2)])
    (unless (<= 0 index (- (vector-length rows) 1)) (error 'extension "No package on this line")) (vector-ref rows index)))
(define (test-extension! name)
  (let ([package (extension-record name)])
    (unless (eq? (extension-package-state package) 'enabled) (error 'extension "Enable this package first"))
    (run-live-tests! (filter-map (lambda (change) (and (eq? (car change) 'live-tests) (cadddr change) (cadr change))) (extension-package-changes package)))))
(define (install-extension-commands!)
  (workflow-mode! 'extensions "Extensions" '(((#\e) . "extension-enable-at-point") ((#\d) . "extension-disable-at-point")
    ((#\t) . "extension-test-at-point") ((#\return) . "extension-documentation") ((#\g) . "list-extensions")
    ((#\n) . "mode-next-row") ((#\p) . "mode-previous-row")))
  (register-command! "register-extension" "Read a local .eryx-package.scm manifest without executing its source."
    (lambda () (begin-prompt! "Extension directory: " (lambda (path) (register-extension! path) (extensions-buffer!)) path-completions '())))
  (register-command! "list-extensions" "List local extension states, dependencies and documentation." extensions-buffer!)
  (register-command! "enable-extension" "Enable a registered package and its dependencies in bounded evaluation slices."
    (lambda () (begin-prompt! "Enable extension: " enable-extension! (map (lambda (entry) (symbol->string (car entry))) extension-packages) '())))
  (register-command! "disable-extension" "Remove owned registrations, restore prior values and preserve later user edits."
    (lambda () (begin-prompt! "Disable extension: " disable-extension! (map (lambda (entry) (symbol->string (car entry))) extension-packages) '())))
  (register-command! "reload-extension" "Disable and re-enable a package, refreshing ownership; disable dependents first."
    (lambda () (begin-prompt! "Reload extension: " (lambda (name) (disable-extension! name) (enable-extension! name))
      (map (lambda (entry) (symbol->string (car entry))) extension-packages) '())))
  (register-command! "extension-enable-at-point" "Enable this package." (lambda () (enable-extension! (extension-at-point))))
  (register-command! "extension-disable-at-point" "Disable this package." (lambda () (disable-extension! (extension-at-point)) (extensions-buffer!)))
  (register-command! "extension-test-at-point" "Run this enabled package's registered tests." (lambda () (test-extension! (extension-at-point))))
  (register-command! "extension-documentation" "Show this package's description, paths, ownership notes and documentation."
    (lambda () (let* ([package (extension-record (extension-at-point))] [path (extension-package-documentation package)])
      (workflow-popup! "*Extension Documentation*" (string-append
        (format "~a — ~a\nState: ~a\nRequires: ~s\nDirectory: ~a\nModules: ~s\nOwnership notes: ~s\n\n"
          (extension-package-name package) (extension-package-description package) (extension-package-state package)
          (extension-package-requires package) (extension-package-directory package) (extension-package-module-names package) (extension-package-notes package))
        (if path (read-text-file path) "No documentation file declared.\n")) 'special))))
  (register-command! "persist-extension" "Stage a local package registration and enable request in init."
    (lambda () (begin-prompt! "Persist enabled extension: "
      (lambda (name) (let ([package (extension-record name)])
        (unless (eq? (extension-package-state package) 'enabled) (error 'extension "Enable the extension before persisting it"))
        (stage-customization! (list 'extension (extension-package-name package))
          (cons 'begin (append
            (map (lambda (dependency) (list 'register-extension! (extension-package-directory dependency))) (extension-order (list (extension-package-name package))))
            (list (list 'enable-extension! (quoted (extension-package-name package))))))
          (format "Extension ~a" (extension-package-name package)))))
      (map (lambda (entry) (symbol->string (car entry))) extension-packages) '()))))
(define (install-development-workflows!)
  (install-live-test-commands!) (install-project-replace-commands!) (install-git-commands!)
  (install-recovery-dashboard-commands!) (install-extension-commands!))
(define (cancel-development-workflows!)
  (when (top-level-bound? 'cancel-regexp-work!) (cancel-regexp-work!))
  (when (and (top-level-bound? 'query-replace-session) query-replace-session) (finish-query-replace!))
  (when (top-level-bound? 'lsp-cancel-requests!) (lsp-cancel-requests!))
  (when (top-level-bound? 'cancel-semantic-project!) (cancel-semantic-project!))
  (cancel-live-tests!) (cancel-extension-operation!))
