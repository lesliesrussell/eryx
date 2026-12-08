;; One ranking and preview path serves command, file, buffer and symbol prompts.
(define-state minibuffer-history-loaded-path #f)
(define-state minibuffer-history-write-disabled? #f)
(define (minibuffer-history-path) (string-append state-directory "/minibuffer-history.scm"))
(define (valid-minibuffer-history? data)
  (and (list? data) (= (length data) 3) (eq? (car data) 'eryx-minibuffer-history) (equal? (cadr data) 1)
       (list? (caddr data)) (<= (length (caddr data)) 128)
       (for-all (lambda (entry) (and (pair? entry) (string? (car entry)) (list? (cdr entry)) (<= (length (cdr entry)) 100)
                                     (for-all string? (cdr entry)))) (caddr data))))
(define (merge-minibuffer-histories a b)
  (let ([keys (delete-duplicates (append (map car a) (map car b)))])
    (map (lambda (key) (let* ([a (assoc key a)] [b (assoc key b)]
                             [values (delete-duplicates (append (if a (cdr a) '()) (if b (cdr b) '())))])
      (cons key (if (> (length values) 100) (list-head values 100) values))))
      (if (> (length keys) 128) (list-head keys 128) keys))))
(define (read-minibuffer-history path)
  (if (file-exists? path) (let ([data (read-state-datum path)])
    (unless (valid-minibuffer-history? data) (error 'history "Invalid minibuffer history; file preserved")) (caddr data)) '()))
(define (load-minibuffer-history!)
  (let ([path (absolute-path (minibuffer-history-path))])
    (unless (equal? path minibuffer-history-loaded-path)
      (set! minibuffer-history-loaded-path path) (set! minibuffer-history-write-disabled? #f)
      (guard (condition [else (set! minibuffer-history-write-disabled? #t) (log-evaluation! (condition-text condition))])
        (set! minibuffer-histories (merge-minibuffer-histories minibuffer-histories (read-minibuffer-history path)))))))
(define (save-minibuffer-history!)
  (unless (or minibuffer-history-write-disabled? (inside-live-test?))
    (guard (condition [else (log-evaluation! (condition-text condition))])
      (ensure-directory! state-directory)
      (let ([path (minibuffer-history-path)])
        (when (file-symbolic-link? path) (error 'history "History path is a symlink"))
        (with-file-lock! path (lambda ()
          (let ([merged (merge-minibuffer-histories minibuffer-histories (read-minibuffer-history path))])
            (atomic-write! path (format "~s\n" (list 'eryx-minibuffer-history 1 merged)))
            (chmod path #o600) (set! minibuffer-histories merged))))))))
(define (fuzzy-score query text)
  (let ([query (string-downcase query)] [text (string-downcase text)])
    (cond [(string-prefix? query text) (- (string-length text) (string-length query))]
          [(string-find text query 0) => (lambda (at) (+ 100 at (string-length text)))]
          [else
           (let loop ([q 0] [p 0] [last -1] [gaps 0])
             (cond [(= q (string-length query)) (+ 1000 gaps (string-length text))]
                   [(= p (string-length text)) #f]
                   [(char=? (string-ref query q) (string-ref text p))
                    (loop (+ q 1) (+ p 1) p (+ gaps (max 0 (- p last 1))))]
                   [else (loop q (+ p 1) last gaps)]))])))
(define (prompt-candidate-names)
  (let* ([choices (delete-duplicates (if (procedure? prompt-completions) (prompt-completions prompt-text) prompt-completions))]
         [command? (string-prefix? "M-x" prompt-label)]
         [words (filter (lambda (word) (not (string=? word ""))) (split-at-character (string-downcase prompt-text) #\space))]
         [ranked (filter-map (lambda (name)
           (let* ([score (fuzzy-score prompt-text name)] [entry (and command? (assoc name commands))]
                  [score (or score (and entry (for-all (lambda (word) (string-find (string-downcase (cadr entry)) word 0)) words) 10000))]
                  [history (let loop ([names prompt-history] [index 0])
                    (cond [(null? names) 1000] [(string=? name (car names)) index] [else (loop (cdr names) (+ index 1))]))])
             (and score (list name score history)))) choices)])
    (map car (sort (lambda (a b) (cond [(< (cadr a) (cadr b)) #t] [(> (cadr a) (cadr b)) #f]
      [(< (caddr a) (caddr b)) #t] [(> (caddr a) (caddr b)) #f] [else (string<? (car a) (car b))])) (let ([prefixes (filter (lambda (entry) (string-prefix? (string-downcase prompt-text) (string-downcase (car entry)))) ranked)])
        (if (pair? prefixes) prefixes ranked))))))
(define (completion-preview-text name)
  (let* ([command (and (string-prefix? "M-x" prompt-label) (assoc name commands))]
         [document (find (lambda (document) (or (string=? name (document-name document)) (equal? name (document-path document)))) documents)]
         [path (if (string-prefix? "Find project file" prompt-label) (string-append (project-root) "/" name) name)]
         [symbol (string->symbol name)])
    (cond [command (format "~a\n~a\nKeys: ~a" name (cadr command) (command-bindings name))]
          [document (format "Buffer: ~a (~a)\n~a" (document-name document) (buffer-mode-name document)
            (piece-table-substring (document-table document) 0 (min 1600 (document-length document))))]
          [(and (file-exists? path) (not (file-directory? path)))
           (guard (condition [else "File preview unavailable"])
             (let ([text (call-with-input-file path (lambda (port) (get-string-n port 1600)))])
               (format "File: ~a\n~a" path (if (eof-object? text) "" (safe-multiline-text text)))))]
          [(file-directory? path) (format "Directory: ~a" path)]
          [(top-level-bound? symbol)
           (let* ([value (top-level-value symbol)] [entry (assq symbol (all-definition-entries))])
             (format "Symbol: ~a\n~s\n~a\n~a" name (if entry (caddr entry) symbol)
               (if (procedure? value) (arity-description value) (object-summary value))
               (let ([doc (or (assq symbol binding-documentation) (assq symbol builtin-documentation))]) (if doc (cdr doc) ""))))]
          [else
           (let* ([cache (and (top-level-bound? 'project-symbol-indexes) (hashtable-ref project-symbol-indexes (project-root) #f))]
                  [entry (and cache (assq symbol (indexed-definitions cache)))])
             (if entry (format "Project symbol: ~a\nSignature: ~s\nSource: ~a\n~a" name (caddr entry) (location-label (cadr entry))
               (or (source-comment-documentation (cadr entry)) "")) name))])))
(install-runtime-hook! 'minibuffer 'paint-prompt-completions!
  (lambda (base) (lambda ()
    (base)
    (when (prompt-candidates-current?)
      (let* ([session prompt-candidate-session] [document (vector-ref session 5)]
             [name (list-ref (vector-ref session 3) (vector-ref session 4))]
             [preview (completion-preview-text name)]
             [text (string-append (document-text document) "\nPreview (read only)\n" (safe-multiline-text preview) "\n")])
        (document-text-set! document text) (document-saved-set! document text))))))
(install-runtime-hook! 'minibuffer 'complete-prompt!
  (lambda (base) (lambda ()
    (let ([names (and prompt-completions (not (prompt-candidates-current?)) (prompt-candidate-names))])
      (base)
      (when (and names (= (length names) 1) prompt-label (not (prompt-candidates-current?)))
        (set! prompt-candidate-session (vector prompt-callback prompt-label prompt-text names 0 #f selected-window #f))
        (paint-prompt-completions!))))))
(install-runtime-hook! 'minibuffer 'begin-prompt!
  (lambda (base) (lambda args (load-minibuffer-history!) (apply base args))))
(install-runtime-hook! 'minibuffer 'cancel-prompt!
  (lambda (base) (lambda args
    (let ([accepted? (and prompt-label (not (and (pair? args) (car args))))])
      (apply base args) (when accepted? (save-minibuffer-history!))))))
;; Keep an open menu current as the query changes, preserving its dismissal state.
(install-runtime-hook! 'minibuffer 'handle-prompt-key!
  (lambda (base) (lambda (key)
    (let ([old-session prompt-candidate-session] [old-callback prompt-callback] [before prompt-text])
      (base key)
      (when (and old-session prompt-label (eq? old-callback prompt-callback) (not (string=? before prompt-text))
                 (not (memq key '(#\return #\tab backtab up down #\x10 #\x0e meta-n meta-p #\x07 escape))))
        (let ([names (prompt-candidate-names)])
          (when (pair? names)
            (set! prompt-candidate-session (vector prompt-callback prompt-label prompt-text names 0 #f selected-window #f))
            (paint-prompt-completions!))))))))
(define (install-minibuffer-commands!)
  (register-command! "save-minibuffer-history" "Merge accepted prompt histories into the private data-only history file." save-minibuffer-history!)
  (register-command! "completion-preview" "Show the selected prompt candidate's file, buffer, symbol or command preview."
    (lambda () (if (prompt-candidates-current?) (paint-prompt-completions!) (complete-prompt!)))))

(set! workflow-workspace-names (append workflow-workspace-names '(minibuffer-histories active-minibuffer-history-key minibuffer-history-loaded-path minibuffer-history-write-disabled?)))
