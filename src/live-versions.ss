;; Version history is process-local because procedures and continuations are live objects.
(define-state accepted-live-changes '()) ; id, change, active/restored, previous retained source
(define-state next-live-version-id 1)
(define-state live-version-rows (make-weak-eq-hashtable))
(define (previous-live-source change)
  (let ([locations (delete-duplicates (filter-map (lambda (entry) (and (caddr entry) (cadr (caddr entry)))) (vector-ref (live-change-ownership change) 7)))])
    (if (null? locations) "; No previous source was retained.\n"
      (apply string-append (map (lambda (location)
        (string-append (substring (location-text location) (location-start location) (location-end location)) "\n")) locations)))))
(install-runtime-hook! 'versions 'service-live-change!
  (lambda (base) (lambda ()
    (let ([change active-live-change]) (base)
      (when (and change (eq? (live-change-state change) 'accepted)
                 (not (exists (lambda (entry) (eq? change (vector-ref entry 1))) accepted-live-changes)))
        (set! accepted-live-changes (cons (vector next-live-version-id change 'active (previous-live-source change))
          (if (> (length accepted-live-changes) 39) (list-head accepted-live-changes 39) accepted-live-changes)))
        (set! next-live-version-id (+ next-live-version-id 1)))))))
(define (live-version id)
  (or (find (lambda (entry) (= id (vector-ref entry 0))) accepted-live-changes) (error 'version "Unknown live version" id)))
(define (show-live-versions!)
  (let* ([text (string-append "Accepted Eryx live versions (this process)\nRET source diff; r restores selected version; g refreshes; q dismisses\n"
           (apply string-append (map (lambda (entry) (let ([change (vector-ref entry 1)])
             (format "~a  ~a  ~a  tests: ~s\n" (vector-ref entry 0) (vector-ref entry 2) (live-change-path change) (live-change-tests change)))) accepted-live-changes)))]
         [document (workflow-popup! "*Live Versions*" text 'live-versions (line-position text 3))])
    (hashtable-set! live-version-rows document (list->vector accepted-live-changes))))
(define (live-version-at-point)
  (let* ([rows (hashtable-ref live-version-rows active-document '#())] [index (- (cursor-row) 2)])
    (unless (<= 0 index (- (vector-length rows) 1)) (error 'version "Move to a version row")) (vector-ref rows index)))
(define (diff-live-version! id)
  (let* ([entry (live-version id)] [change (vector-ref entry 1)])
    (show-buffer-diff! (diff-side (format "Before version ~a" id) (vector-ref entry 3) #f (format "<before-live-version-~a>" id))
      (diff-side (format "Accepted version ~a" id) (live-change-text change) #f (format "<live-version-~a>" id)))))
(define (validate-restored-mode-graph! changes)
  (let ([modes (map (lambda (entry) (cons (car entry) (vector-copy (cdr entry)))) editor-modes)])
    (for-each (lambda (change)
      (case (car change)
        [(editor-modes) (set! modes (append (if (caddr change) (list (cons (cadr change) (vector-copy (cdr (caddr change))))) '())
          (remp (lambda (entry) (eq? (car entry) (cadr change))) modes)))]
        [(mode-field) (let ([entry (assq (caadr change) modes)]) (when entry (vector-set! (cdr entry) (cadadr change) (caddr change))))])) changes)
    (for-each (lambda (entry) (let walk ([name (car entry)] [seen '()])
      (when name (when (memq name seen) (error 'version "Restoration would create a mode inheritance cycle" name))
        (let ([entry (assq name modes)]) (unless entry (error 'version "A retained mode depends on a removed mode" name))
          (walk (vector-ref (cdr entry) 1) (cons name seen)))))) modes)))
(define (call-with-version-restoration! entries procedure)
  (let* ([registries (extension-registry-state)]
         [names (unique-module-symbols (apply append (map (lambda (entry) (map car (vector-ref (live-change-ownership (vector-ref entry 1)) 7))) entries)))]
         [bindings (map (lambda (name) (cons name (binding-value-state name))) names)]
         [locations definition-locations] [modules eryx-modules] [last last-live-change]
         [states (map (lambda (entry) (cons entry (vector-ref entry 2))) entries)] [complete? #f])
    (dynamic-wind (lambda () (void))
      (lambda () (procedure) (set! complete? #t))
      (lambda ()
        (unless complete?
          (for-each (lambda (entry) (set-top-level-value! (car entry) (cdr entry))) registries)
          (for-each (lambda (entry) (when (car (cdr entry)) (set-top-level-value! (car entry) (cdr (cdr entry))))) bindings)
          (set! definition-locations locations) (set! eryx-modules modules) (set! last-live-change last)
          (for-each (lambda (entry) (vector-set! (car entry) 2 (cdr entry))) states)
          (hashtable-clear! display-analyses) (set! previous-frame #f))))))
(define (version-registry-value state change)
  (let* ([registry (car change)] [key (cadr change)] [modes (cdr (assq 'editor-modes state))])
    (case registry
      [(editor-modes) (assq key modes)]
      [(mode-field) (let ([entry (assq (car key) modes)]) (and entry (vector-ref (cdr entry) (cadr key))))]
      [(mode-keys mode-defaults) (let ([entry (assq (car key) modes)]) (and entry (assoc (cadr key) (vector-ref (cdr entry) (if (eq? registry 'mode-keys) 2 3)))))]
      [else (assoc key (cdr (assq registry state)))])))
(define (version-invert-registry! state change)
  (let* ([registry (car change)] [key (cadr change)] [previous (caddr change)] [modes (assq 'editor-modes state)])
    (case registry
      [(editor-modes) (set-cdr! modes (append (if previous (list (cons key (vector-copy (cdr previous)))) '())
                         (remp (lambda (entry) (eq? key (car entry))) (cdr modes))))]
      [(mode-field) (let ([entry (assq (car key) (cdr modes))]) (when entry (vector-set! (cdr entry) (cadr key) previous)))]
      [(mode-keys mode-defaults)
       (let* ([entry (assq (car key) (cdr modes))] [index (if (eq? registry 'mode-keys) 2 3)])
         (when entry (vector-set! (cdr entry) index (append (if previous (list previous) '())
            (remp (lambda (entry) (equal? (car entry) (cadr key))) (vector-ref (cdr entry) index))))))]
      [else (let ([entry (assq registry state)])
        (set-cdr! entry (append (if previous (list previous) '()) (remp (lambda (entry) (equal? key (car entry))) (cdr entry)))))])))
(define (restore-live-version! id)
  (when (or active-evaluation active-live-change extension-operation (module-reload-work?) (live-tests-running?))
    (error 'version "Finish or cancel active development work first"))
  (let* ([target (live-version id)]
         [newer (filter (lambda (entry) (and (> (vector-ref entry 0) id) (eq? (vector-ref entry 2) 'active))) accepted-live-changes)]
         [virtual-registries (extension-registry-state)] [virtual-bindings '()] [restore-order '()])
    (unless (eq? (vector-ref target 2) 'active) (error 'version "This version is on a restored branch; inspect its source and test a new change"))
    ;; Simulate every inverse first, so a conflict anywhere prevents all restoration.
    (for-each (lambda (entry)
      (let ([ownership (live-change-ownership (vector-ref entry 1))])
        (for-each (lambda (change)
          (let* ([key (list (car change) (cadr change))] [current (version-registry-value virtual-registries change)])
            (unless (equal? current (cadddr change)) (error 'version "A registration changed since acceptance; nothing restored" key))
            (version-invert-registry! virtual-registries change)
            (set! restore-order (append restore-order (list change))))) (reverse (vector-ref ownership 6)))
        (for-each (lambda (binding)
          (when (car (cadr binding))
            (let* ([name (car binding)] [virtual (assq name virtual-bindings)] [current (if virtual (cdr virtual) (binding-value-state name))])
              (unless (same-binding-state? current (list-ref binding 3)) (error 'version "A binding changed since acceptance; nothing restored" name))
              (set! virtual-bindings (cons (cons name (cadr binding)) (remp (lambda (entry) (eq? name (car entry))) virtual-bindings))))))
          (vector-ref ownership 7)))) newer)
    (validate-restored-mode-graph! restore-order)
    (call-with-version-restoration! newer (lambda () (for-each (lambda (entry)
      (let* ([change (vector-ref entry 1)] [ownership (live-change-ownership change)]
             [package (make-extension-package 'version "" "" '() '() #f 'enabled (vector-ref ownership 6) (vector-ref ownership 7) '() '())])
        (restore-extension-contributions! package) (vector-set! entry 2 'restored))) newer)))
    (set! last-live-change (vector-ref target 1)) (invalidate-theme!)
    (message! (format "Restored live version ~a across ~a newer accepted changes; new bindings and side effects remain" id (length newer)))))
(define (compare-live-versions! old-id new-id)
  (let ([old (live-version old-id)] [new (live-version new-id)])
    (show-buffer-diff! (diff-side (format "Live version ~a" old-id) (live-change-text (vector-ref old 1)) #f (format "<live-version-~a>" old-id))
      (diff-side (format "Live version ~a" new-id) (live-change-text (vector-ref new 1)) #f (format "<live-version-~a>" new-id)))))
(define (install-live-version-commands!)
  (workflow-mode! 'live-versions "Live Versions" '(((#\return) . "live-version-diff-at-point") ((#\r) . "live-version-restore-at-point")
    ((#\g) . "show-live-versions") ((#\n) . "mode-next-row") ((#\p) . "mode-previous-row")))
  (register-command! "show-live-versions" "List accepted live changes and restored branches from this process." show-live-versions!)
  (register-command! "live-version-diff-at-point" "Compare the selected accepted change with retained previous source." (lambda () (diff-live-version! (vector-ref (live-version-at-point) 0))))
  (register-command! "live-version-restore-at-point" "Restore the selected accepted image version after preflighting every newer replacement."
    (lambda () (let ([id (vector-ref (live-version-at-point) 0)]) (restore-live-version! id) (show-live-versions!))))
  (register-command! "restore-live-version" "Restore an earlier accepted image version, refusing intervening edits."
    (lambda () (begin-prompt! "Restore live version: " (lambda (text)
      (let ([id (string->number text)]) (unless (and id (integer? id)) (error 'version "Enter a version number")) (restore-live-version! id)))
      (map (lambda (entry) (number->string (vector-ref entry 0))) accepted-live-changes) '())))
  (register-command! "compare-live-versions" "Compare the source of two accepted live versions."
    (lambda () (begin-prompt! "Older version: " (lambda (old)
      (begin-prompt! "Newer version: " (lambda (new)
        (let ([a (string->number old)] [b (string->number new)])
          (unless (and a b (integer? a) (integer? b)) (error 'version "Enter version numbers")) (compare-live-versions! a b))) #f '())) #f '()))))
