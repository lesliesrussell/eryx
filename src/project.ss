;; Project commands use local files and rg, honoring its ignore rules.
(define-state selected-project-root #f)
(define-state last-project-root #f)
(define-state project-keymap '())
(define-state project-goto-keymap '())
(define-state project-results (make-weak-eq-hashtable))
(define-state last-project-results #f)
(define-state project-result-index -1)
(define (shell-quote text)
  (let ([out (open-output-string)])
    (display "'" out)
    (string-for-each (lambda (c) (display (if (char=? c #\') "'\"'\"'" (string c)) out)) text)
    (display "'" out) (get-output-string out)))
(define (run-project-command command)
  (let-values ([(to from errors pid) (open-process-ports command 'block (native-transcoder))])
    (close-port to)
    (let* ([text (get-string-all from)] [error-text (get-string-all errors)])
      (close-port from) (close-port errors)
      (unless (or (eof-object? error-text) (string=? error-text "")) (error 'project "Project command failed" error-text))
      (if (eof-object? text) "" text))))
(define (project-root)
  (or selected-project-root
      (and (not filename) last-project-root)
      (let ([directory
        (let loop ([directory (if filename (path-parent filename) (current-directory))])
          (cond [(or (file-exists? (string-append directory "/.git"))
                     (file-exists? (string-append directory "/.eryx-project"))
                     (file-exists? (string-append directory "/.eryx-modules.scm"))) directory]
                [(or (string=? directory "/") (string=? directory ""))
                 (if filename (path-parent filename) (absolute-path (current-directory)))]
                [else (loop (path-parent directory))]))])
        (set! last-project-root directory) directory)))
(define (select-project! directory)
  (let ([directory (absolute-path directory)])
    (unless (file-directory? directory) (error 'project "Not a directory" directory))
    (set! selected-project-root directory)
    (message! (string-append "Project: " directory))))
(define (split-at-character text separator)
  (let loop ([i 0] [start 0] [parts '()])
    (cond [(= i (string-length text))
           (reverse (if (= start i) parts (cons (substring text start i) parts)))]
          [(char=? (string-ref text i) separator)
           (loop (+ i 1) (+ i 1) (cons (substring text start i) parts))]
          [else (loop (+ i 1) start parts)])))
(define project-file-arguments
  '("rg" "--files" "--hidden" "--null" "--glob" "!.git" "--glob" "!.DS_Store"
    "--glob" "!*.eryx-lock" "--glob" "!*.eryx-*.tmp"))
(define (decode-project-files output)
  (sort string<? (split-at-character output #\nul)))
(define (project-files . requested-directory)
  (let ([directory (if (pair? requested-directory) (car requested-directory) (project-root))])
    (decode-project-files (run-project-command
      (apply string-append "cd " (shell-quote directory) " &&"
        (map (lambda (argument) (string-append " " (shell-quote argument))) project-file-arguments))))))
(define (scan-project-files! directory callback . on-failure)
  (apply start-process-work! "*Project Scan*"
    (list (cons "operation" "run") (cons "directory" directory)
      (cons "arguments" (list->vector project-file-arguments)) (cons "accepted" '#(0 1)))
    (lambda (data) (callback (decode-project-files (json-get data "text"))))
    on-failure))
(define (project-find-file!)
  (let ([directory (project-root)] [document active-document]
        [window selected-window] [point cursor] [table (document-table active-document)])
    (scan-project-files! directory
      (lambda (files)
        (when (and (not prompt-label) (eq? document active-document) (eq? window selected-window)
                   (= point cursor) (eq? table (document-table document)) (equal? directory (project-root)))
          (begin-prompt! "Find project file: "
            (lambda (name) (open-file! (if (path-absolute? name) name (string-append directory "/" name))))
            files '()))))))
(define (project-path? path directory)
  (or (string=? path directory) (string-prefix? (string-append directory "/") path)))
(define (project-source path cache)
  (or (hashtable-ref cache path #f)
      (let* ([document (find (lambda (document) (equal? path (document-path document))) documents)]
             [text (if document (document-text document) (read-text-file path))]
             [source (cons document text)])
        (hashtable-set! cache path source) source)))
(define (line-position text row)
  (let loop ([i 0] [remaining (- row 1)])
    (cond [(= remaining 0) i] [(= i (string-length text)) i]
          [else (loop (+ i 1) (- remaining (if (char=? (string-ref text i) #\newline) 1 0)))])))
(define (make-project-hit path source start end)
  (let* ([text (cdr source)] [prefix (substring text 0 start)]
         [row (length (text-lines prefix))]
         [line-start (let loop ([i start]) (if (or (= i 0) (char=? (string-ref text (- i 1)) #\newline)) i (loop (- i 1))))]
         [line-end (let loop ([i start]) (if (or (= i (string-length text)) (char=? (string-ref text i) #\newline)) i (loop (+ i 1))))])
    (vector (vector path (car source) text start end) row (+ 1 (- start line-start)) (substring text line-start line-end))))
(define (text-search-hits path source query)
  (let loop ([start 0] [hits '()])
    (let ([match (string-find (cdr source) query start)])
      (if match (loop (+ match (max 1 (string-length query)))
                      (cons (make-project-hit path source match (+ match (string-length query))) hits))
          (reverse hits)))))
(define (project-search-hits query)
  (when (or (string=? query "") (string-find query "\n" 0)) (error 'project-search "Enter a nonempty single-line search"))
  (let* ([directory (project-root)] [cache (make-hashtable string-hash string=?)]
         [output (run-project-command
                   (string-append "cd " (shell-quote directory)
                     " && rg --hidden --null --line-number --column --no-heading --color never --fixed-strings"
                     " --glob '!.git' --glob '!.DS_Store' --glob '!*.eryx-lock' -- " (shell-quote query) " ."))]
         [dirty-paths (filter-map (lambda (document)
                                  (and (document-path document) (project-path? (document-path document) directory)
                                       (document-path document))) documents)])
    (let parse ([start 0] [hits '()])
      (let ([nul (let loop ([i start])
                   (and (< i (string-length output)) (if (char=? (string-ref output i) #\nul) i (loop (+ i 1)))))])
        (if (not nul)
            (append (reverse hits)
                    (apply append (map (lambda (path) (text-search-hits path (project-source path cache) query)) dirty-paths)))
            (let* ([end (let loop ([i (+ nul 1)]) (if (or (= i (string-length output)) (char=? (string-ref output i) #\newline)) i (loop (+ i 1))))]
                   [path (absolute-path (string-append directory "/" (substring output start nul)))]
                   [record (substring output (+ nul 1) end)]
                   [first (string-find record ":" 0)] [second (and first (string-find record ":" (+ first 1)))])
              (if (or (member path dirty-paths) (not second)) (parse (min (string-length output) (+ end 1)) hits)
                  (let* ([row (string->number (substring record 0 first))]
                         [column (string->number (substring record (+ first 1) second))]
                         [line (substring record (+ second 1) (string-length record))]
                         [bytes (string->utf8 line)]
                         [before (make-bytevector (- column 1))]
                         [source (project-source path cache)])
                    (bytevector-copy! bytes 0 before 0 (- column 1))
                    (let ([point (+ (line-position (cdr source) row) (string-length (utf8->string before)))])
                      (parse (min (string-length output) (+ end 1))
                             (if (and (<= (+ point (string-length query)) (string-length (cdr source)))
                                      (string=? query (substring (cdr source) point (+ point (string-length query)))))
                                 (cons (make-project-hit path source point (+ point (string-length query))) hits) hits)))))))))))
(define (project-display-path path)
  (let ([prefix (string-append (project-root) "/")])
    (if (string-prefix? prefix path) (substring path (string-length prefix) (string-length path)) path)))
(define (show-project-results! name title hits)
  (let* ([title (safe-text title)] [text (string-append title "\n\n"
                (apply string-append (map (lambda (hit)
                                           (format "~a:~a:~a: ~a\n" (safe-text (project-display-path (location-path (vector-ref hit 0))))
                                             (vector-ref hit 1) (vector-ref hit 2) (vector-ref hit 3))) hits)))]
         [document (popup-text! name text)])
    (hashtable-set! project-results document (list->vector hits))
    (set! last-project-results document) (set! project-result-index -1)
    (let ([window (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))])
      (when window (select-window! window)))
    (move! (+ 2 (string-length title)))
    (message! (format "~a matches; RET visits, n/p move, q dismisses" (length hits)))))
(define (project-search! query)
  (show-project-results! "*Project Search*" (format "Project ~a — ~s" (project-root) query) (project-search-hits query)))
(define (scheme-source-file? path)
  (exists (lambda (suffix) (and (>= (string-length path) (string-length suffix))
                               (string=? suffix (substring path (- (string-length path) (string-length suffix)) (string-length path)))))
          '(".ss" ".scm" ".sls" ".sps" ".sld")))
(define (project-reference-hits name)
  (let* ([directory (project-root)] [cache (make-hashtable string-hash string=?)]
         [files (append (map (lambda (file) (absolute-path (string-append directory "/" file))) (filter scheme-source-file? (project-files)))
                        (filter-map (lambda (document)
                                      (and (document-path document) (project-path? (document-path document) directory)
                                           (scheme-source-file? (document-path document)) (document-path document))) documents))]
         [seen (make-hashtable string-hash string=?)])
    (apply append
      (map (lambda (path)
             (if (hashtable-contains? seen path) '()
                 (begin
                   (hashtable-set! seen path #t)
                   (let ([source (project-source path cache)])
                     (filter-map (lambda (token)
                                   (and (eq? (vector-ref token 2) 'atom) (string=? name (vector-ref token 3))
                                        (make-project-hit path source (vector-ref token 0) (vector-ref token 1))))
                                 (scan-scheme (cdr source))))))) files))))
(define (project-find-references! name)
  (when (string=? name "") (error 'references "Enter a Scheme identifier"))
  (show-project-results! "*References*" (format "Lexical references to ~a in ~a" name (project-root)) (project-reference-hits name)))
(define (visit-project-result! index)
  (unless last-project-results (error 'project "No project results"))
  (let ([hits (hashtable-ref project-results last-project-results '#())])
    (when (or (< index 0) (>= index (vector-length hits))) (error 'project "No result at this position"))
    (set! project-result-index index)
    (visit-source! (vector-ref (vector-ref hits index) 0))))
(define (project-result-key! key)
  (and (hashtable-contains? project-results active-document)
       (case key
         [(#\return) (set! last-project-results active-document) (visit-project-result! (- (cursor-row) 2)) #t]
         [(#\n) (move-line! 1) #t] [(#\p) (move-line! -1) #t]
         [else #f])))
(define (install-project-commands!)
  (for-each (lambda (entry) (apply register-command! entry))
    (list
      (list "project-find-file" "Find a project file; rg ignore rules apply." project-find-file!)
      (list "project-switch-project" "Choose a project directory."
            (lambda () (begin-prompt! "Project directory: " select-project! path-completions '())))
      (list "project-search" "Search project text, including modified visiting buffers."
            (lambda () (begin-prompt! "Search project: " project-search! #f '())))
      (list "project-find-references" "Find lexical Scheme references, excluding comments and strings."
            (lambda () (let ([name (identifier-at-point)])
                         (if name (project-find-references! name)
                             (begin-prompt! "References to: " project-find-references! (environment-names) '())))))
      (list "next-match" "Visit the next project result." (lambda () (visit-project-result! (+ project-result-index 1))))
      (list "previous-match" "Visit the previous project result." (lambda () (visit-project-result! (- project-result-index 1))))
      (list "project-prefix" "Project command prefix." (lambda () (set! prefix-pending? 'project) (message! "C-x p-")))
      (list "goto-prefix" "Result navigation prefix." (lambda () (set! prefix-pending? 'project-goto) (message! "M-g-")))))
  (bind-prefix-key! #\p "project-prefix")
  (bind-key! 'meta-? "project-find-references") (bind-key! 'meta-g "goto-prefix")
  (set! project-keymap '((#\f . "project-find-file") (#\g . "project-search") (#\r . "project-find-references") (#\p . "project-switch-project")))
  (set! project-goto-keymap '((#\n . "next-match") (#\p . "previous-match"))))
