;; Editor adapter for the canonical binding model and shared edit-batch protocol.
(define-state semantic-project-operation #f)
(define-state rename-plan #f) ; project,target,new name,targets,edits,state,changes,tests
(define-state semantic-project-snapshots (make-weak-eq-hashtable))
(define (semantic-identifier text)
  (let* ([port (open-input-string text)] [name (read port)])
    (unless (and (symbol? name) (eof-object? (read port))) (error 'rename "Enter one Scheme identifier")) name))
(define (semantic-unit-target unit edits . snapshots)
  (let* ([document (binding-unit-document unit)] [path (and (or (not document) (document-path document)) (binding-unit-path unit))]
         [reviewed (and (pair? snapshots) (car snapshots))]
         [entry (and path reviewed (hashtable-ref reviewed path #f))]
         [exists? (and path (if reviewed (and entry (car entry)) (file-exists? path)))]
         [disk (and exists? (if reviewed (cdr entry) (read-text-file path)))])
    (when (and path reviewed (not entry))
      (error 'bindings "Source was outside the project snapshot; select its project first" path))
    (when (and (not document) (not (equal? disk (binding-unit-text unit)))) (error 'bindings "Disk source changed during analysis; try again" path))
    (make-edit-target document path (binding-unit-text unit) disk (and exists? #t) edits)))
(define (capture-semantic-project! project . disk)
  (let ([snapshots (map (lambda (unit) (apply semantic-unit-target unit '() disk)) (binding-project-units project))])
    (hashtable-set! semantic-project-snapshots project snapshots) project))
(define (cancel-semantic-project!) (set! semantic-project-operation #f))
(define (semantic-work-ready?) (and semantic-project-operation (not active-evaluation) (not (live-tests-running?)) (not extension-operation)))
(define (service-semantic-project!)
  (when (semantic-work-ready?)
    (guard (condition [else (set! semantic-project-operation #f) (report-error! condition)])
    (let ([operation semantic-project-operation])
      (vector-set! operation 2 (+ 1 (vector-ref operation 2)))
      ((vector-ref operation 0) 100000
        (lambda (ticks project)
          (set! semantic-project-operation #f)
          ((vector-ref operation 1) project))
        (lambda (engine)
          (if (> (vector-ref operation 2) 2000)
              (begin (set! semantic-project-operation #f) (message! "Binding analysis exceeded its budget; no edits applied"))
              (vector-set! operation 0 engine))))))))
(define (queue-semantic-project! document callback)
  (when (or active-evaluation active-live-change extension-operation (live-tests-running?)) (error 'bindings "Finish or cancel active development work first"))
  (let ([table (document-table document)])
    (queue-project-index-query! (lambda (directory cache)
      (unless (and (memq document documents) (eq? table (document-table document))) (error 'bindings "Origin buffer changed or closed during indexing"))
      (let* ([disk (current-index-disk-snapshots)]
             [paths (sort string<? (vector->list (hashtable-keys (or disk cache))))]
             [inputs (filter-map (lambda (path)
                (let ([doc (workflow-document path)])
                  (if disk
                      (let ([entry (hashtable-ref disk path #f)])
                        (and (or doc (car entry))
                             (vector path (if doc (document-text doc) (cdr entry)) doc)))
                      (vector path (vector-ref (hashtable-ref cache path #f) 1) doc)))) paths)]
             [path (or (document-path document) (document-name document))]
             [inputs (if (exists (lambda (input) (string=? path (vector-ref input 0))) inputs) inputs
                         (cons (vector path (document-text document) document) inputs))])
        (set! semantic-project-operation (vector
          (make-engine (lambda ()
            (capture-semantic-project! (link-binding-project! (map (lambda (input)
              (prepare-binding-unit (vector-ref input 1) (vector-ref input 2) (vector-ref input 0))) inputs)) disk)))
          (lambda (project)
            (unless (and (memq document documents) (eq? table (document-table document))) (error 'bindings "Origin changed during analysis; no edits applied"))
            (callback project)) 0))
        (message! "Analysing Scheme binding identities; C-g cancels"))))))
(define (semantic-local-completion-entries)
  (let* ([unit (document-bindings active-document #t)] [use (binding-unit-at unit cursor)]
         [scope (if use (binding-use-scope use)
            (let ([scopes (filter (lambda (scope) (<= (binding-scope-start scope) cursor (binding-scope-end scope))) (binding-unit-scopes unit))])
              (if (pair? scopes) (car scopes) (binding-unit-scope unit))))] [seen '()] [entries '()])
    (let loop ([scope scope])
      (when scope
        (for-each (lambda (binding)
          (let ([name (source-binding-name binding)])
            (unless (memq name seen)
              (set! seen (cons name seen))
              (unless (or (eq? (source-binding-kind binding) 'top) (eq? (source-binding-kind binding) 'syntax)
                          (and (source-binding-origin binding) (memq (source-binding-kind (source-binding-origin binding)) '(builtin builtin-syntax))))
                (set! entries (append entries (list (list (symbol->string name) (format "~s" (list 'local name)) "Resolved lexical binding" 'local))))))))
          (binding-scope-bindings scope))
        (loop (binding-scope-parent scope)))) entries))
(define (semantic-definition-location name)
  (let ([token (identifier-at-point)])
    (and token (eq? (if (symbol? name) name (string->symbol name)) (string->symbol token))
      (let* ([unit (document-bindings active-document)] [use (binding-unit-at unit cursor)] [binding (and use (binding-use-binding use))])
        (cond [(not use) 'literal]
              [(and binding (not (memq (source-binding-kind binding) '(top import))))
               (binding-unit-location unit (source-binding-node binding))]
              [(and binding (eq? (source-binding-kind binding) 'import) (source-binding-node binding))
               (binding-unit-location unit (source-binding-node binding))]
              [else #f])))))
(define (semantic-origin binding)
  (let loop ([binding binding] [seen '()])
    (if (or (not binding) (not (source-binding-origin binding)) (memq binding seen)) binding
      (loop (source-binding-origin binding) (cons binding seen)))))
(define (semantic-find-definition! name)
  (let ([location (semantic-definition-location name)])
    (cond [(vector? location) (visit-source! location) #t]
          [(eq? location 'literal) (error 'definition "Point is not a resolved code identifier")]
          [(and (identifier-at-point) (string=? (identifier-at-point) (if (symbol? name) (symbol->string name) name))
                (pair? (binding-unit-imports (document-bindings active-document))))
           (let* ([document active-document] [point cursor] [unit (document-bindings document)] [use (binding-unit-at unit point)]
                  [binding (and use (binding-use-binding use))])
             (if (or (not binding) (eq? (source-binding-kind binding) 'import))
               (begin (queue-semantic-project! document (lambda (project)
                 (let* ([unit (find (lambda (unit) (eq? document (binding-unit-document unit))) (binding-project-units project))]
                        [use (and unit (binding-unit-at unit point))] [binding (and use (semantic-origin (binding-use-binding use)))]
                        [source (and binding (binding-project-unit-for project binding))])
                   (unless (and source (source-binding-node binding)) (error 'definition "Imported declaration has no available source"))
                   (visit-source! (binding-unit-location source (source-binding-node binding)))))) #t) #f))]
          [else #f])))
(define (find-binding-references!)
  (let ([document active-document] [point cursor])
    (queue-semantic-project! document (lambda (project)
      (let* ([unit (find (lambda (unit) (eq? document (binding-unit-document unit))) (binding-project-units project))]
             [use (and unit (binding-unit-at unit point))] [binding (and use (semantic-origin (binding-use-binding use)))])
        (unless binding (error 'references "No resolved binding at point"))
        (show-project-results! "*References*" (format "Resolved references to ~s; unsupported macro bodies are omitted" (source-binding-name binding))
          (apply append (map (lambda (unit)
            (map (lambda (use) (make-project-hit (binding-unit-path unit) (cons (binding-unit-document unit) (binding-unit-text unit))
                 (node-start (binding-use-node use)) (node-end (binding-use-node use))))
              (sort (lambda (a b) (< (node-start (binding-use-node a)) (node-start (binding-use-node b))))
                (filter (lambda (use) (eq? binding (semantic-origin (binding-use-binding use)))) (binding-unit-uses unit))))) (binding-project-units project)))))))))
(define (rename-related-tests project target)
  (let* ([name (source-binding-name target)] [paths (map binding-unit-path (binding-project-units project))]
         [chosen (filter-map (lambda (entry)
           (let ([association (assoc (car entry) live-test-associations)])
             (and (or (not association)
               (exists (lambda (selector) (case (car selector)
                 [(binding) (eq? (cadr selector) name)]
                 [(module) (if (string? (cadr selector)) (member (cadr selector) paths)
                   (let ([module (assq (cadr selector) eryx-modules)]) (and module (memq name (eryx-module-definitions (cdr module))))))]
                 [(command) (let ([command (assoc (cadr selector) commands)]) (and command (location-refers? (procedure-impact-location (caddr command)) (list name))))]
                 [else #f])) (cdr association))
               (location-refers? (vector-ref (cdr entry) 2) (list name))) (car entry)))) live-tests)])
    (sort string<? (if (pair? chosen) chosen (map car live-tests)))))
(define (preview-rename-in-project! project document position new-name)
  (let* ([unit (find (lambda (unit) (eq? document (binding-unit-document unit))) (binding-project-units project))]
         [use (and unit (binding-unit-at unit position))] [target (and use (binding-use-binding use))])
    (unless target (error 'rename "No resolved declaration at point; quoted data and unresolved names cannot be renamed"))
    (when (eq? new-name (source-binding-name target)) (error 'rename "The new name is unchanged"))
    (let* ([edits (binding-project-edits project target new-name)]
           [snapshots (or (hashtable-ref semantic-project-snapshots project #f)
                          (begin (capture-semantic-project! project) (hashtable-ref semantic-project-snapshots project #f)))]
           [targets (filter-map (lambda (pair)
             (let ([unit (car pair)] [snapshot (cdr pair)])
             (let ([changes (filter (lambda (edit) (eq? unit (vector-ref edit 0))) edits)])
               (and (pair? changes) (make-edit-target (vector-ref snapshot 0) (vector-ref snapshot 1) (vector-ref snapshot 2)
                 (vector-ref snapshot 3) (vector-ref snapshot 4) (map (lambda (edit) (list (vector-ref edit 1) (vector-ref edit 2) (vector-ref edit 3))) changes))))))
             (map cons (binding-project-units project) snapshots))])
      (for-each validate-edit-target! snapshots)
      (set! rename-plan (vector project target new-name targets edits 'preview '() (rename-related-tests project target)))
      (show-rename-preview!))))
(define (show-rename-preview!)
  (unless rename-plan (error 'rename "No pending rename"))
  (let* ([target (vector-ref rename-plan 1)] [edits (vector-ref rename-plan 4)]
         [text (string-append (format "Rename ~s → ~s — ~a edits in ~a buffers (~a)\nx apply and check live image; d diff; t tests; u batch undo; RET source; q dismiss\n"
             (source-binding-name target) (vector-ref rename-plan 2) (length edits) (length (vector-ref rename-plan 3)) (vector-ref rename-plan 5))
           (apply string-append (map (lambda (edit) (let* ([unit (vector-ref edit 0)] [hit (make-project-hit (binding-unit-path unit)
                 (cons (binding-unit-document unit) (binding-unit-text unit)) (vector-ref edit 1) (vector-ref edit 2))])
             (format "~a:~a:~a  ~s → ~a\n" (safe-text (project-display-path (binding-unit-path unit))) (vector-ref hit 1) (vector-ref hit 2)
               (substring (binding-unit-text unit) (vector-ref edit 1) (vector-ref edit 2)) (vector-ref edit 3)))) edits))
           (format "\nBinding kind: ~a. Required edits form one indivisible plan.\nAssociated live-image tests: ~s\nSource is not evaluated or saved. Tests exercise the current image; evaluate explicitly to test new live bindings.\nQuoted metadata stays unchanged; review test associations and configuration separately.\n"
             (source-binding-kind target) (vector-ref rename-plan 7)))])
    (workflow-popup! "*Rename*" text 'rename (line-position text 3))))
(define (request-binding-rename! new-text)
  (let* ([document active-document] [point cursor] [name (semantic-identifier new-text)]
         [unit (document-bindings document)] [use (binding-unit-at unit point)] [target (and use (binding-use-binding use))])
    (if (and target (not (memq (source-binding-kind target) '(top import)))
             (not (exists (lambda (issue) (= (vector-ref issue 0) 0)) (binding-unit-issues unit))))
        (preview-rename-in-project! (make-binding-project (list unit) '() '() '()) document point name)
        (queue-semantic-project! document (lambda (project) (preview-rename-in-project! project document point name))))))
(define (rename-at-row)
  (unless rename-plan (error 'rename "No rename plan"))
  (let ([index (- (cursor-row) 2)] [edits (vector-ref rename-plan 4)])
    (unless (<= 0 index (- (length edits) 1)) (error 'rename "Move to an affected source row")) (list-ref edits index)))
(define (apply-binding-rename!)
  (unless (and rename-plan (eq? (vector-ref rename-plan 5) 'preview)) (error 'rename "Make a fresh rename preview"))
  (for-each validate-edit-target! (hashtable-ref semantic-project-snapshots (vector-ref rename-plan 0) '()))
  (let ([result (apply-edit-batch! (vector-ref rename-plan 3))])
    (vector-set! rename-plan 6 (vector-ref result 0)) (vector-set! rename-plan 5 'applied)
    (if (pair? (vector-ref rename-plan 7))
        (begin (run-live-tests! (vector-ref rename-plan 7))
          (show-rename-preview!)
          (message! "Rename applied to unsaved buffers; tests use the existing live image. Evaluate source explicitly for new bindings."))
        (begin (show-rename-preview!) (message! "Rename applied; source is unsaved and unevaluated. No live tests are registered.")))))
(define (undo-binding-rename!)
  (unless (and rename-plan (eq? (vector-ref rename-plan 5) 'applied)) (error 'rename "No applied rename batch"))
  (undo-edit-batch! (vector-ref rename-plan 6)) (vector-set! rename-plan 5 'undone) (message! "Undid rename batch; disk files and live bindings are unchanged"))
(define (rename-diff!)
  (let* ([edit (rename-at-row)] [unit (vector-ref edit 0)]
         [target (find (lambda (target) (and (equal? (vector-ref target 1) (and (or (not (binding-unit-document unit)) (document-path (binding-unit-document unit))) (binding-unit-path unit)))
                        (eq? (vector-ref target 0) (binding-unit-document unit)))) (vector-ref rename-plan 3))]
         [after (fold-left (lambda (text edit) (string-append (substring text 0 (car edit)) (caddr edit) (substring text (cadr edit) (string-length text))))
                  (binding-unit-text unit) (sort (lambda (a b) (> (car a) (car b))) (vector-ref target 5)))])
    (show-buffer-diff! (diff-side (string-append "Before " (binding-unit-path unit)) (binding-unit-text unit) (binding-unit-document unit) (binding-unit-path unit))
      (diff-side (string-append "Renamed " (binding-unit-path unit)) after (or (binding-unit-document unit) (workflow-document (binding-unit-path unit))) (binding-unit-path unit)))))
(define (install-semantic-commands!)
  (workflow-mode! 'rename "Rename" '(((#\x) . "apply-binding-rename") ((#\d) . "rename-diff") ((#\u) . "undo-binding-rename")
    ((#\t) . "rename-run-tests") ((#\return) . "rename-visit-source") ((#\n) . "mode-next-row") ((#\p) . "mode-previous-row")))
  (register-command! "rename-binding" "Preview a capture-checked Scheme binding rename; preserve quoted data and aliases."
    (lambda () (begin-prompt! "Rename binding to: " request-binding-rename! #f '())))
  (register-command! "apply-binding-rename" "Apply the complete reviewed rename without evaluating or saving source." apply-binding-rename!)
  (register-command! "undo-binding-rename" "Undo the rename batch after checking for later edits." undo-binding-rename!)
  (register-command! "show-rename-preview" "Return to the current binding rename plan." show-rename-preview!)
  (register-command! "rename-diff" "Compare this file's reviewed source and proposed rename." rename-diff!)
  (register-command! "rename-run-tests" "Run associated tests in the current live image; source evaluation remains explicit."
    (lambda () (unless rename-plan (error 'rename "No rename plan")) (run-live-tests! (vector-ref rename-plan 7))))
  (register-command! "rename-visit-source" "Visit the reviewed occurrence snapshot."
    (lambda () (let* ([edit (rename-at-row)] [unit (vector-ref edit 0)])
      (visit-source! (vector (binding-unit-path unit) (binding-unit-document unit) (binding-unit-text unit) (vector-ref edit 1) (vector-ref edit 2))))))
  (register-command! "find-binding-references" "Find resolved binding references across scopes and library aliases without expanding macros." find-binding-references!)
  (bind-key! 'meta-? "find-binding-references")
  (set! scheme-keymap (cons '(#\r . "rename-binding") (remp (lambda (entry) (eqv? (car entry) #\r)) scheme-keymap))))
