(define (theme-list-index predicate names)
  (let loop ([names names] [index 0]) (cond [(null? names) #f] [(predicate (car names)) index] [else (loop (cdr names) (+ index 1))])))
(define-state theme-browser-session #f) ; original theme/overrides, last installed theme/overrides
(define-state theme-browser-rows (make-weak-eq-hashtable))
(define-state theme-browser-face-rows (make-weak-eq-hashtable))
(define (theme-face-data face)
  (let* ([palette (assq current-theme editor-themes)]
         [entry (or (assq face theme-overrides) (and palette (assq face (cdr palette))))]
         [base (or (assq 'default theme-overrides) (and palette (assq 'default (cdr palette))))])
    (if entry entry (if base (cons face (cdr base)) (list face 'default 'default)))))
(define (remember-theme-preview!)
  (when theme-browser-session (vector-set! theme-browser-session 2 current-theme) (vector-set! theme-browser-session 3 theme-overrides)))
(define (restore-theme-preview!)
  (when theme-browser-session
    (when (and (eq? current-theme (vector-ref theme-browser-session 2)) (equal? theme-overrides (vector-ref theme-browser-session 3)))
      (set! current-theme (vector-ref theme-browser-session 0)) (set! theme-overrides (vector-ref theme-browser-session 1)) (invalidate-theme!))
    (set! theme-browser-session #f)))
(define (paint-theme-browser! . position)
  (let* ([names (cons 'terminal (sort (lambda (a b) (string<? (symbol->string a) (symbol->string b))) (map car editor-themes)))]
         [header "Eryx themes — n/p preview; RET accepts; q cancels; e edits a face; s saves a name; P stages init\n\n"]
         [text (string-append header (apply string-append (map (lambda (name) (format "~a ~a\n" (if (eq? name current-theme) ">" " ") name)) names))
           "\nFaces: foreground / background — color samples\n"
           (apply string-append (map (lambda (face) (let ([entry (theme-face-data face)])
             (format "~a  ~a / ~a  Sample: (define message \"Hello, Eryx\")\n" face (cadr entry) (caddr entry)))) theme-faces)))]
         [point (if (pair? position) (car position) (line-position text (+ 3 (or (theme-list-index (lambda (name) (eq? name current-theme)) names) 0))))]
         [document (workflow-popup! "*Themes*" text 'theme-browser point)]
         [first-face (+ 4 (length names))])
    (hashtable-set! theme-browser-rows document names)
    (hashtable-set! theme-browser-face-rows document (map cons (map (lambda (index) (+ index first-face)) (iota (length theme-faces))) theme-faces))))
(define (browse-themes!)
  (unless theme-browser-session (set! theme-browser-session (vector current-theme theme-overrides current-theme theme-overrides)))
  (paint-theme-browser!))
(define (preview-browser-theme! direction)
  (let* ([names (hashtable-ref theme-browser-rows active-document '())]
         [index (or (theme-list-index (lambda (name) (eq? name current-theme)) names) 0)])
    (unless (pair? names) (error 'theme "Open browse-themes first"))
    (load-theme! (list-ref names (modulo (+ index direction) (length names))))
    (remember-theme-preview!) (paint-theme-browser!)))
(define (accept-browser-theme!)
  (let* ([names (hashtable-ref theme-browser-rows active-document '())] [row (- (cursor-row) 2)])
    (when (<= 0 row (- (length names) 1))
      (unless (eq? current-theme (list-ref names row)) (load-theme! (list-ref names row)))))
  (set! theme-browser-session #f) (quit-window!) (message! (format "Theme accepted: ~a; persist-theme stages init" current-theme)))
(define (save-theme-as! name)
  (let ([name (if (string? name) (string->symbol name) name)])
    (when (eq? current-theme 'terminal) (error 'theme "Choose an RGB palette before saving a named theme; host terminal colors are not known"))
    (when (assq name editor-themes) (error 'theme "Theme name exists; choose a new name" name))
    (define-theme! name (map theme-face-data theme-faces)) (load-theme! name) (remember-theme-preview!)
    (when (string=? (document-name active-document) "*Themes*") (paint-theme-browser!)) name))
(define (edit-browser-face!)
  (let ([entry (assv (cursor-row) (hashtable-ref theme-browser-face-rows active-document '()))] [point cursor])
    (unless entry (error 'theme "Move to a face sample first"))
    (begin-prompt! (format "~a foreground (#RRGGBB/default): " (cdr entry))
      (lambda (foreground) (begin-prompt! "Background (#RRGGBB/default): "
        (lambda (background)
          (set-theme-face! (cdr entry) (if (string=? foreground "default") 'default foreground)
            (if (string=? background "default") 'default background))
          (remember-theme-preview!) (paint-theme-browser! point)) #f '())) #f '())))
(install-runtime-hook! 'theme-browser 'window-source-view
  (lambda (base) (lambda (window document width body selected?)
    (let ([result (base window document width body selected?)] [faces (hashtable-ref theme-browser-face-rows document #f)])
      (when faces
        (let ([visible (vector-ref (hashtable-ref window-screen-rows window #f) 0)])
          (do ([i 0 (+ i 1)]) [(= i (vector-length visible))]
            (let ([face (assv (vector-ref (vector-ref visible i) 0) faces)])
              (when face (let* ([rows (vector-ref result 0)] [text (ansi-plain (vector-ref rows i))])
                (vector-set! rows i (string-append (theme-style (cdr face)) text
                  (make-string (max 0 (- width (text-cell-width text))) #\space) (theme-style 'default))))))))) result))))
(install-runtime-hook! 'theme-browser 'quit-window!
  (lambda (base) (lambda () (when (string=? (document-name active-document) "*Themes*") (restore-theme-preview!)) (base))))
(install-runtime-hook! 'theme-browser 'keyboard-quit!
  (lambda (base) (lambda ()
    (let ([dismiss? (and (not prompt-label) (string=? (document-name active-document) "*Themes*"))])
      (base) (when dismiss? (restore-theme-preview!) (quit-window!))))))
(define (install-theme-browser-commands!)
  (workflow-mode! 'theme-browser "Themes" '(((#\n) . "theme-preview-next") ((down) . "theme-preview-next")
    ((#\p) . "theme-preview-previous") ((up) . "theme-preview-previous") ((#\return) . "theme-accept")
    ((#\e) . "theme-edit-face") ((#\s) . "theme-save-as") ((#\P) . "persist-theme") ((#\g) . "browse-themes")))
  (register-command! "browse-themes" "Preview palettes and edit visible face samples; q restores the previous palette." browse-themes!)
  (register-command! "theme-preview-next" "Preview the next palette." (lambda () (preview-browser-theme! 1)))
  (register-command! "theme-preview-previous" "Preview the previous palette." (lambda () (preview-browser-theme! -1)))
  (register-command! "theme-accept" "Keep the previewed palette and close the browser." accept-browser-theme!)
  (register-command! "theme-edit-face" "Edit the face at point with visible samples." edit-browser-face!)
  (register-command! "theme-save-as" "Save the current RGB palette and overrides under a new runtime name."
    (lambda () (begin-prompt! "New theme name: " (lambda (name) (save-theme-as! name) (paint-theme-browser!)) #f '()))))
