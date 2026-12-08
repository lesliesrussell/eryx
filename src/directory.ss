(define-state directory-buffers (make-weak-eq-hashtable))
(define-state directory-entries (make-weak-eq-hashtable))
(define (directory-root directory)
  (let loop ([path directory])
    (cond [(or (file-exists? (string-append path "/.git")) (file-exists? (string-append path "/.eryx-project"))
               (file-exists? (string-append path "/.eryx-modules.scm"))) path]
          [(string=? path "/") directory] [else (loop (path-parent path))])))
(define (open-directory! path)
  (let* ([path (absolute-path path)] [names (sort string<? (filter (lambda (name) (not (string-ends? ".eryx-lock" name))) (directory-list path)))]
         [entries (map (lambda (name) (string-append path (if (string=? path "/") "" "/") name)) names)]
         [name (string-append "*Directory: " path "*")]
         [text (string-append "Directory: " (safe-text path) "\nRET opens; m/u marks/unmarks; U clears; C copies; R renames; D deletes; M permissions; g refreshes; ^ parent; + mkdir; f find; q dismisses.\n"
                 (apply string-append (map (lambda (name entry)
                   (format "  ~a ~a\n" (if (file-directory? entry) "d" " ") (safe-text name))) names entries)))])
    (unless (file-directory? path) (error 'directory "Not a directory" path))
    (show-text-buffer! name text)
    (hashtable-set! directory-buffers active-document path)
    (hashtable-set! directory-entries active-document (list->vector entries))
    (when (top-level-bound? 'directory-refresh-marks!) (directory-refresh-marks!))
    (set! last-project-root (directory-root path))
    (move! (+ 1 (or (string-find text "\n" (+ 1 (or (string-find text "\n" 0) 0))) 0)))))
(define (directory-entry-at-point)
  (let* ([entries (hashtable-ref directory-entries active-document #f)] [index (- (cursor-row) 2)])
    (unless (and entries (<= 0 index) (< index (vector-length entries))) (error 'directory "No file on this line"))
    (vector-ref entries index)))
(define (directory-key! key)
  (let ([path (hashtable-ref directory-buffers active-document #f)])
    (and path (case key
      [(#\return) (open-file! (directory-entry-at-point)) #t]
      [(#\^) (open-directory! (path-parent path)) #t]
      [(#\g) (open-directory! path) #t]
      [(#\n) (move-line! 1) #t] [(#\p) (move-line! -1) #t]
      [(#\+) (begin-prompt! "New directory: " (lambda (name) (mkdir (absolute-path (string-append path "/" name)) #o755) (open-directory! path)) #f '()) #t]
      [(#\f) (begin-prompt! "Find file in directory: " (lambda (name) (open-file! (if (path-absolute? name) name (string-append path "/" name)))) #f '()) #t]
      [else #f]))))
(install-runtime-hook! 'directory 'open-file!
  (lambda (base) (lambda (path) (if (file-directory? (absolute-path path)) (open-directory! path) (base path)))))
(define (install-directory-commands!)
  (register-command! "directory" "Browse a directory in a read-only named buffer."
    (lambda () (begin-prompt! "Directory: " open-directory! path-completions '())))
  (register-command! "project-directory" "Browse the current project's root directory." (lambda () (open-directory! (project-root))))
  (bind-prefix-key! #\d "directory")
  (set! project-keymap (cons '(#\d . "project-directory") (filter (lambda (entry) (not (eqv? (car entry) #\d))) project-keymap))))
