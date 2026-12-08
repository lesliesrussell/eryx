;; Reload groups retain installed values, not deep copies of mutable objects.
(define-state reload-change-history '())
(define-state active-reload-change #f)
(define-state next-reload-change-id 1)
(define reload-registry-names '(commands keymap prefix-keymap help-keymap scheme-keymap project-keymap project-goto-keymap))
(define (binding-value-state name)
  (if (top-level-bound? name) (cons #t (top-level-value name)) (cons #f #f)))
(define (same-binding-state? a b) (and (eq? (car a) (car b)) (or (not (car a)) (eq? (cdr a) (cdr b)))))
(define (begin-reload-change! plan)
  (let ([names (unique-module-symbols (append reload-registry-names
                  (apply append (map (lambda (item) (vector-ref item 2)) plan))))])
    ;; id, status, before, changes, module baselines, source locations
    (set! active-reload-change
      (vector next-reload-change-id 'running
        (map (lambda (name) (cons name (binding-value-state name))) names) '()
        (map (lambda (item) (let ([module (vector-ref item 0)])
                             (list module (eryx-module-loaded-text module) (eryx-module-definitions module)))) plan)
        definition-locations))
    (set! next-reload-change-id (+ next-reload-change-id 1))))
(define (finish-reload-change! state)
  (when active-reload-change
    (let* ([group active-reload-change]
           [changes (filter-map (lambda (entry)
                       (let ([after (binding-value-state (car entry))])
                         (and (not (same-binding-state? (cdr entry) after)) (list (car entry) (cdr entry) after))))
                     (vector-ref group 2))])
      (vector-set! group 1 state) (vector-set! group 3 changes)
      (set! reload-change-history (cons group (if (> (length reload-change-history) 19)
                                               (list-head reload-change-history 19) reload-change-history)))
      (set! active-reload-change #f))))
(define (reload-change-group id)
  (or (find (lambda (group) (= (vector-ref group 0) id)) reload-change-history)
      (error 'reload-change "Unknown reload change group" id)))
(define (change-value-summary state)
  (if (not (car state)) "<unbound or syntax>"
      (let ([port (open-output-string)])
        (parameterize ([print-level 2] [print-length 5] [print-graph #t]) (write (cdr state) port))
        (cell-slice (safe-text (get-output-string port)) 0 160))))
(define (show-reload-changes!)
  (popup-text! "*Reload Changes*"
    (string-append "Eryx reload change groups\nM-x restore-reload-change restores a group's previous bindings.\n"
      "New bindings remain; mutations inside objects and external effects remain.\n\n"
      (apply string-append (map (lambda (group)
        (string-append (format "Group ~a: ~a\n" (vector-ref group 0) (vector-ref group 1))
          (apply string-append (map (lambda (change)
            (format "  ~a: ~a\n    Before: ~a\n    After:  ~a\n" (car change)
              (if (car (cadr change)) "previous binding available" "new binding (retained on restore)")
              (change-value-summary (cadr change)) (change-value-summary (caddr change))))
            (vector-ref group 3))))) reload-change-history)))))
(define (restore-reload-change! id) (restore-change-group! (reload-change-group id) "reload"))
(define (restore-change-group! group kind)
  (when (or active-evaluation (module-reload-work?)) (error 'restore-reload "Finish or cancel evaluation first"))
  (let* ([id (vector-ref group 0)] [changes (vector-ref group 3)]
         [restorable (filter (lambda (change) (car (cadr change))) changes)])
    (when (eq? (vector-ref group 1) 'restored) (error 'restore-reload "Group is already restored" id))
    ;; Validate the entire set before changing any bindings.
    (for-each (lambda (change)
                (unless (same-binding-state? (binding-value-state (car change)) (caddr change))
                  (error 'restore-reload "Binding changed since this reload; no bindings restored" (car change)))) restorable)
    (for-each (lambda (change)
                (set-top-level-value! (car change) (cdr (cadr change)))
                (set! definition-locations (filter (lambda (entry) (not (eq? (car entry) (car change)))) definition-locations))
                (let ([previous (assq (car change) (vector-ref group 5))])
                  (when previous (set! definition-locations (cons previous definition-locations))))) restorable)
    (for-each (lambda (entry)
                (eryx-module-loaded-text-set! (car entry) (cadr entry))
                (eryx-module-definitions-set! (car entry) (caddr entry))) (vector-ref group 4))
    (vector-set! group 1 'restored)
    (message! (format "Restored ~a bindings from ~a group ~a; new bindings and side effects remain" (length restorable) kind id))))
(define (install-change-commands!)
  (register-command! "show-reload-changes" "Inspect grouped reload definitions and command/keymap changes." show-reload-changes!)
  (register-command! "restore-reload-change" "Restore a reload group's prior bindings, checking later changes first."
    (lambda () (begin-prompt! "Restore reload group: "
      (lambda (text) (let ([id (string->number text)])
                       (unless (and id (integer? id)) (error 'restore-reload "Enter a group number"))
                       (restore-reload-change! id)))
      (map (lambda (group) (number->string (vector-ref group 0))) reload-change-history) '()))))
