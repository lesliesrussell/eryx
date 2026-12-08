;; Glyph geometry follows live tab-width changes, including direct Scheme set!.
(define-state line-cluster-tab-widths (make-weak-eq-hashtable))
(define (line-entry-clusters entry)
  (let* ([old (vector-ref entry 2)] [width (buffer-local-value 'tab-width active-document tab-width)]
         [key (if (and (top-level-bound? 'editor-overlays) (pair? editor-overlays))
           (list width (decoration-version active-document) (vector-ref entry 1)) width)])
    (if (and old (equal? key (hashtable-ref line-cluster-tab-widths old #f))) old
      (let ([clusters (let ([raw (display-clusters (vector-ref entry 0))])
        (if (top-level-bound? 'decorate-line-clusters) (decorate-line-clusters entry raw) raw))])
        (vector-set! entry 2 clusters)
        (unless (null? clusters) (hashtable-set! line-cluster-tab-widths clusters key)) clusters))))
;; Wrapped motion uses display rows while preserving a visual goal column.
(define (move-visual-line! direction)
  (ensure-windows!)
  (let* ([rectangle (assq selected-window (window-rectangles))] [width (list-ref rectangle 3)]
         [view (window-source-view selected-window active-document width (max 1 (- (list-ref rectangle 4) 1)) #t)]
         [screen (hashtable-ref window-screen-rows selected-window #f)] [content-width (- width (vector-ref screen 1))]
         [entries (document-layout)] [row (cursor-row)] [entry (vector-ref entries row)]
         [wrap? (or (buffer-local-value 'wrap-lines? active-document wrap-lines?)
                    (eq? (buffer-local-value 'line-number-mode active-document line-number-mode) 'visual))])
    (if (not wrap?) (move-line! direction)
      (let* ([starts (wrap-starts entry content-width)] [column (vector-ref view 2)]
             [segment (let loop ([rest (cdr starts)] [index 0])
                        (if (and (pair? rest) (<= (car rest) column)) (loop (cdr rest) (+ index 1)) index))]
             [goal (or preferred-column (- column (list-ref starts segment)))]
             [target-row (cond [(and (< direction 0) (= segment 0)) (max 0 (- row 1))]
                               [(and (> direction 0) (= segment (- (length starts) 1))) (min (- (vector-length entries) 1) (+ row 1))] [else row])]
             [target (vector-ref entries target-row)] [offsets (wrap-starts target content-width)]
             [index (cond [(< target-row row) (- (length offsets) 1)] [(> target-row row) 0]
                          [else (max 0 (min (- (length offsets) 1) (+ segment direction)))])]
             [limit (if (< (+ index 1) (length offsets)) (- (list-ref offsets (+ index 1)) 1)
                        (text-cell-width (vector-ref target 0)))]
             [cell (min limit (+ (list-ref offsets index) goal))]
             [position (let loop ([clusters (line-entry-clusters target)])
                         (cond [(null? clusters) (string-length (vector-ref target 0))]
                               [(< cell (+ (vector-ref (car clusters) 4) (vector-ref (car clusters) 3))) (vector-ref (car clusters) 0)]
                               [else (loop (cdr clusters))]))])
        (end-edit-group!) (set! cursor (+ (vector-ref target 1) position)) (set! preferred-column goal)))))
(define (visual-line-boundary! end?)
  (ensure-windows!)
  (let* ([rectangle (assq selected-window (window-rectangles))]
         [view (window-source-view selected-window active-document (list-ref rectangle 3) (max 1 (- (list-ref rectangle 4) 1)) #t)]
         [screen (hashtable-ref window-screen-rows selected-window #f)] [width (- (list-ref rectangle 3) (vector-ref screen 1))]
         [entry (vector-ref (document-layout) (cursor-row))]
         [wrap? (or (buffer-local-value 'wrap-lines? active-document wrap-lines?)
                    (eq? (buffer-local-value 'line-number-mode active-document line-number-mode) 'visual))]
         [offsets (if wrap? (wrap-starts entry width) '(0))]
         [offset (let loop ([rest offsets]) (if (and (pair? (cdr rest)) (<= (cadr rest) (vector-ref view 2))) (loop (cdr rest)) rest))]
         [cell (if end? (if (pair? (cdr offset)) (- (cadr offset) 1) (text-cell-width (vector-ref entry 0))) (car offset))]
         [position (let loop ([clusters (line-entry-clusters entry)])
                     (cond [(null? clusters) (string-length (vector-ref entry 0))]
                           [(>= (vector-ref (car clusters) 4) cell) (vector-ref (car clusters) 0)]
                           [else (loop (cdr clusters))]))])
    (move! (+ (vector-ref entry 1) position))))
;; Completion menus keep the original prompt callback and never insert stale data.
(define-state prompt-candidate-session #f) ; callback, label, query, names, index, document
(define (prompt-candidates-current?)
  (and prompt-candidate-session prompt-label
    (eq? prompt-callback (vector-ref prompt-candidate-session 0))
    (string=? prompt-label (vector-ref prompt-candidate-session 1))
    (string=? prompt-text (vector-ref prompt-candidate-session 2))))
(define (prompt-candidate-names)
  (let* ([choices (if (procedure? prompt-completions) (prompt-completions prompt-text) prompt-completions)]
         [command? (string-prefix? "M-x" prompt-label)] [query (string-downcase prompt-text)]
         [words (filter (lambda (word) (not (string=? word ""))) (split-at-character query #\space))])
    (if command?
        (let ([prefixes (filter (lambda (name) (string-prefix? query (string-downcase name))) choices)])
          (sort string<? (if (pair? prefixes) prefixes
            (filter (lambda (name)
              (let* ([entry (assoc name commands)] [text (string-downcase (string-append name " " (if entry (cadr entry) "")))])
                (for-all (lambda (word) (string-find text word 0)) words))) choices))))
        (filter (lambda (name) (string-prefix? prompt-text name)) choices))))
(define (paint-prompt-completions!)
  (when (prompt-candidates-current?)
    (let* ([session prompt-candidate-session] [names (vector-ref session 3)] [index (vector-ref session 4)]
           [text (string-append "Completions — TAB/Down next; Shift-TAB/Up previous; RET accepts; C-g cancels\n\n"
                   (apply string-append (map (lambda (name i)
                     (let ([command (and (string-prefix? "M-x" prompt-label) (assoc name commands))])
                       (format "~a ~a~a\n" (if (= i index) ">" " ") (safe-text name)
                         (if command (string-append " — " (safe-text (cadr command))) "")))) names (iota (length names)))))]
           [remembered (remember-window!)]
           [before (map (lambda (window) (list window (editor-window-document window) (editor-window-point window)
                         (editor-window-start window) (editor-window-previous window))) (window-leaves window-root))]
           [document (popup-text! "*Completions*" text)] [point (line-position text (+ 3 index))])
      (vector-set! session 5 document)
      (unless (vector-ref session 7)
        (let ([window (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))])
          (when window (vector-set! session 7 (list window (assq window before))))))
      (hashtable-delete! completion-rows document) (set! completion-target #f)
      (document-point-set! document point)
      (for-each (lambda (window) (when (eq? document (editor-window-document window))
        (editor-window-point-set! window point))) (window-leaves window-root)))))
(define (cycle-prompt-candidate! direction)
  (when (prompt-candidates-current?)
    (vector-set! prompt-candidate-session 4 (modulo (+ direction (vector-ref prompt-candidate-session 4))
                                                   (length (vector-ref prompt-candidate-session 3))))
    (paint-prompt-completions!)))
(define (complete-prompt!)
  (when prompt-completions
    (if (prompt-candidates-current?) (cycle-prompt-candidate! 1)
      (let ([names (prompt-candidate-names)])
        (cond [(null? names) (set! prompt-candidate-session #f) (message! "No completions")]
              [(null? (cdr names)) (set! prompt-text (car names)) (set! prompt-point (string-length prompt-text))
               (set! prompt-candidate-session #f)]
              [else
               (when (for-all (lambda (name) (string-prefix? prompt-text name)) names)
                 (let loop ([n (string-length prompt-text)])
                   (if (and (for-all (lambda (name) (< n (string-length name))) names)
                            (for-all (lambda (name) (char=? (string-ref name n) (string-ref (car names) n))) names))
                       (loop (+ n 1)) (begin (set! prompt-text (substring (car names) 0 n)) (set! prompt-point n)))))
               (set! prompt-candidate-session (vector prompt-callback prompt-label prompt-text names 0 #f selected-window #f))
               (paint-prompt-completions!)])))))
(define (dismiss-prompt-menu! session)
  (when (and session (vector-ref session 7))
    (let* ([state (vector-ref session 7)] [target (car state)] [snapshot (cadr state)]
           [origin (vector-ref session 6)])
      (remember-window!)
      (when (and (memq target (window-leaves window-root))
                 (eq? (editor-window-document target) (vector-ref session 5)))
        (if snapshot
            (begin (editor-window-document-set! target (cadr snapshot)) (editor-window-point-set! target (caddr snapshot))
                   (editor-window-start-set! target (list-ref snapshot 3)) (editor-window-previous-set! target (list-ref snapshot 4)))
            (unless (editor-window? window-root) (set! window-root (remove-window-tree window-root target)))))
      (set! selected-window (if (memq origin (window-leaves window-root)) origin (car (window-leaves window-root))))
      (set! active-document (editor-window-document selected-window))
      (set! cursor (editor-window-point selected-window)) (set! scroll-row (editor-window-start selected-window)))))
(define (accept-prompt-candidate! index)
  (unless (prompt-candidates-current?) (error 'completion "Prompt changed; complete again"))
  (let ([names (vector-ref prompt-candidate-session 3)])
    (unless (<= 0 index (- (length names) 1)) (error 'completion "No completion on this line"))
    (set! prompt-text (list-ref names index)) (set! prompt-point (string-length prompt-text))
    (let ([session prompt-candidate-session]) (set! prompt-candidate-session #f) (dismiss-prompt-menu! session))
    (handle-prompt-key! #\return)))
(install-runtime-hook! 'polish 'handle-prompt-key!
  (lambda (base) (lambda (key)
    (cond [(and (pair? key) (eq? (car key) 'mouse)) (handle-mouse! key)]
          [(and (prompt-candidates-current?) (memq key '(#\tab down #\x0e meta-n))) (cycle-prompt-candidate! 1)]
          [(and (prompt-candidates-current?) (memq key '(backtab up #\x10 meta-p))) (cycle-prompt-candidate! -1)]
          [(and (prompt-candidates-current?) (eqv? key #\return)) (accept-prompt-candidate! (vector-ref prompt-candidate-session 4))]
          [else (base key)
                (when (and prompt-candidate-session (not (prompt-candidates-current?)))
                  (let ([session prompt-candidate-session]) (set! prompt-candidate-session #f) (dismiss-prompt-menu! session)))]))))
(install-runtime-hook! 'polish 'cancel-prompt!
  (lambda (base) (lambda args (let ([session prompt-candidate-session]) (set! prompt-candidate-session #f) (dismiss-prompt-menu! session)) (apply base args))))
(install-runtime-hook! 'polish 'completion-key!
  (lambda (base) (lambda (key)
    (if (and (prompt-candidates-current?) (eq? active-document (vector-ref prompt-candidate-session 5)))
        (case key [(#\return) (accept-prompt-candidate! (- (cursor-row) 2)) #t] [else (base key)])
        (base key)))))
(define (completion-menu-move! direction)
  (if (prompt-candidates-current?) (cycle-prompt-candidate! direction)
    (let* ([document (find (lambda (document) (hashtable-contains? completion-rows document)) documents)]
           [rows (and document (hashtable-ref completion-rows document #f))])
      (unless (and document rows (> (vector-length rows) 0) completion-target) (error 'completion "Complete an identifier first"))
      (let* ([window (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))]
             [point (if (and window (not (eq? document active-document))) (editor-window-point window) (document-point document))]
             [row (line-index-row (vector-ref (display-analysis document) 1) point)]
             [index (modulo (+ (- row 2) direction) (vector-length rows))]
             [next (line-position (document-text document) (+ index 3))])
        (document-point-set! document next)
        (when window (editor-window-point-set! window next))
        (when (eq? document active-document) (set! cursor next))
        (message! (format "Completion ~a/~a: ~a — M-RET accepts" (+ index 1) (vector-length rows) (vector-ref rows index)))))))
(define (accept-current-completion!)
  (if (prompt-candidates-current?) (accept-prompt-candidate! (vector-ref prompt-candidate-session 4))
    (let* ([document (find (lambda (document) (hashtable-contains? completion-rows document)) documents)]
           [window (and document (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root)))])
      (unless document (error 'completion "No Scheme completion menu"))
      (if window (select-window! window) (activate-document! document))
      (choose-completion! (- (cursor-row) 2)))))
(install-runtime-hook! 'polish 'highlight-ranges
  (lambda (base) (lambda ()
    (let ([ranges (base)])
      (if (and (string=? (document-name active-document) "*Completions*")
               (or (hashtable-contains? completion-rows active-document) (prompt-candidates-current?)))
          (let* ([entry (vector-ref (document-layout) (cursor-row))] [start (vector-ref entry 1)])
            (cons (list start (+ start (string-length (vector-ref entry 0))) "\x1b;[0;7m") ranges)) ranges)))))
(define (prefix-sequence-for prefix)
  (if (and (pair? prefix) (eq? (car prefix) 'mode)) (cdr prefix)
    (case prefix [(x) (list #\x18)] [(help) (list #\x08)] [(scheme) (list #\x03)]
      [(project) (list #\x18 #\p)] [(project-goto) '(meta-g)] [else '()])))
(define (discovery-map prefix)
  (let* ([sequence (prefix-sequence-for prefix)] [n (length sequence)] [entries (effective-key-bindings active-document)])
    (sort (lambda (a b) (string<? (key-description (car a)) (key-description (car b))))
      (let loop ([rest entries] [result '()])
        (if (null? rest) result
          (let ([keys (caar rest)])
            (if (and (> (length keys) n) (key-sequence-prefix? sequence keys))
                (let* ([key (list-ref keys n)] [exact? (= (length keys) (+ n 1))] [old (assoc key result)])
                  (loop (cdr rest) (if (and old (or (not exact?) (not (string=? (cdr old) "prefix")))) result
                    (cons (cons key (if exact? (or (cdar rest) "disabled") "prefix")) (remp (lambda (entry) (equal? key (car entry))) result)))))
                (loop (cdr rest) result))))))))
(define (discovery-label prefix) (key-sequence-label (prefix-sequence-for prefix)))
(define (command-bindings name)
  (filter-map (lambda (entry) (and (equal? name (cdr entry)) (key-sequence-label (car entry)))) (effective-key-bindings active-document)))
(define (prefix-hint)
  (and (or (memq prefix-pending? '(x help scheme project project-goto))
           (and (pair? prefix-pending?) (eq? (car prefix-pending?) 'mode)))
    (string-append (discovery-label prefix-pending?) "  "
      (apply string-append (map (lambda (entry) (format "~a ~a; " (key-description (car entry)) (cdr entry))) (discovery-map prefix-pending?)))
      "C-h: all keys")))
(define (describe-key-event! key)
  (let* ([prefix (if (pair? prefix-pending?) (cdr prefix-pending?) #f)]
         [sequence (append (prefix-sequence-for prefix) (list key))]
         [entries (effective-key-bindings active-document)] [entry (assoc sequence entries)]
         [next? (or (exists (lambda (entry) (and (> (length (car entry)) (length sequence)) (key-sequence-prefix? sequence (car entry)))) entries)
                    (and entry (cdr entry) (command-prefix (cdr entry))))])
    (if (and next? (or (not entry) (command-prefix (cdr entry))))
        (begin (set! prefix-pending? (cons 'describe (cons 'mode sequence))) (message! (string-append "Describe key: " (key-sequence-label sequence))))
        (let ([command (and entry (cdr entry) (assoc (cdr entry) commands))])
          (set! prefix-pending? #f)
          (popup-text! "*Help*" (string-append (format "~a — ~a\n\n" (key-sequence-label sequence) (binding-scope-label sequence active-document))
            (if command (command-help-text command) "This key is unbound or disabled.\n")))))))
(define (install-polish-commands!)
  (register-command! "next-line" "Move down by visual rows when wrapping; preserve the visual goal column."
    (lambda () (repeat-motion! (lambda () (move-visual-line! 1)) (lambda () (move-visual-line! -1)))))
  (register-command! "previous-line" "Move up by visual rows when wrapping; preserve the visual goal column."
    (lambda () (repeat-motion! (lambda () (move-visual-line! -1)) (lambda () (move-visual-line! 1)))))
  (register-command! "next-logical-line" "Move down by logical buffer lines even when wrapped." (lambda () (move-line! 1)))
  (register-command! "previous-logical-line" "Move up by logical buffer lines even when wrapped." (lambda () (move-line! -1)))
  (register-command! "beginning-of-visual-line" "Move to the beginning of this wrapped screen row." (lambda () (visual-line-boundary! #f)))
  (register-command! "end-of-visual-line" "Move to the end of this wrapped screen row." (lambda () (visual-line-boundary! #t)))
  (register-command! "completion-next-candidate" "Select the next completion without changing source." (lambda () (completion-menu-move! 1)))
  (register-command! "completion-previous-candidate" "Select the previous completion without changing source." (lambda () (completion-menu-move! -1)))
  (register-command! "completion-accept" "Insert the selected completion, validating its original context." accept-current-completion!)
  (bind-key! 'meta-n "completion-next-candidate") (bind-key! 'meta-p "completion-previous-candidate")
  (bind-key! 'meta-return "completion-accept")
  (bind-key! 'home "beginning-of-visual-line") (bind-key! 'end "end-of-visual-line")
  (for-each (lambda (entry)
    (unless (assoc (list (car entry)) (vector-ref (mode-record 'completion) 2))
      (bind-mode-key! 'completion (car entry) (cdr entry))))
    '((#\tab . "completion-next-candidate") (backtab . "completion-previous-candidate")
      (down . "completion-next-candidate") (up . "completion-previous-candidate"))))
(define (install-custom-editor-commands!)
  (install-mode-commands!) (install-customization-commands!) (install-editor-inspection-commands!) (install-polish-commands!))

;; Recenter in display rows so wrapping, folds and narrowing share the renderer's
;; geometry. A different command, point, buffer or window starts a fresh cycle.
(define-state recenter-cycle #f)
(define (recenter-top-bottom!)
  (ensure-windows!)
  (let* ([rectangle (assq selected-window (window-rectangles))]
         [width (list-ref rectangle 3)] [body (max 1 (- (list-ref rectangle 4) 1))]
         [view (window-source-view selected-window active-document width body #t)]
         [screen (hashtable-ref window-screen-rows selected-window #f)]
         [content-width (max 1 (- width (vector-ref screen 1)))]
         [entries (document-layout)] [row (cursor-row)]
         [wrap? (or (buffer-local-value 'wrap-lines? active-document wrap-lines?)
                    (eq? (buffer-local-value 'line-number-mode active-document line-number-mode) 'visual))]
         [starts (lambda (r) (if wrap? (wrap-starts (vector-ref entries r) content-width) '(0)))]
         [segment (let loop ([rest (cdr (starts row))] [n 0])
                    (if (and (pair? rest) (<= (car rest) (vector-ref view 2))) (loop (cdr rest) (+ n 1)) n))]
         [argument (current-prefix-argument)]
         [stage (if (and (not argument) (equal? last-command "recenter-top-bottom") recenter-cycle
                        (eq? selected-window (vector-ref recenter-cycle 0))
                        (eq? active-document (vector-ref recenter-cycle 1)) (= cursor (vector-ref recenter-cycle 2))
                        (= width (vector-ref recenter-cycle 4)) (= body (vector-ref recenter-cycle 5)))
                    (modulo (+ (vector-ref recenter-cycle 3) 1) 3) 0)]
         [offset (if argument (max 0 (min (- body 1) (if (< argument 0) (+ body argument) argument)))
                     (case stage [(0) (quotient body 2)] [(1) 0] [else (- body 1)]))]
         [first (line-index-row entries (point-min))])
    (set! recenter-cycle (and (not argument) (vector selected-window active-document cursor stage width body)))
    (let loop ([r row] [sub segment] [remaining offset])
      (cond [(or (= remaining 0) (and (= r first) (= sub 0)))
             (set! scroll-row r) (editor-window-start-set! selected-window r)
             (hashtable-set! window-wrap-offsets selected-window sub)]
            [(> sub 0) (loop r (- sub 1) (- remaining 1))]
            [else
             (let previous ([r (- r 1)])
               (if (and (> r first) (not (display-row-visible? (vector-ref entries r))))
                   (previous (- r 1))
                   (loop r (- (length (starts r)) 1) (- remaining 1))))]))))
