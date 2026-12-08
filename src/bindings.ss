;; Canonical, source-preserving binding model. Never expands or evaluates macros.
(define-record-type binding-scope
  (nongenerative eryx-binding-scope-v1)
  (fields parent start end kind (mutable bindings)))
(define-record-type source-binding
  (nongenerative eryx-source-binding-v1)
  (fields name scope node kind path (mutable origin)))
(define-record-type binding-use
  (nongenerative eryx-binding-use-v1)
  (fields name node scope role container (mutable binding)))
(define-record-type binding-unit
  (nongenerative eryx-binding-unit-v1)
  (fields text document path forms scope library imports exports
    (mutable uses) (mutable scopes) (mutable issues) (mutable walked)))
(define-state document-binding-cache (make-weak-eq-hashtable))
(define-state binding-scope-indexes (make-weak-eq-hashtable))
(define (binding-local scope name)
  (and scope (let ([index (or (hashtable-ref binding-scope-indexes scope #f)
    (let ([index (make-eq-hashtable)]) (for-each (lambda (binding) (hashtable-set! index (source-binding-name binding) binding)) (binding-scope-bindings scope))
      (hashtable-set! binding-scope-indexes scope index) index))]) (hashtable-ref index name #f))))
(define (binding-add! scope binding)
  (binding-scope-bindings-set! scope (cons binding (binding-scope-bindings scope)))
  (let ([index (hashtable-ref binding-scope-indexes scope #f)]) (when index (hashtable-set! index (source-binding-name binding) binding))))
(define (binding-node-parts node) (node-expression node))
(define (binding-node-datum node) (annotation-datum node))
(define (binding-node-symbol node) (let ([datum (binding-node-datum node)]) (and (symbol? datum) datum)))
(define (binding-node-list node)
  (let ([parts (binding-node-parts node)]) (and (list? parts) parts)))
(define (binding-head node)
  (let ([parts (binding-node-list node)]) (and (pair? parts) (binding-node-symbol (car parts)))))
(define (binding-lookup scope name . replacement)
  (and scope
    (or (if (null? replacement) (binding-local scope name)
          (find (lambda (binding) (eq? name (if (eq? binding (car replacement)) (cadr replacement) (source-binding-name binding)))) (binding-scope-bindings scope)))
        (apply binding-lookup (binding-scope-parent scope) name replacement))))
(define (binding-issue! unit node reason)
  (binding-unit-issues-set! unit (cons (vector (or (node-start node) 0) (or (node-end node) (string-length (binding-unit-text unit))) reason)
                                        (binding-unit-issues unit))))
(define (binding-child! unit parent node kind)
  (let ([scope (make-binding-scope parent (or (node-start node) 0) (or (node-end node) (string-length (binding-unit-text unit))) kind '())])
    (binding-unit-scopes-set! unit (cons scope (binding-unit-scopes unit))) scope))
(define (binding-declare! unit scope node kind)
  (let* ([name (binding-node-symbol node)] [old (and name (binding-local scope name))])
    (unless name (binding-issue! unit node "A declaration is not an identifier"))
    (cond [old (unless (eq? (binding-scope-kind scope) 'top) (binding-issue! unit node "Duplicate local declaration")) old]
      [name (let ([binding (make-source-binding name scope node kind (binding-unit-path unit) #f)])
        (binding-add! scope binding) binding)] [else #f])))
(define (binding-use! unit scope node role container . declared)
  (let ([name (binding-node-symbol node)])
    (when (and name (annotation? node))
      (binding-unit-uses-set! unit (cons (make-binding-use name node scope role container (and (pair? declared) (car declared))) (binding-unit-uses unit))))))
(define (binding-definition-node node)
  (let ([parts (binding-node-list node)])
    (and parts (>= (length parts) 2) (memq (binding-head node) '(define define-state define-syntax))
      (let* ([target (cadr parts)] [shape (binding-node-parts target)])
        (if (pair? shape) (car shape) target)))))
(define (binding-flatten-body nodes)
  (apply append (map (lambda (node) (if (eq? (binding-head node) 'begin) (binding-flatten-body (cdr (binding-node-parts node))) (list node))) nodes)))
(define (binding-predeclare! unit scope nodes)
  (for-each (lambda (node)
    (let ([declaration (binding-definition-node node)])
      (when declaration (binding-declare! unit scope declaration (if (eq? (binding-head node) 'define-syntax) 'syntax
                                               (if (eq? (binding-scope-kind scope) 'top) 'top 'internal)))))) (binding-flatten-body nodes)))
(define (prepare-binding-unit text document path . parsed-forms)
  (let* ([parsed (and (null? parsed-forms) (read-source text document 0 path text))]
         [forms (if parsed (vector-ref parsed 1) (car parsed-forms))]
         [library (and (= (length forms) 1) (eq? (binding-head (car forms)) 'library) (binding-node-list (car forms))
                       (>= (length (binding-node-list (car forms))) 4) (binding-node-list (car forms)))]
         [scope (make-binding-scope #f 0 (string-length text) 'top '())]
         [body (if library (cddddr library) (remp (lambda (node) (eq? (binding-head node) 'import)) forms))]
         [imports (if library (binding-node-list (list-ref library 3)) '())]
         [exports (if library (binding-node-list (list-ref library 2)) '())]
         [unit (make-binding-unit text document path body scope (and library (binding-node-datum (cadr library)))
                  (if library (if (pair? imports) (cdr imports) '())
                    (apply append (map (lambda (node) (cdr (binding-node-parts node))) (filter (lambda (node) (eq? (binding-head node) 'import)) forms)))) (if (pair? exports) (cdr exports) '()) '() (list scope) '() #f)])
    (when (and parsed (vector-ref parsed 2)) (binding-issue! unit #f "Incomplete or invalid Scheme source"))
    (when (string-find text "#!fold-case" 0) (binding-issue! unit #f "Case-folding reader directives require explicit name normalization"))
    (when (and library (or (< (length library) 4) (not (eq? (binding-head (list-ref library 2)) 'export))
                           (not (eq? (binding-head (list-ref library 3)) 'import))))
      (binding-issue! unit (car forms) "Unsupported library declaration"))
    (binding-predeclare! unit scope body) unit))
(define (walk-binding-unit! unit)
  (unless (binding-unit-walked unit)
   (let ([runtime-syntax (filter (lambda (name) (not (top-level-bound? name))) (environment-symbols (interaction-environment)))])
    (define (reference node scope role container) (binding-use! unit scope node role container))
    (define (formals node scope)
      (let walk ([node node])
        (let ([shape (binding-node-parts node)])
          (cond [(symbol? shape) (let ([binding (binding-declare! unit scope node 'formal)]) (binding-use! unit scope node 'declaration node binding))]
                [(pair? shape) (walk (car shape)) (walk (cdr shape))]
                [(null? shape) (void)] [else (binding-issue! unit node "Unsupported procedure formals")]))))
    (define (body nodes scope)
      (binding-predeclare! unit scope nodes)
      (let ([expression-seen? #f])
        (for-each (lambda (node)
          (if (binding-definition-node node)
              (when (and expression-seen? (not (eq? (binding-scope-kind scope) 'top))) (binding-issue! unit node "Definition follows an expression"))
              (set! expression-seen? #t))
          (walk node scope)) (binding-flatten-body nodes))))
    (define (quasi node scope depth)
      (let ([parts (binding-node-list node)] [datum (binding-node-datum node)])
        (cond [(and parts (pair? parts) (eq? (binding-head node) 'quasiquote)) (for-each (lambda (node) (quasi node scope (+ depth 1))) (cdr parts))]
              [(and parts (pair? parts) (memq (binding-head node) '(unquote unquote-splicing)))
               (for-each (lambda (node) (if (= depth 1) (walk node scope) (quasi node scope (- depth 1)))) (cdr parts))]
              [parts (for-each (lambda (node) (quasi node scope depth)) parts)]
              [(pair? (binding-node-parts node)) (quasi (car (binding-node-parts node)) scope depth) (quasi (cdr (binding-node-parts node)) scope depth)]
              [(vector? (binding-node-parts node)) (for-each (lambda (node) (quasi node scope depth)) (vector->list (binding-node-parts node)))])))
    (define (declaration node scope parts)
      (let* ([target (binding-definition-node node)] [binding (and target (binding-lookup scope (binding-node-symbol target)))]
             [shape (and (>= (length parts) 2) (binding-node-parts (cadr parts)))])
        (binding-use! unit scope target 'declaration node binding)
        (cond [(eq? (binding-head node) 'define-syntax) (binding-issue! unit node "Macro transformer and syntax scopes are not analysed")]
              [(pair? shape) (let ([inner (binding-child! unit scope node 'procedure)]) (formals (cdr shape) inner) (body (cddr parts) inner))]
              [else (for-each (lambda (node) (walk node scope)) (cddr parts))])))
    (define (let-form node scope parts head)
      (let* ([named? (and (eq? head 'let) (>= (length parts) 3) (binding-node-symbol (cadr parts)))]
             [spec (if named? (caddr parts) (cadr parts))] [bindings (binding-node-list spec)]
             [inner (binding-child! unit scope node 'let)]
             [sequential? (memq head '(let* let*-values))] [recursive? (memq head '(letrec letrec*))]
             [values? (memq head '(let-values let*-values))] [current scope])
        (unless bindings (binding-issue! unit node "Malformed binding list"))
        (when named? (let ([binding (binding-declare! unit inner (cadr parts) 'named-let)]) (binding-use! unit inner (cadr parts) 'declaration node binding)))
        (when recursive?
          (for-each (lambda (binding) (let ([pair (binding-node-list binding)])
            (when (and pair (>= (length pair) 2)) (binding-declare! unit inner (car pair) 'local)))) (or bindings '())))
        (for-each (lambda (binding)
          (let ([pair (binding-node-list binding)])
            (if (not (and pair (= (length pair) 2))) (binding-issue! unit binding "Malformed binding")
              (begin
                (walk (cadr pair) (if recursive? inner current))
                (when sequential? (set! inner (binding-child! unit current node 'let-step)))
                (if values? (formals (car pair) inner)
                  (let ([declared (if recursive? (binding-lookup inner (binding-node-symbol (car pair))) (binding-declare! unit inner (car pair) 'local))])
                    (binding-use! unit inner (car pair) 'declaration binding declared)))
                (when sequential? (set! current inner)))))) (or bindings '()))
        (body (if named? (cdddr parts) (cddr parts)) inner)))
    (define (clauses nodes scope case?)
      (for-each (lambda (clause) (let ([parts (binding-node-list clause)])
        (if (not (pair? parts)) (binding-issue! unit clause "Malformed conditional clause")
          (begin
            (unless (or case? (and (eq? (binding-node-symbol (car parts)) 'else) (not (binding-lookup scope 'else)))) (walk (car parts) scope))
            (for-each (lambda (node) (unless (and (eq? (binding-node-symbol node) '=>) (not (binding-lookup scope '=>))) (walk node scope))) (cdr parts)))))) nodes))
    (define (walk node scope)
      (let* ([datum (binding-node-datum node)] [parts (binding-node-list node)] [head (and (pair? parts) (binding-node-symbol (car parts)))]
             [shadow (and head (binding-lookup scope head))])
        (cond [(symbol? datum) (reference node scope 'reference node)]
              [(and parts (pair? parts))
               (cond
                 [(and shadow (or (eq? (source-binding-kind shadow) 'syntax)
                       (and (source-binding-origin shadow) (eq? (source-binding-kind (source-binding-origin shadow)) 'syntax))))
                  (reference (car parts) scope 'call node)
                  (binding-issue! unit node "Macro call has unknown binding effects")]
                 [(and shadow (source-binding-origin shadow) (eq? (source-binding-kind (source-binding-origin shadow)) 'builtin-syntax)
                       (not (memq head '(quote quasiquote define define-state define-syntax lambda case-lambda let let* letrec letrec* let-values let*-values
                         begin set! cond case guard do define-editor-test if when unless and or begin0 parameterize dynamic-wind with-exception-handler))))
                  (reference (car parts) scope 'call node) (binding-issue! unit node "Aliased or unsupported builtin syntax")]
                 [(and shadow (not (or (eq? (source-binding-kind shadow) 'builtin-syntax)
                                      (and (source-binding-origin shadow) (eq? (source-binding-kind (source-binding-origin shadow)) 'builtin-syntax)))))
                  (unless (annotation? (car parts)) (binding-issue! unit node "A shadowed implicit reader keyword cannot be rewritten safely"))
                  (reference (car parts) scope 'call node) (for-each (lambda (node) (walk node scope)) (cdr parts))]
                 [else
                  (case head
                    [(quote) (void)]
                    [(quasiquote) (for-each (lambda (node) (quasi node scope 1)) (cdr parts))]
                    [(syntax quasisyntax syntax-rules syntax-case let-syntax letrec-syntax define-record-type module eval)
                     (binding-issue! unit node "Syntax, generated bindings or runtime evaluation require explicit handling")]
                    [(define define-state define-syntax) (declaration node scope parts)]
                    [(lambda) (if (< (length parts) 3) (binding-issue! unit node "Malformed lambda")
                      (let ([inner (binding-child! unit scope node 'procedure)]) (formals (cadr parts) inner) (body (cddr parts) inner)))]
                    [(case-lambda) (for-each (lambda (clause) (let ([shape (binding-node-list clause)])
                      (if (not (pair? shape)) (binding-issue! unit clause "Malformed case-lambda clause")
                        (let ([inner (binding-child! unit scope clause 'procedure)]) (formals (car shape) inner) (body (cdr shape) inner))))) (cdr parts))]
                    [(let let* letrec letrec* let-values let*-values) (if (< (length parts) 3) (binding-issue! unit node "Malformed let") (let-form node scope parts head))]
                    [(begin) (body (cdr parts) scope)]
                    [(set!) (when (>= (length parts) 2) (reference (cadr parts) scope 'assignment node))
                      (for-each (lambda (node) (walk node scope)) (cddr parts))]
                    [(cond) (clauses (cdr parts) scope #f)]
                    [(case) (when (pair? (cdr parts)) (walk (cadr parts) scope) (clauses (cddr parts) scope #t))]
                    [(guard) (let ([spec (and (pair? (cdr parts)) (binding-node-list (cadr parts)))])
                      (if (not (pair? spec)) (binding-issue! unit node "Malformed guard")
                        (let* ([inner (binding-child! unit scope (cadr parts) 'guard)] [binding (binding-declare! unit inner (car spec) 'local)])
                          (binding-use! unit inner (car spec) 'declaration node binding) (clauses (cdr spec) inner #f)))
                      (body (cddr parts) scope))]
                    [(do) (let* ([specs (and (pair? (cdr parts)) (binding-node-list (cadr parts)))] [inner (binding-child! unit scope node 'do)])
                      (for-each (lambda (spec) (let ([shape (binding-node-list spec)])
                        (when (and shape (>= (length shape) 2)) (walk (cadr shape) scope)
                          (let ([binding (binding-declare! unit inner (car shape) 'local)]) (binding-use! unit inner (car shape) 'declaration spec binding))))) (or specs '()))
                      (for-each (lambda (spec) (let ([shape (binding-node-list spec)]) (when (and shape (= (length shape) 3)) (walk (caddr shape) inner)))) (or specs '()))
                      (when (> (length parts) 2) (for-each (lambda (node) (walk node inner)) (or (binding-node-list (caddr parts)) '())))
                      (body (cdddr parts) inner))]
                    [(import export library) (binding-issue! unit node "Nested library/import form is unsupported")]
                    [(define-editor-test) (let ([inner (binding-child! unit scope node 'test)]) (body (cddr parts) inner))]
                    [(if when unless and or begin0 parameterize dynamic-wind with-exception-handler)
                      (if (eq? head 'parameterize)
                        (begin (for-each (lambda (pair) (for-each (lambda (node) (walk node scope)) (or (binding-node-list pair) '())))
                          (or (and (pair? (cdr parts)) (binding-node-list (cadr parts))) '())) (body (cddr parts) scope))
                        (for-each (lambda (node) (walk node scope)) (cdr parts)))]
                    [else
                     (when (and head (memq head runtime-syntax))
                       (binding-issue! unit node "Unrecognised macro call"))
                     (walk (car parts) scope) (for-each (lambda (node) (walk node scope)) (cdr parts))])])]
              [(pair? (binding-node-parts node)) (binding-issue! unit node "Improper application")]
              [else (void)])))
    (body (binding-unit-forms unit) (binding-unit-scope unit))
    (for-each (lambda (use) (unless (binding-use-binding use)
      (binding-use-binding-set! use (binding-lookup (binding-use-scope use) (binding-use-name use))))) (binding-unit-uses unit))
    (binding-unit-walked-set! unit #t)))
  unit)
(define (binding-unit-at unit position)
  (let ([uses (filter (lambda (use) (and (node-start (binding-use-node use))
    (<= (node-start (binding-use-node use)) position) (< position (node-end (binding-use-node use))))) (binding-unit-uses unit))])
    (or (and (pair? uses) (car uses))
      (find (lambda (use) (= position (or (node-end (binding-use-node use)) -1))) (binding-unit-uses unit)))))
(define (binding-unit-location unit node)
  (vector (binding-unit-path unit) (binding-unit-document unit) (binding-unit-text unit) (or (node-start node) 0) (or (node-end node) 0)))
(define (binding-unit-safe! unit binding)
  (let* ([scope (source-binding-scope binding)] [a (binding-scope-start scope)] [b (binding-scope-end scope)]
         [issue (find (lambda (issue) (and (< (vector-ref issue 0) b) (> (vector-ref issue 1) a))) (binding-unit-issues unit))])
    (when issue (error 'binding-analysis (vector-ref issue 2)))))
(define (binding-identifier-text name)
  (unless (symbol? name) (error 'rename "Enter a Scheme identifier"))
  (let ([port (open-output-string)]) (write name port) (get-output-string port)))
