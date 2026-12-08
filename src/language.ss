;; Reader annotations retain source locations through compilation and errors.
(define-state source-registry (make-weak-eq-hashtable))
(define-state definition-locations '())
(define-state binding-history '())
(define-state jump-history '())
(define-state jump-forward-history '())
(define-state navigation-markers (make-weak-eq-hashtable))
(define-state inspector-focus #f)
(define-state inspector-history '())
(define-state repository-definition-cache #f)
(define (location-path location) (vector-ref location 0))
(define (location-document location) (vector-ref location 1))
(define (location-text location) (vector-ref location 2))
(define (location-start location) (vector-ref location 3))
(define (location-end location) (vector-ref location 4))
(define (source-location source . allow-disk)
  (let* ([sfd (source-object-sfd source)] [entry (hashtable-ref source-registry sfd #f)])
    (or (and entry (vector (vector-ref entry 0) (vector-ref entry 1) (vector-ref entry 2)
                           (source-object-bfp source) (source-object-efp source)))
        (and (pair? allow-disk) (car allow-disk)
             (guard (c [else #f])
               (let* ([path (source-file-descriptor-path sfd)]
                      [text (read-text-file path)]
                      [current (make-source-file-descriptor path (open-bytevector-input-port (string->utf8 text)))])
                 (and (equal? (source-file-descriptor-checksum current) (source-file-descriptor-checksum sfd))
                      (vector (absolute-path path) #f text (source-object-bfp source) (source-object-efp source)))))))))
(define (procedure-source-location procedure)
  (guard (c [else #f])
    (let ([source (((inspect/object procedure) 'code) 'source-object)])
      (and source (source-location (if (source-object? source) source (source 'value)) #t)))))
(define (find-command-definition! name)
  (let ([entry (assoc name commands)])
    (unless entry (error 'command-source "Unknown command" name))
    (visit-source! (procedure-source-location (caddr entry)))))
(define (read-source text document offset path snapshot)
  (let* ([sfd (make-source-file-descriptor path (open-bytevector-input-port (string->utf8 snapshot)))]
         [port (open-input-string text)])
    (hashtable-set! source-registry sfd (vector path document snapshot))
    (let loop ([position offset] [forms '()])
      (guard (c [else (vector sfd (reverse forms) c position)])
        (let-values ([(form end) (get-datum/annotations port sfd position)])
          (if (eof-object? form) (vector sfd (reverse forms) #f end)
              (loop end (cons form forms))))))))
(define (document-source document)
  (if (eq? document active-document)
      (cached-analysis read-source
        (lambda () (read-source buffer document 0 (or filename (document-name document)) buffer)))
      (let ([entry (assq read-source (document-cache document))])
        (if entry (cdr entry)
            (let ([parsed (read-source (document-text document) document 0
                            (or (document-path document) (document-name document)) (document-text document))])
              (document-cache-set! document (cons (cons read-source parsed) (document-cache document)))
              parsed)))))
(define (annotation-datum form) (if (annotation? form) (annotation-stripped form) form))
(define (defined-names datum)
  (cond [(not (pair? datum)) '()]
        [(and (memq (car datum) '(define define-syntax define-state set!)) (pair? (cdr datum)))
         (let ([name (cadr datum)]) (cond [(symbol? name) (list name)]
                                           [(and (pair? name) (symbol? (car name))) (list (car name))]
                                           [else '()]))]
        [(eq? (car datum) 'begin) (apply append (map defined-names (cdr datum)))]
        [else '()]))
(define (definition-signature datum name)
  (guard (c [else name])
  (cond [(and (pair? datum) (eq? (car datum) 'define) (pair? (cadr datum))) (cadr datum)]
        [(and (pair? datum) (memq (car datum) '(define set!)) (>= (length datum) 3)
              (pair? (caddr datum)) (eq? (caaddr datum) 'lambda))
         (cons name (cadr (caddr datum)))]
        [else name])))
(define (source-definition-entries parsed)
  (apply append
    (map (lambda (form)
           (let ([datum (annotation-datum form)])
             (map (lambda (name)
                    (list name (and (annotation? form) (source-location (annotation-source form)))
                          (definition-signature datum name)))
                  (if (and (pair? datum) (memq (car datum) '(define define-state define-syntax)))
                      (defined-names datum) '())))) (vector-ref parsed 1))))
(define (all-definition-entries)
  (append
    definition-locations
    (apply append (map (lambda (document) (source-definition-entries (document-source document))) documents))
    (repository-definitions)))
(define (repository-definitions)
  (let* ([paths (map (lambda (name) (absolute-path (string-append root "/src/" name)))
                 (filter (lambda (name) (and (> (string-length name) 3)
                                            (string=? (substring name (- (string-length name) 3) (string-length name)) ".ss")))
                         (sort string<? (directory-list (string-append root "/src")))))]
         [key (map (lambda (path) (let ([mtime (file-modification-time path)])
                                   (list path (time-second mtime) (time-nanosecond mtime)))) paths)])
    (unless (and repository-definition-cache (equal? key (car repository-definition-cache)))
      (set! repository-definition-cache
        (cons key (apply append
                    (map (lambda (path)
                           (let ([text (read-text-file path)])
                             (source-definition-entries (read-source text #f 0 path text)))) paths)))))
    (cdr repository-definition-cache)))
(define (record-definition! form)
  (when (annotation? form)
    (let ([datum (annotation-datum form)] [location (source-location (annotation-source form))])
      (for-each
        (lambda (name)
          (set! definition-locations
            (cons (list name location (definition-signature datum name))
                  (filter (lambda (entry) (not (eq? name (car entry)))) definition-locations))))
        (defined-names datum)))))
(define (capture-bindings form)
  (filter-map
    (lambda (name)
      (and (top-level-bound? name) ; identifier macros are deliberately excluded
           (list name (top-level-value name) (assq name definition-locations))))
    (defined-names (annotation-datum form))))
(define (remember-binding-changes! snapshots)
  (for-each
    (lambda (snapshot)
      (let ([name (car snapshot)])
        (when (and (top-level-bound? name) (not (eq? (top-level-value name) (cadr snapshot))))
          (let* ([entry (assq name binding-history)] [history (if entry (cdr entry) '())])
            (set! binding-history
              (cons (cons name (cons snapshot (if (> (length history) 19) (list-head history 19) history)))
                    (filter (lambda (entry) (not (eq? name (car entry)))) binding-history))))))) snapshots))
(define (restore-binding! name)
  (let* ([name (if (string? name) (string->symbol name) name)] [entry (assq name binding-history)])
    (unless (and entry (pair? (cdr entry))) (error 'restore-binding "No previous value" name))
    (let ([snapshot (cadr entry)])
      (set-top-level-value! name (cadr snapshot))
      (set! definition-locations (filter (lambda (entry) (not (eq? name (car entry)))) definition-locations))
      (when (caddr snapshot) (set! definition-locations (cons (caddr snapshot) definition-locations)))
      (set! binding-history (cons (cons name (cddr entry))
                                  (filter (lambda (entry) (not (eq? name (car entry)))) binding-history)))
      (message! (format "Restored previous value of ~a" name)))))
(define (location-label location)
  (let* ([text (location-text location)] [point (min (location-start location) (string-length text))]
         [prefix (substring text 0 point)] [lines (text-lines prefix)])
    (format "~a:~a:~a" (location-path location) (length lines)
            (+ 1 (string-length (car (reverse lines)))))))
(define (show-text-buffer! name text)
  (let ([existing (find (lambda (document) (string=? name (document-name document))) documents)])
    (if existing
        (begin (activate-document! existing) (set! buffer text) (set! saved-buffer text) (move! 0))
        (new-document! name text #f))
    (document-ephemeral-set! active-document #t)))
(define-state source-snapshot-paths (make-weak-eq-hashtable))
(define (show-source-snapshot! path text)
  (let ([existing (find (lambda (document) (and (equal? path (hashtable-ref source-snapshot-paths document #f))
                    (string=? text (document-text document)))) documents)])
    (if existing (activate-document! existing)
      (let ([document (new-document! (string-append "*Source: " (path-last path) "*") text #f)])
        (document-ephemeral-set! document #t) (hashtable-set! source-snapshot-paths document path)))))
(define (visit-source! location)
  (unless location (error 'source "Source is unavailable"))
  (set! jump-history (cons (make-navigation-entry active-document cursor) jump-history))
  (set! jump-forward-history '())
  (when (> (length jump-history) 100) (set! jump-history (list-head jump-history 100)))
  (let* ([document (location-document location)] [text (location-text location)]
         [path (location-path location)])
    (cond [(and document (memq document documents) (string=? text (document-text document)))
           (activate-document! document)]
          [(and (file-exists? path) (string=? text (read-text-file path))
                (let ([visiting (find (lambda (document) (equal? path (document-path document))) documents)])
                  (or (not visiting) (string=? text (document-text visiting))))) (open-file! path)]
          [else (show-source-snapshot! path text)])
    (move! (location-start location))
    (set! evaluation-highlight (cons (location-start location) (location-end location)))
    (message! (location-label location))))
(define (make-navigation-entry document point)
  (let ([entry (cons document point)])
    (when (top-level-bound? 'make-marker) (hashtable-set! navigation-markers entry (make-marker document point))) entry))
(define (navigation-entry-position entry)
  (let ([marker (hashtable-ref navigation-markers entry #f)])
    (if (and marker (marker-live? marker)) (text-marker-position marker) (cdr entry))))
(define (jump-history-step! forward?)
  (let ([history (filter (lambda (entry) (memq (car entry) documents)) (if forward? jump-forward-history jump-history))])
    (unless (pair? history) (error 'jump "No live source location in this direction"))
    (let ([target (car history)] [origin (make-navigation-entry active-document cursor)])
      (activate-document! (car target)) (move! (navigation-entry-position target))
      (if forward?
          (begin (set! jump-forward-history (cdr history)) (set! jump-history (cons origin jump-history)))
          (begin (set! jump-history (cdr history)) (set! jump-forward-history (cons origin jump-forward-history)))))))
(define (jump-back!) (jump-history-step! #f))
(define (jump-forward!) (jump-history-step! #t))
(define (find-definition! name)
  (unless (or (and (top-level-bound? 'prefer-language-server?) (prefer-language-server? active-document)
                   (begin (lsp-find-locations! "textDocument/definition" "Language definitions") #t))
              (and (top-level-bound? 'semantic-find-definition!) (semantic-find-definition! name)))
    (let* ([name (if (string? name) (string->symbol name) name)]
           [entry (assq name (all-definition-entries))]
           [value (and (top-level-bound? name) (top-level-value name))]
           [location (or (and entry (cadr entry)) (and (procedure? value) (procedure-source-location value)))])
      (cond [location (visit-source! location)]
            [(top-level-bound? 'project-find-symbol!) (project-find-symbol! (symbol->string name))]
            [else (error 'definition "No source definition found" name)]))))
(define (identifier-token-at-point)
  (or (find (lambda (token) (and (eq? (vector-ref token 2) 'atom)
                                 (<= (vector-ref token 0) cursor) (< cursor (vector-ref token 1)))) (tokens))
      (find (lambda (token) (and (eq? (vector-ref token 2) 'atom) (= cursor (vector-ref token 1)))) (tokens))))
(define (identifier-at-point)
  (let ([token (identifier-token-at-point)]) (and token (vector-ref token 3))))
(define (environment-names)
  (sort string<? (map symbol->string (environment-symbols (interaction-environment)))))
(define (complete-identifier!)
  (let* ([token (identifier-token-at-point)]
         [start (if token (vector-ref token 0) cursor)]
         [end (if token (vector-ref token 1) cursor)]
         [prefix (substring buffer start cursor)]
         [matches (filter (lambda (name) (string-prefix? prefix name)) (environment-names))])
    (when (null? matches) (error 'completion "No matching Scheme identifiers" prefix))
    (let ([completion
           (let loop ([n (string-length prefix)])
             (if (and (for-all (lambda (s) (< n (string-length s))) matches)
                      (for-all (lambda (s) (char=? (string-ref s n) (string-ref (car matches) n))) matches))
                 (loop (+ n 1)) (substring (car matches) 0 n)))])
      (unless (string=? prefix completion) (replace-range! start end completion))
      (if (= (length matches) 1) (describe-binding! (car matches))
          (begin (set! evaluation-visible? #t)
                 (log-evaluation! (format "Completions (~a):\n~a" (length matches)
                   (apply string-append (map (lambda (name) (string-append name "\n"))
                     (if (> (length matches) 100) (list-head matches 100) matches))))))))))
(define builtin-documentation
  '((car . "Return the first element of a pair.") (cdr . "Return the remainder of a pair.")
    (cons . "Construct a pair from two values.") (map . "Apply a procedure to corresponding elements of lists.")
    (for-each . "Apply a procedure for its effects to corresponding list elements.")
    (apply . "Call a procedure with arguments from a list.") (values . "Return zero or more values.")
    (call/cc . "Call a procedure with the current continuation.")
    (insert! . "Replace the selected region, or insert text at point; record undo.")
    (register-command! . "Register a named command with documentation and a zero-argument procedure.")
    (bind-key! . "Bind a key value to a named command.")
    (evaluate-text! . "Evaluate annotated Scheme in a bounded, resumable engine.")))
(define-state binding-documentation '())
(define (register-binding-documentation! name text)
  (let ([name (if (symbol? name) name (string->symbol name))])
    (set! binding-documentation
      (cons (cons name text) (filter (lambda (entry) (not (eq? name (car entry)))) binding-documentation)))))
(define (source-comment-documentation location)
  (and location
       (let loop ([lines (reverse (text-lines (substring (location-text location) 0 (location-start location))))]
                  [comments '()] [started? #f])
         (if (null? lines)
             (and (pair? comments) (apply string-append comments))
             (let* ([line (car lines)]
                    [start (let skip ([i 0])
                             (if (and (< i (string-length line)) (char-whitespace? (string-ref line i)))
                                 (skip (+ i 1)) i))])
               (cond [(and (= start (string-length line)) (not started?)) (loop (cdr lines) comments #f)]
                     [(and (< start (string-length line)) (char=? (string-ref line start) #\;))
                      (let ([text-start (let skip ([i start])
                                          (if (and (< i (string-length line))
                                                   (or (char=? (string-ref line i) #\;) (char-whitespace? (string-ref line i))))
                                              (skip (+ i 1)) i))])
                        (loop (cdr lines) (cons (string-append (substring line text-start (string-length line)) "\n") comments) #t))]
                     [else (and (pair? comments) (apply string-append comments))]))))))
(define (arity-description procedure)
  (let ([mask (procedure-arity-mask procedure)])
    (let loop ([n 0] [mask mask] [counts '()])
      (cond [(= mask 0) (format "accepts ~a arguments" (reverse counts))]
            [(= mask -1) (format "accepts ~a arguments or ~a+" (reverse counts) n)]
            [(> n 128) (format "arity mask ~a" (procedure-arity-mask procedure))]
            [else (loop (+ n 1) (bitwise-arithmetic-shift-right mask 1)
                        (if (odd? mask) (cons n counts) counts))]))))
(define (object-summary object)
  (let ([port (open-output-string)])
    (parameterize ([print-length 12] [print-level 4] [print-graph #t]) (pretty-print object port))
    (get-output-string port)))
(define (describe-inspector!)
  (unless inspector-focus (error 'inspect "No object is selected"))
  (let* ([type (inspector-focus 'type)] [value (inspector-focus 'value)])
    (set! evaluation-visible? #t)
    (log-evaluation! (format "Type: ~a\n~a~a" type (object-summary value)
                      (if (procedure? value) (arity-description value) "")))
    (when (memq type '(pair vector string bytevector record procedure))
      (log-evaluation! (case type
                        [(pair) "Children: car, cdr"]
                        [(record) (format "Fields: ~a" ((inspector-focus 'fields) 'value))]
                        [else (format "Indexed children: 0 .. ~a" (- (inspector-focus 'length) 1))])))))
(define (inspect-binding! name)
  (let ([symbol (if (symbol? name) name (string->symbol name))])
    (set! inspector-focus (inspect/object (eval symbol (interaction-environment))))
    (set! inspector-history '())
    (describe-inspector!)))
(define (inspect-child! name)
  (unless inspector-focus (error 'inspect "Inspect a binding first"))
  (let* ([type (inspector-focus 'type)] [index (string->number name)]
         [child (cond [(and (eq? type 'pair) (member name '("car" "cdr")))
                       (inspector-focus (string->symbol name))]
                      [(eq? type 'record) (inspector-focus 'ref (string->symbol name))]
                      [(and index (integer? index) (>= index 0)) (inspector-focus 'ref index)]
                      [else (error 'inspect "Invalid child" name)])])
    (when (eq? (child 'type) 'variable) (set! child (child 'ref)))
    (set! inspector-history (cons inspector-focus inspector-history))
    (set! inspector-focus child) (describe-inspector!)))
(define (inspect-back!)
  (unless (pair? inspector-history) (error 'inspect "Already at the root object"))
  (set! inspector-focus (car inspector-history))
  (set! inspector-history (cdr inspector-history))
  (describe-inspector!))
(define (describe-binding! name)
  (let* ([symbol (if (symbol? name) name (string->symbol name))]
         [value (eval symbol (interaction-environment))]
         [entry (assq symbol (all-definition-entries))]
         [doc (or (assq symbol binding-documentation) (assq symbol builtin-documentation))]
         [command (let* ([text (symbol->string symbol)] [n (string-length text)])
                    (and (> n 0) (char=? (string-ref text (- n 1)) #\!)
                         (assoc (substring text 0 (- n 1)) commands)))])
    (set! evaluation-visible? #t)
    (log-evaluation! (format "~a\n~a~a\n~a\n~a" symbol (object-summary value)
                      (if (procedure? value) (arity-description value) "")
                      (if entry (format "Signature: ~s\nSource: ~a" (caddr entry)
                                  (if (cadr entry) (location-label (cadr entry)) "unknown")) "")
                      (or (and doc (cdr doc)) (and command (cadr command))
                          (and entry (source-comment-documentation (cadr entry)))
                          "Use find-definition to inspect the source and its comments.")))))
(define (smart-tab!)
  (if (for-all char-whitespace? (string->list (substring buffer (line-start cursor) cursor)))
      (indent-line!) (complete-identifier!)))
