(define-state replacement-plan #f) ; query replacement file snapshots match rows state
(define-state replacement-history '())
(define-state replacement-next-id 1)
(define (replacement-preview! query replacement)
  (when (string=? query "") (error 'replace "Search text must not be empty"))
  (let* ([directory (project-root)]
         [paths (map (lambda (path) (absolute-path (string-append directory "/" path))) (project-files))]
         [files '()] [matches '()])
    (for-each (lambda (path)
      (unless (or (file-directory? path) (file-symbolic-link? path) (project-path? path (absolute-path state-directory)))
        (let* ([document (workflow-document path)] [disk (read-text-file path)] [text (if document (document-text document) disk)])
          (unless (string-find text (string #\nul) 0)
            (let ([hits (text-search-hits path (cons document text) query)])
              (when (pair? hits)
                (set! files (append files (list (vector path document text disk))))
                (set! matches (append matches (map (lambda (hit) (vector hit #t)) hits))))))))) paths)
    (set! replacement-plan (vector query replacement files (list->vector matches) 'preview))
    (show-replacement-preview!)))
(define (show-replacement-preview!)
  (unless replacement-plan (error 'replace "No project replacement preview"))
  (let* ([rows (vector-ref replacement-plan 3)]
         [text (string-append
           (format "Project replacement ~s → ~s (~a)\nSPC toggles match; f toggles file; a selects all; U clears; x applies; RET visits; q dismisses\n"
             (vector-ref replacement-plan 0) (vector-ref replacement-plan 1) (vector-ref replacement-plan 4))
           (apply string-append (map (lambda (entry)
             (let* ([hit (vector-ref entry 0)] [location (vector-ref hit 0)])
               (format "[~a] ~a:~a:~a: ~a\n" (if (vector-ref entry 1) "x" " ")
                 (safe-text (project-display-path (location-path location))) (vector-ref hit 1) (vector-ref hit 2) (safe-text (vector-ref hit 3)))))
             (vector->list rows))))])
    (workflow-popup! "*Project Replace*" text 'project-replace (line-position text 3))))
(define (replacement-row)
  (unless replacement-plan (error 'replace "No replacement preview"))
  (let* ([rows (vector-ref replacement-plan 3)] [index (- (cursor-row) 2)])
    (unless (<= 0 index (- (vector-length rows) 1)) (error 'replace "No match on this line")) (vector-ref rows index)))
(define (apply-project-replacement!)
  (unless (and replacement-plan (eq? (vector-ref replacement-plan 4) 'preview)) (error 'replace "Create a fresh preview before applying"))
  (let* ([selected (filter (lambda (entry) (vector-ref entry 1)) (vector->list (vector-ref replacement-plan 3)))]
         [paths (delete-duplicates (map (lambda (entry) (location-path (vector-ref (vector-ref entry 0) 0))) selected))]
         [targets (map (lambda (path)
           (let ([file (find (lambda (file) (string=? path (vector-ref file 0))) (vector-ref replacement-plan 2))])
             (make-edit-target (vector-ref file 1) path (vector-ref file 2) (vector-ref file 3) #t
               (map (lambda (entry) (let ([location (vector-ref (vector-ref entry 0) 0)])
                 (list (location-start location) (location-end location) (vector-ref replacement-plan 1))))
                 (filter (lambda (entry) (string=? path (location-path (vector-ref (vector-ref entry 0) 0)))) selected))))) paths)]
         [result (apply-edit-batch! targets)])
    (set! replacement-history (cons (vector replacement-next-id (vector-ref result 0) 'applied)
      (if (> (length replacement-history) 19) (list-head replacement-history 19) replacement-history)))
    (set! replacement-next-id (+ replacement-next-id 1))
    (vector-set! replacement-plan 4 'applied) (show-replacement-preview!)
    (message! (format "Replaced ~a matches in ~a buffers; files stay unsaved. undo-project-replace undoes the batch." (vector-ref result 1) (length paths)))))
(define (undo-project-replacement!)
  (let ([group (find (lambda (group) (eq? (vector-ref group 2) 'applied)) replacement-history)])
    (unless group (error 'replace "No applied replacement batch"))
    (undo-edit-batch! (vector-ref group 1)) (vector-set! group 2 'undone)
    (message! "Undid project replacement batch; disk files are unchanged")))
(define (install-project-replace-commands!)
  (workflow-mode! 'project-replace "Project Replace"
    '(((#\space) . "project-replace-toggle") ((#\f) . "project-replace-toggle-file") ((#\a) . "project-replace-select-all")
      ((#\U) . "project-replace-clear") ((#\x) . "project-replace-apply") ((#\return) . "project-replace-visit")
      ((#\n) . "mode-next-row") ((#\p) . "mode-previous-row")))
  (register-command! "project-replace" "Preview literal replacement across project files and unsaved visiting text."
    (lambda () (begin-prompt! "Replace project text: "
      (lambda (query) (begin-prompt! "Replace with: " (lambda (replacement) (replacement-preview! query replacement)) #f '())) #f '())))
  (register-command! "project-replace-toggle" "Select or deselect the match on this line."
    (lambda () (let ([row (replacement-row)] [point cursor]) (vector-set! row 1 (not (vector-ref row 1))) (show-replacement-preview!) (move! point))))
  (register-command! "project-replace-toggle-file" "Select or deselect every match in this file."
    (lambda () (let* ([row (replacement-row)] [path (location-path (vector-ref (vector-ref row 0) 0))] [selected? (not (vector-ref row 1))] [point cursor])
      (vector-for-each (lambda (entry) (when (string=? path (location-path (vector-ref (vector-ref entry 0) 0))) (vector-set! entry 1 selected?))) (vector-ref replacement-plan 3))
      (show-replacement-preview!) (move! point))))
  (register-command! "project-replace-select-all" "Select every previewed match." (lambda () (vector-for-each (lambda (row) (vector-set! row 1 #t)) (vector-ref replacement-plan 3)) (show-replacement-preview!)))
  (register-command! "project-replace-clear" "Deselect every previewed match." (lambda () (vector-for-each (lambda (row) (vector-set! row 1 #f)) (vector-ref replacement-plan 3)) (show-replacement-preview!)))
  (register-command! "project-replace-visit" "Visit the selected match snapshot." (lambda () (visit-source! (vector-ref (vector-ref (replacement-row) 0) 0))))
  (register-command! "project-replace-apply" "Apply selected matches as one undo group per buffer." apply-project-replacement!)
  (register-command! "undo-project-replace" "Undo the last batch across buffers after checking later changes." undo-project-replacement!)
  (set! project-keymap (cons '(#\R . "project-replace") (remp (lambda (entry) (eqv? (car entry) #\R)) project-keymap))))
