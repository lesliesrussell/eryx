(define (clear-language-decorations! document category)
  (for-each (lambda (overlay) (when (eq? category (overlay-get overlay 'category)) (delete-overlay! overlay))) (document-overlays document)))
(define (language-decoration! document start end category properties)
  (let ([overlay (make-overlay start end document)])
    (overlay-put! overlay 'category category) (overlay-put! overlay 'stale-on-edit? #t)
    (for-each (lambda (entry) (overlay-put! overlay (car entry) (cdr entry))) properties) overlay))
(define (render-language-diagnostics! server document diagnostics)
  (let* ([text (document-text document)] [encoding (language-server-encoding server)]
         [ranges (map (lambda (diagnostic)
           (let ([range (json-get diagnostic "range")])
             (list (lsp-offset text (json-get range "start") encoding) (lsp-offset text (json-get range "end") encoding)
               (json-get diagnostic "message" "Diagnostic") (json-get diagnostic "severity" 1)))) (vector->list diagnostics))])
    (clear-language-decorations! document 'language-diagnostic)
    (for-each (lambda (range) (language-decoration! document (car range) (cadr range) 'language-diagnostic
      (list (cons 'face (if (= (cadddr range) 1) 'error 'comment)) (cons 'priority 10) (cons 'help-echo (caddr range))))) ranges)))
(define (semantic-token-face type)
  (cond [(member type '("keyword" "modifier" "operator" "type" "class" "interface" "enum" "struct")) 'keyword]
        [(member type '("string" "regexp")) 'string] [(string=? type "number") 'number]
        [(string=? type "comment") 'comment] [else 'default]))
(define (lsp-semantic-tokens!)
  (let ([server (current-language-server)] [document active-document])
    (lsp-capability! server "semanticTokensProvider") (lsp-sync-document! server document)
    (lsp-request! server "textDocument/semanticTokens/full" (list (cons "textDocument" (list (cons "uri" (file-uri filename)))))
      (lambda (result)
        (let* ([data (json-get result "data" '#())]
               [legend (json-get (json-get (json-get (language-server-capabilities server) "semanticTokensProvider") "legend") "tokenTypes" '#())]
               [encoding (language-server-encoding server)] [text (document-text document)]
               [ranges (let loop ([i 0] [line 0] [column 0])
                 (if (= i (vector-length data)) '()
                   (begin
                     (unless (and (<= (+ i 5) (vector-length data)) (for-all (lambda (n) (and (integer? n) (>= n 0)))
                       (map (lambda (j) (vector-ref data (+ i j))) '(0 1 2 3 4)))) (error 'lsp "Invalid semantic token data"))
                     (let* ([delta (vector-ref data i)] [line (+ line delta)]
                            [column (+ (if (= delta 0) column 0) (vector-ref data (+ i 1)))]
                            [length (vector-ref data (+ i 2))] [type (vector-ref data (+ i 3))])
                       (unless (< type (vector-length legend)) (error 'lsp "Semantic token legend index is invalid"))
                       (cons (list (lsp-offset text (list (cons "line" line) (cons "character" column)) encoding)
                         (lsp-offset text (list (cons "line" line) (cons "character" (+ column length))) encoding)
                         (semantic-token-face (vector-ref legend type))) (loop (+ i 5) line column))))))])
          (clear-language-decorations! document 'language-semantic)
          (for-each (lambda (range) (language-decoration! document (car range) (cadr range) 'language-semantic
            (list (cons 'face (caddr range)) (cons 'priority 1)))) ranges))) document)))
(define (inlay-label label)
  (cond [(string? label) label] [(vector? label) (apply string-append (map (lambda (part) (json-get part "value" "")) (vector->list label)))]
        [else (error 'lsp "Invalid inlay hint label")]))
(define (lsp-inlay-hints!)
  (let ([server (current-language-server)] [document active-document])
    (lsp-capability! server "inlayHintProvider") (lsp-sync-document! server document)
    (lsp-request! server "textDocument/inlayHint" (list (cons "textDocument" (list (cons "uri" (file-uri filename))))
      (cons "range" (list (cons "start" (lsp-position buffer (point-min) (language-server-encoding server)))
                          (cons "end" (lsp-position buffer (point-max) (language-server-encoding server))))))
      (lambda (result)
        (let ([hints (map (lambda (hint) (cons (lsp-offset (document-text document) (json-get hint "position") (language-server-encoding server))
          (string-append (if (json-get hint "paddingLeft") " " "") (inlay-label (json-get hint "label")) (if (json-get hint "paddingRight") " " ""))))
            (if (vector? result) (vector->list result) '()))])
          (clear-language-decorations! document 'language-inlay)
          (for-each (lambda (hint) (language-decoration! document (car hint) (car hint) 'language-inlay
            (list (cons 'before-string (cdr hint)) (cons 'face 'comment)))) hints))) document)))
(define (lsp-fold-buffer!)
  (let ([server (current-language-server)] [document active-document])
    (lsp-capability! server "foldingRangeProvider") (lsp-sync-document! server document)
    (lsp-request! server "textDocument/foldingRange" (list (cons "textDocument" (list (cons "uri" (file-uri filename)))))
      (lambda (result)
        (let* ([text (document-text document)]
               [ranges (map (lambda (range)
                 (let ([start (json-get range "startLine")] [end (json-get range "endLine")])
                   (unless (and (integer? start) (integer? end) (<= 0 start end)) (error 'lsp "Invalid folding range"))
                   (cons (line-position text (+ start 2)) (line-position text (+ end 2))))) (if (vector? result) (vector->list result) '()))])
          (for-each (lambda (range) (when (< (car range) (cdr range))
            (let ([overlay (make-overlay (car range) (cdr range) document)])
              (overlay-put! overlay 'category 'fold) (overlay-put! overlay 'invisible #t) (overlay-put! overlay 'intangible? #t)
              (overlay-put! overlay 'before-string " … ")))) ranges)
          (message! (format "Installed ~a server folding ranges; unfold-all restores the view" (length ranges))))) document)))
(define (install-language-decoration-commands!)
  (register-command! "lsp-semantic-tokens" "Request semantic token faces over tracked source ranges." lsp-semantic-tokens!)
  (register-command! "lsp-inlay-hints" "Request non-editing inline hints with source-coordinate tracking." lsp-inlay-hints!)
  (register-command! "lsp-fold-buffer" "Fold server-provided line ranges without changing source." lsp-fold-buffer!)
  (register-command! "lsp-clear-decorations" "Remove language hints, token faces and diagnostic highlights."
    (lambda () (for-each (lambda (category) (clear-language-decorations! active-document category)) '(language-inlay language-semantic language-diagnostic)))))
