(define-record-type project-job
  (nongenerative eryx-project-job-v1)
  (fields name directory command kind document pid output errors status-path (mutable sources) display
          (mutable state) (mutable raw) (mutable pending) (mutable eof) (mutable truncated) (mutable exit-code)))
(define-state project-jobs '())
(define-state project-job-counter 0)
(define-state project-job-locations (make-weak-eq-hashtable))
(define-state project-job-paint-times (make-weak-eq-hashtable))
(define-state project-command-history '())
(define-state native-signal (foreign-procedure "kill" (int int) int))
(define project-output-limit 2000000)
(define (jobs-running?) (exists (lambda (job) (memq (project-job-state job) '(running cancelling))) project-jobs))
(define (jobs-ready?)
  (exists (lambda (job) (and (memq (project-job-state job) '(running cancelling))
    (or (and (not (project-job-eof job)) (input-port-ready? (project-job-output job)))
        (file-exists? (project-job-status-path job))))) project-jobs))
(define (job-directory!)
  (set! project-job-counter (+ 1 project-job-counter))
  (let ([path (format "~a/jobs/~a-~a" state-directory (get-process-id) project-job-counter)])
    (ensure-directory! path) path))
(define (start-project-job! name command kind directory sources job-directory . display-command)
  (let* ([name (if (exists (lambda (job) (and (memq (project-job-state job) '(running cancelling))
                               (string=? name (project-job-name job)))) project-jobs) (unique-buffer-name name #f) name)]
         [display-command (if (pair? display-command) (car display-command) command)]
         [status-path (string-append job-directory "/status")]
         [document (if (memq kind '(background transient))
           (let ([doc (make-editor-document name #f "")]) (document-ephemeral-set! doc #t) (unless (eq? kind 'transient) (set! documents (append documents (list doc)))) doc)
           (popup-text! name (format "~a: running — ~a\n~a\n" name display-command directory)))]
         [shell (string-append "exec python3 " (shell-quote (string-append root "/scripts/job.py")) " "
                  (shell-quote directory) " " (shell-quote command) " " (shell-quote status-path) " 2>&1")])
    (let-values ([(input output errors pid) (open-process-ports shell 'none #f)])
      (close-port input)
      (let ([job (make-project-job name directory command kind document pid output errors status-path sources display-command
                   'running "" #vu8() #f #f #f)])
        (hashtable-set! project-job-locations document '())
        (set! project-jobs
          (cons job (let loop ([rest project-jobs] [done 0])
            (if (null? rest) '()
              (let ([active? (memq (project-job-state (car rest)) '(running cancelling))])
                (if (or active? (< done 20))
                    (cons (car rest) (loop (cdr rest) (+ done (if active? 0 1))))
                    (loop (cdr rest) done)))))))
        (when (memq kind '(grep literal-grep))
          (let ([window (find (lambda (w) (eq? document (editor-window-document w))) (window-leaves window-root))])
            (when window (select-window! window))))
        (unless (eq? kind 'transient) (message! (string-append "Started " name "; M-x cancel-project-job cancels"))) job))))
(define (project-command! command kind)
  (when (string=? command "") (error 'project-command "Enter a command"))
  (set! project-command-history (cons command (remove command project-command-history)))
  (start-project-job! (if (eq? kind 'test) "*Tests*" "*Compilation*") command kind (project-root) '() (job-directory!)))
(define (utf8-prefix-size bytes)
  (let ([n (bytevector-length bytes)])
    (let loop ([i (- n 1)])
      (cond [(< i 0) n]
            [(<= #x80 (bytevector-u8-ref bytes i) #xbf) (loop (- i 1))]
            [else (let* ([byte (bytevector-u8-ref bytes i)]
                         [expected (cond [(< byte #x80) 1] [(<= #xc2 byte #xdf) 2]
                                         [(<= #xe0 byte #xef) 3] [(<= #xf0 byte #xf4) 4] [else 1])])
                    (if (< (- n i) expected) i n))]))))
(define (append-job-bytes! job bytes final?)
  (let* ([pending (project-job-pending job)] [all (make-bytevector (+ (bytevector-length pending) (bytevector-length bytes)))]
         [n (begin (bytevector-copy! pending 0 all 0 (bytevector-length pending))
                   (bytevector-copy! bytes 0 all (bytevector-length pending) (bytevector-length bytes))
                   (if final? (bytevector-length all) (utf8-prefix-size all)))]
         [part (make-bytevector n)] [rest (make-bytevector (- (bytevector-length all) n))])
    (bytevector-copy! all 0 part 0 n) (bytevector-copy! all n rest 0 (bytevector-length rest))
    (project-job-pending-set! job rest)
    (let* ([text (utf8->string part)] [raw (project-job-raw job)] [room (max 0 (- project-output-limit (string-length raw)))])
      (when (> (string-length text) room) (project-job-truncated-set! job #t))
      (when (> room 0)
        (project-job-raw-set! job (string-append raw (substring text 0 (min room (string-length text)))))))))
(define (job-source job path)
  (or (assoc path (project-job-sources job))
      (guard (condition [else #f])
        (and (file-exists? path)
          (let ([source (cons path (cons #f (read-text-file path)))])
            (unless (memq (project-job-kind job) '(grep literal-grep))
              (project-job-sources-set! job (cons source (project-job-sources job)))) source)))))
(define (numeric-field text start)
  (let loop ([i start])
    (if (and (< i (string-length text)) (char-numeric? (string-ref text i))) (loop (+ i 1))
      (and (> i start) (< i (string-length text)) (char=? (string-ref text i) #\:) (cons (string->number (substring text start i)) (+ i 1))))))
(define (compiler-line-hit job line)
  (let loop ([start 0])
    (let ([colon (string-find line ":" start)])
      (and colon
        (let* ([row (numeric-field line (+ colon 1))] [column (and row (numeric-field line (cdr row)))]
               [path (absolute-path (let ([name (substring line 0 colon)])
                                     (if (path-absolute? name) name (string-append (project-job-directory job) "/" name))))]
               [source (and row (job-source job path))])
          (or (and source (> (car row) 0)
              (let* ([text (cddr source)] [a (line-position text (car row))]
                     [end (let end ([i a]) (if (or (= i (string-length text)) (char=? (string-ref text i) #\newline)) i (end (+ i 1))))]
                     [point (min end (+ a (if column (max 0 (- (car column) 1)) 0)))])
                (make-project-hit path (cdr source) point point)))
              (loop (+ colon 1))))))))
(define (parse-grep-hits job)
  (let ([raw (project-job-raw job)])
    (let loop ([start 0] [hits '()])
      (let ([nul (string-find raw (string #\nul) start)])
        (if (not nul) (reverse hits)
          (let* ([end (or (string-find raw "\n" (+ nul 1)) (string-length raw))]
                 [path-name (substring raw start nul)]
                 [path (absolute-path (if (path-absolute? path-name) path-name (string-append (project-job-directory job) "/" path-name)))]
                 [row (numeric-field raw (+ nul 1))] [column (and row (numeric-field raw (cdr row)))]
                 [source (and column (or (path-absolute? path-name) (not (assoc path (project-job-sources job))))
                              (job-source job path))]
                 [hit (and source (> (car row) 0) (> (car column) 0)
                       (let* ([line (substring raw (cdr column) end)] [bytes (string->utf8 line)]
                              [n (min (bytevector-length bytes) (- (car column) 1))] [prefix (make-bytevector n)])
                         (bytevector-copy! bytes 0 prefix 0 n)
                         (let* ([text (cddr source)] [a (line-position text (car row))]
                                [point (min (string-length text) (+ a (string-length (utf8->string prefix))))])
                           ;; Keep only records whose source line still matches the snapshot.
                           (and (<= (+ a (string-length line)) (string-length text))
                                (string=? line (substring text a (+ a (string-length line))))
                                (make-project-hit (if (cadr source) (document-path (cadr source)) path) (cdr source) point point)))))])
            (loop (min (string-length raw) (+ end 1)) (if hit (cons hit hits) hits))))))))
(define (update-job-buffer! job)
  (let* ([document (project-job-document job)] [raw (project-job-raw job)]
         [live-tail? (and (memq (project-job-state job) '(running cancelling)) (> (string-length raw) 32000))]
         [lines (text-lines (if live-tail? (substring raw (- (string-length raw) 32000) (string-length raw)) raw))]
         [links '()])
    (set! links (filter-map (lambda (entry) (let ([hit (compiler-line-hit job (cdr entry))]) (and hit (cons (car entry) hit))))
                 (map cons (iota (length lines)) lines)))
    (let ([text (string-append (format "~a: ~a~a~a — ~a\n~a\n" (project-job-name job) (project-job-state job)
                             (if (project-job-exit-code job) (format " (exit ~a)" (project-job-exit-code job)) "")
                             (cond [(project-job-truncated job) " (output capped at 2 million characters)"]
                                   [live-tail? " [live tail; full output at finish]"] [else ""])
                             (project-job-display job) (project-job-directory job))
                   (apply string-append (map (lambda (line) (string-append (safe-text line) "\n")) lines)))])
      (document-text-set! document text) (document-saved-set! document text)
      (hashtable-set! project-job-locations document links)
      (hashtable-set! project-results document (list->vector (map cdr links))))))
(define (finish-project-job! job)
  (let* ([result (call-with-input-file (project-job-status-path job) (lambda (port) (list (read port) (read port))))]
         [code (cadr result)])
    (project-job-exit-code-set! job code)
    (project-job-state-set! job (cond [(eq? (car result) 'cancelled) 'cancelled]
      [(and (integer? code) (or (= code 0) (and (memq (project-job-kind job) '(grep literal-grep)) (= code 1)))) 'complete] [else 'failed]))
    (close-port (project-job-output job)) (close-port (project-job-errors job))
    (if (memq (project-job-kind job) '(grep literal-grep))
        (let* ([hits (parse-grep-hits job)] [document (project-job-document job)]
               [text (string-append (format "Grep: ~a (~a, exit ~a; ~a matches)~a\n~a\n" (project-job-display job) (project-job-state job) code (length hits) (if (project-job-truncated job) " [output capped; partial results]" "") (project-job-directory job))
                 (apply string-append (map (lambda (hit) (format "~a:~a:~a: ~a\n" (safe-text (project-display-path (location-path (vector-ref hit 0))))
                   (vector-ref hit 1) (vector-ref hit 2) (safe-text (vector-ref hit 3)))) hits))
                 (if (eq? (project-job-state job) 'failed) (string-append "\n" (safe-text (project-job-raw job))) ""))])
          (document-text-set! document text) (document-saved-set! document text)
          (hashtable-set! project-results document (list->vector hits))
          (hashtable-delete! project-job-locations document)
          (set! last-project-results document) (set! project-result-index -1)
          (document-point-set! document (+ 1 (or (string-find text "\n" (+ 1 (or (string-find text "\n" 0) 0))) 0)))
          (for-each (lambda (window) (when (eq? document (editor-window-document window))
                                     (editor-window-point-set! window (document-point document)))) (window-leaves window-root)))
        (unless (eq? (project-job-kind job) 'transient) (update-job-buffer! job)))
    (if (eq? (project-job-kind job) 'transient)
        (set! project-jobs (remq job project-jobs))
        (message! (format "~a ~a (exit ~a)" (project-job-name job) (project-job-state job) code)))))
(define (service-project-jobs!)
  (for-each (lambda (job)
    (when (memq (project-job-state job) '(running cancelling))
      (let ([changed? #f] [previous-length (string-length (project-job-raw job))])
        (when (and (not (project-job-eof job)) (input-port-ready? (project-job-output job)))
          (let ([bytes (get-bytevector-some (project-job-output job))])
            (if (eof-object? bytes) (begin (project-job-eof-set! job #t) (append-job-bytes! job #vu8() #t)
                  (unless (file-exists? (project-job-status-path job))
                    (atomic-write! (project-job-status-path job) (if (eq? (project-job-state job) 'cancelling) "cancelled -15\n" "done 127\n"))))
                (append-job-bytes! job bytes #f))
            (set! changed? #t)))
        (cond [(and (project-job-eof job) (file-exists? (project-job-status-path job))) (finish-project-job! job)]
              [(and (not (eq? (project-job-kind job) 'transient)) changed? (not (= previous-length (string-length (project-job-raw job)))))
               (let* ([now (current-time 'time-monotonic)]
                      [ms (+ (* (time-second now) 1000) (quotient (time-nanosecond now) 1000000))])
                 (when (>= (- ms (hashtable-ref project-job-paint-times job 0)) 100)
                   (hashtable-set! project-job-paint-times job ms) (update-job-buffer! job)))])))) project-jobs))
(define (cancel-project-jobs!)
  (for-each (lambda (job) (when (eq? (project-job-state job) 'running)
    (project-job-state-set! job 'cancelling) (native-signal (project-job-pid job) 15))) project-jobs))
(define (grep-project! pattern literal?)
  (when (or (string=? pattern "") (string-find pattern "\n" 0)) (error 'grep "Enter a nonempty single-line pattern"))
  (let* ([directory (project-root)] [temporary (job-directory!)]
         [sources (filter-map (lambda (document) (and (document-path document)
            (project-path? (document-path document) directory)
            (cons (document-path document) (cons document (document-text document))))) documents)]
         [flags (string-append "rg --hidden --null --line-number --column --no-heading --with-filename --color never"
                   " --glob '!.git' --glob '!.DS_Store' --glob '!*.eryx-lock' --glob '!*.eryx-*.tmp'"
                   (if (project-path? (absolute-path state-directory) directory)
                       (string-append " --glob " (shell-quote (string-append "!" (substring (absolute-path state-directory) (+ 1 (string-length directory))
                         (string-length (absolute-path state-directory))) "/**"))) "")
                   (if literal? " --fixed-strings" ""))]
         [disk-command (string-append flags " -- " (shell-quote pattern) " .")]
         [overlays (let loop ([rest sources] [i 0])
                     (if (null? rest) '()
                       (let ([path (format "~a/buffer-~a" temporary i)] [source (car rest)])
                         (atomic-write! path (cddr source))
                         (set! sources (cons (cons path (cdr source)) sources))
                         (cons (string-append flags " -- " (shell-quote pattern) " " (shell-quote path)) (loop (cdr rest) (+ i 1))))))]
         [command (string-append "result=1; " disk-command
                    "; code=$?; if [ $code -gt 1 ]; then exit $code; fi; if [ $code -eq 0 ]; then result=0; fi; "
                    (apply string-append (map (lambda (part) (string-append part
                      "; code=$?; if [ $code -gt 1 ]; then exit $code; fi; if [ $code -eq 0 ]; then result=0; fi; ")) overlays)) "exit $result")])
    ;; Disk records for visiting paths are replaced by the appended live snapshots.
    (start-project-job! "*Grep*" command (if literal? 'literal-grep 'grep) directory sources temporary
      (string-append (if literal? "literal " "regexp ") pattern))))
(define (project-job-key! key)
  (and (hashtable-contains? project-job-locations active-document)
    (case key [(#\return)
      (let ([entry (assv (- (cursor-row) 2) (hashtable-ref project-job-locations active-document '()))])
        (unless entry (error 'compilation "This line has no file:line location")) (visit-source! (vector-ref (cdr entry) 0))) #t]
      [else #f])))
(define (install-job-commands!)
  (register-command! "compile" "Run a noninteractive shell build command asynchronously in the project."
    (lambda () (begin-prompt! "Compile command: " (lambda (command) (project-command! command 'build)) #f project-command-history)))
  (register-command! "project-test" "Run a noninteractive shell test command asynchronously in the project."
    (lambda () (begin-prompt! "Test command: " (lambda (command) (project-command! command 'test)) #f project-command-history)))
  (register-command! "cancel-project-job" "Cancel active project commands and their process groups." cancel-project-jobs!)
  (register-command! "grep" "Search a project with a ripgrep regular expression, including unsaved visiting text."
    (lambda () (begin-prompt! "Grep regexp: " (lambda (pattern) (grep-project! pattern #f)) #f '())))
  (register-command! "rgrep" "Recursively search project text with a regular expression."
    (lambda () (begin-prompt! "Recursive grep regexp: " (lambda (pattern) (grep-project! pattern #f)) #f '())))
  (register-command! "grep-literal" "Run an asynchronous literal project search."
    (lambda () (begin-prompt! "Grep literal: " (lambda (pattern) (grep-project! pattern #t)) #f '())))
  (set! project-keymap (cons '(#\G . "grep") (cons '(#\t . "project-test") (cons '(#\b . "compile")
    (filter (lambda (entry) (not (memv (car entry) '(#\G #\t #\b)))) project-keymap))))))
