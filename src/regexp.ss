;; Regexp evaluation runs in a supervised subprocess so pathological patterns
;; cannot block the editor's shared Chez thread.
(define-state regexp-work #f) ; job,document,table,pattern,replacement,kind,result,low,high,state
(define (cancel-regexp-work!)
  (when regexp-work
    (let ([job (vector-ref regexp-work 0)])
      (when (memq (project-job-state job) '(running cancelling))
        (project-job-state-set! job 'cancelling) (native-signal (project-job-pid job) 15)))
    (set! regexp-work #f)))
(define (start-regexp-work! pattern replacement kind)
  (cancel-regexp-work!)
  (when query-replace-session (finish-query-replace!))
  (let* ([directory (absolute-path (job-directory!))] [input (string-append directory "/regexp.json")] [output (string-append directory "/regexp.scm")]
         [region (selection-range)] [low (point-min)] [high (point-max)]
         [start (cond [(memq kind '(occur backward)) low] [region (car region)] [else cursor])]
         [stop (if (and region (memq kind '(query replace))) (cdr region) high)]
         [document active-document] [table (document-table document)]
         [request (json-text (list (cons "text" buffer) (cons "pattern" pattern) (cons "replacement" replacement)
           (cons "wordExtra" (buffer-local-value 'word-characters document "_"))
           (cons "low" low) (cons "high" high) (cons "start" start) (cons "stop" stop)))])
    (when (> (bytevector-length (string->utf8 request)) 16777216) (error 'regexp "Source exceeds the regexp worker limit"))
    (atomic-write! input request)
    (let* ([command (string-append "python3 " (shell-quote (absolute-path (string-append root "/scripts/text_regexp.py"))) " " (shell-quote input) " " (shell-quote output))]
           [job (start-project-job! "*Regexp Work*" command 'background (project-root) '() directory "Regexp snapshot worker")])
      (set! regexp-work (vector job document table pattern replacement kind output low high 'pending cursor selection-anchor selected-window))
      (message! "Searching regexp in a cancellable worker; C-g cancels"))))
(define (regexp-work-ready?)
  (and regexp-work (eq? (vector-ref regexp-work 9) 'pending)
    (or (file-exists? (vector-ref regexp-work 6)) (not (memq (project-job-state (vector-ref regexp-work 0)) '(running cancelling))))))
(define (show-regexp-results!)
  (unless (and regexp-work (file-exists? (vector-ref regexp-work 6))) (error 'regexp "No completed regexp work"))
  (let* ([work regexp-work] [document (vector-ref work 1)] [data (read-state-datum (vector-ref work 6))]
         [error-message (json-get data "error")] [matches (json-get data "matches" '#())])
    (set! regexp-work #f)
    (when error-message (error 'regexp error-message))
    (unless (and (memq document documents) (eq? (document-table document) (vector-ref work 2))
      (= (point-min document) (vector-ref work 7)) (= (point-max document) (vector-ref work 8)))
      (error 'regexp "Source or restriction changed during regexp search; try again"))
    (let ([origin (vector-ref work 10)])
      (activate-document! document)
      (let ([ranges (map (lambda (match) (list (json-get match "start") (json-get match "end") (json-get match "replacement"))) (vector->list matches))])
        (case (vector-ref work 5)
          [(query) (start-query-replace-ranges! (vector-ref work 3) (vector-ref work 4) ranges)]
          [(replace) (local-text-batch! ranges) (message! (format "Replaced ~a regexp matches" (length ranges)))]
          [(occur) (show-project-results! "*Occur*" (format "Regexp occurrences of ~s" (vector-ref work 3))
            (map (lambda (span) (make-project-hit (or (document-path document) (document-name document))
              (cons document (document-text document)) (car span) (cadr span))) ranges))]
          [(forward backward)
            (let* ([choices (if (eq? (vector-ref work 5) 'backward) (reverse (filter (lambda (span) (< (car span) origin)) ranges)) ranges)]
                   [match (and (pair? choices) (car choices))])
              (unless match (error 'regexp "No regexp match"))
              (set! search-highlight (cons (car match) (cadr match)))
              (move! (if (eq? (vector-ref work 5) 'backward) (car match) (cadr match))) (message! "Regexp match"))])))))
(define (service-regexp-work!)
  (when (regexp-work-ready?)
    (let ([work regexp-work])
      (if (not (file-exists? (vector-ref work 6)))
          (begin (set! regexp-work #f) (message! "Regexp worker exited without a result; see *Regexp Work*"))
          (begin (vector-set! work 9 'ready)
            (if (and (eq? active-document (vector-ref work 1)) (not prompt-label) (= cursor (vector-ref work 10))
                     (equal? selection-anchor (vector-ref work 11)) (eq? selected-window (vector-ref work 12)))
                (guard (condition [else (report-error! condition)]) (show-regexp-results!))
                (message! "Regexp result ready; show-regexp-results visits it")))))))
(define (install-regexp-commands!)
  (register-command! "query-replace-regexp" "Find supported regexp matches asynchronously, then review each expanded replacement."
    (lambda () (read-replacement! (lambda (pattern replacement) (start-regexp-work! pattern replacement 'query)))))
  (register-command! "replace-regexp" "Replace supported regexp matches as one group after a background snapshot search."
    (lambda () (read-replacement! (lambda (pattern replacement) (start-regexp-work! pattern replacement 'replace)))))
  (register-command! "occur-regexp" "Show supported regexp matches in a navigable occurrence buffer."
    (lambda () (begin-prompt! "Occur regexp: " (lambda (pattern) (start-regexp-work! pattern "" 'occur)) #f '())))
  (register-command! "re-search-forward" "Search forward using the bounded regexp worker."
    (lambda () (begin-prompt! "Regexp forward: " (lambda (pattern) (start-regexp-work! pattern "" 'forward)) #f '())))
  (register-command! "re-search-backward" "Search backward using the bounded regexp worker."
    (lambda () (begin-prompt! "Regexp backward: " (lambda (pattern) (start-regexp-work! pattern "" 'backward)) #f '())))
  (register-command! "show-regexp-results" "Visit completed regexp work after switching away from its source." show-regexp-results!))
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(regexp-work))))
