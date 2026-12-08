;; Tracked character positions are shared by navigation and asynchronous tooling.
(define-record-type text-marker
  (nongenerative eryx-text-marker-v1)
  (fields (mutable document) (mutable position) (mutable advancing)))
(define-state document-markers (make-weak-eq-hashtable))
(define-state document-current-marks (make-weak-eq-hashtable))
(define-state document-mark-rings (make-weak-eq-hashtable))
(define-state global-mark-ring '())
(define-state editor-registers '())
(define mark-ring-limit 32)
(define (make-marker document position . advancing)
  (unless (and (memq document documents) (integer? position) (<= 0 position (document-length document)))
    (error 'marker "Invalid buffer position" position))
  (let ([marker (make-text-marker document position (and (pair? advancing) (car advancing)))])
    (let ([table (or (hashtable-ref document-markers document #f)
                     (let ([table (make-weak-eq-hashtable)]) (hashtable-set! document-markers document table) table))])
      (hashtable-set! table marker #t)) marker))
(define (marker-live? marker) (and (text-marker? marker) (memq (text-marker-document marker) documents) #t))
(define (detach-marker! marker) (text-marker-document-set! marker #f))
(define (detach-document-markers! document)
  (let ([table (hashtable-ref document-markers document #f)])
    (when table (vector-for-each detach-marker! (hashtable-keys table))))
  (hashtable-delete! document-markers document)
  (hashtable-delete! document-current-marks document)
  (hashtable-delete! document-mark-rings document)
  (set! global-mark-ring (filter marker-live? global-mark-ring))
  (when (top-level-bound? 'document-restrictions) (hashtable-delete! document-restrictions document)))
(define (document-marker-snapshot document)
  (let ([table (hashtable-ref document-markers document #f)])
    (if table (map (lambda (marker) (cons marker (text-marker-position marker))) (vector->list (hashtable-keys table))) '())))
(define (restore-marker-snapshot! snapshot)
  (for-each (lambda (entry) (text-marker-position-set! (car entry) (cdr entry))) snapshot))
(define (track-document-range-change! document start end inserted)
  (let ([table (hashtable-ref document-markers document #f)] [delta (- inserted (- end start))])
    (when (top-level-bound? 'text-decorations-changed!) (text-decorations-changed! document))
    (when table
      (vector-for-each (lambda (marker)
        (when (eq? document (text-marker-document marker))
          (let ([position (text-marker-position marker)])
            (text-marker-position-set! marker
              (cond [(< position start) position]
                    [(> position end) (+ position delta)]
                    [(and (= position end) (> end start)) (+ start inserted)]
                    [(text-marker-advancing marker) (+ start inserted)]
                    [else start]))))) (hashtable-keys table)))))
(define (track-document-text-change! document old new)
  (let* ([a (string-length old)] [b (string-length new)]
         [start (let loop ([i 0]) (if (and (< i a) (< i b) (char=? (string-ref old i) (string-ref new i))) (loop (+ i 1)) i))]
         [suffix (let loop ([i 0]) (if (and (< i (- a start)) (< i (- b start))
           (char=? (string-ref old (- a i 1)) (string-ref new (- b i 1)))) (loop (+ i 1)) i))])
    (track-document-range-change! document start (- a suffix) (- b suffix start))))
(define (bounded-marks marks)
  (let ([marks (filter marker-live? marks)]) (if (> (length marks) mark-ring-limit) (list-head marks mark-ring-limit) marks)))
(define (push-mark! position activate?)
  (let ([old (hashtable-ref document-current-marks active-document #f)] [marker (make-marker active-document position)])
    (when (and old (marker-live? old))
      (hashtable-set! document-mark-rings active-document
        (bounded-marks (cons old (hashtable-ref document-mark-rings active-document '())))))
    (hashtable-set! document-current-marks active-document marker)
    (set! global-mark-ring (bounded-marks (cons marker global-mark-ring)))
    (when activate? (set! selection-anchor position)) marker))
(define (exchange-point-and-mark!)
  (let ([marker (hashtable-ref document-current-marks active-document #f)] [point cursor])
    (unless (or selection-anchor (and marker (marker-live? marker))) (error 'mark "No mark in this buffer"))
    (move! (or selection-anchor (text-marker-position marker)))
    (set! selection-anchor point)
    (hashtable-set! document-current-marks active-document (make-marker active-document point))))
(define (pop-mark!)
  (let* ([ring (bounded-marks (hashtable-ref document-mark-rings active-document '()))]
         [old (hashtable-ref document-current-marks active-document #f)])
    (unless (pair? ring) (error 'mark "Mark ring is empty"))
    (hashtable-set! document-mark-rings active-document (append (cdr ring) (if (and old (marker-live? old)) (list old) '())))
    (hashtable-set! document-current-marks active-document (car ring))
    (move! (text-marker-position (car ring))) (set! selection-anchor #f)))
(define (pop-global-mark!)
  (set! global-mark-ring (bounded-marks global-mark-ring))
  (unless (pair? global-mark-ring) (error 'mark "Global mark ring is empty"))
  (let ([marker (car global-mark-ring)])
    (set! global-mark-ring (append (cdr global-mark-ring) (list marker)))
    (activate-document! (text-marker-document marker)) (move! (text-marker-position marker)) (set! selection-anchor #f)))
(define (set-register! name kind value)
  (set! editor-registers (cons (cons name (cons kind value)) (remp (lambda (entry) (equal? name (car entry))) editor-registers))))
(define (get-register name kind)
  (let ([entry (assoc name editor-registers)])
    (unless (and entry (eq? kind (cadr entry))) (error 'register "Register has another type or is empty" name)) (cddr entry)))
(define (jump-to-register! name)
  (let ([entry (assoc name editor-registers)])
    (unless entry (error 'register "Register is empty" name))
    (case (cadr entry)
      [(position) (let ([marker (cddr entry)])
        (unless (marker-live? marker) (error 'register "Register buffer was killed"))
        (push-mark! cursor #f) (activate-document! (text-marker-document marker)) (move! (text-marker-position marker)))]
      [(window) (record-window-configuration!) (restore-window-configuration! (cddr entry))]
      [else (error 'register "Register does not contain a position or window configuration" name)])))
(define (insert-register! name)
  (let ([entry (assoc name editor-registers)])
    (unless entry (error 'register "Register is empty" name))
    (case (cadr entry)
      [(text) (with-edit-group! (lambda () (insert! (cddr entry))))]
      [(number) (insert! (number->string (cddr entry)))]
      [(rectangle) (let ([old rectangle-kill-ring])
        (dynamic-wind (lambda () (set! rectangle-kill-ring (cddr entry))) yank-rectangle! (lambda () (set! rectangle-kill-ring old))))]
      [else (error 'register "Use jump-to-register for position and window registers")]))
  (message! "Inserted register"))
(define (read-register! label action) (begin-prompt! label action #f '()))
(define (install-position-commands!)
  (register-command! "exchange-point-and-mark" "Exchange point and the tracked mark, activating the region." exchange-point-and-mark!)
  (register-command! "pop-to-mark-command" "Cycle through this buffer's tracked mark ring." pop-mark!)
  (register-command! "pop-global-mark" "Cycle through live tracked marks across buffers." pop-global-mark!)
  (register-command! "point-to-register" "Store point in a named position register."
    (lambda () (read-register! "Point to register: " (lambda (name) (set-register! name 'position (make-marker active-document cursor))))))
  (register-command! "jump-to-register" "Visit a tracked position register." (lambda () (read-register! "Jump to register: " jump-to-register!)))
  (register-command! "copy-to-register" "Copy the active region to a text register."
    (lambda () (let ([region (selection-range)]) (unless region (error 'register "No active region"))
      (let ([text (substring buffer (car region) (cdr region))]) (read-register! "Copy to register: " (lambda (name) (set-register! name 'text text)))))))
  (register-command! "insert-register" "Insert a text, number or rectangle register as one undoable edit."
    (lambda () (read-register! "Insert register: " insert-register!)))
  (register-command! "number-to-register" "Store the prefix argument, or zero, in a number register."
    (lambda () (let ([number (or (current-prefix-argument) 0)]) (read-register! "Number to register: " (lambda (name) (set-register! name 'number number))))))
  (register-command! "increment-register" "Add the numeric prefix to a number register."
    (lambda () (let ([number (prefix-numeric-value)]) (read-register! "Increment register: " (lambda (name) (set-register! name 'number (+ number (get-register name 'number))))))))
  (register-command! "copy-rectangle-to-register" "Copy selected display columns to a rectangle register."
    (lambda () (let* ([spec (rectangle-spec)] [rows (rectangle-texts spec (rectangle-rows spec))])
      (read-register! "Rectangle to register: " (lambda (name) (set-register! name 'rectangle rows))))))
  (register-command! "window-configuration-to-register" "Store the current window tree, selection, points and scroll positions."
    (lambda () (let ([configuration (capture-window-configuration)]) (read-register! "Window configuration to register: " (lambda (name) (set-register! name 'window configuration))))))
  (register-command! "list-registers" "Inspect named register types and retained values."
    (lambda () (workflow-popup! "*Registers*" (string-append "Eryx registers\n"
      (apply string-append (map (lambda (entry) (format "~s  ~a\n" (car entry) (cadr entry))) editor-registers))) 'special)))
  (for-each (lambda (entry) (bind-global-key-sequence! (list #\x18 #\r (car entry)) (cdr entry)))
    '((#\space . "point-to-register") (#\j . "jump-to-register") (#\s . "copy-to-register") (#\i . "insert-register")
      (#\n . "number-to-register") (#\+ . "increment-register") (#\r . "copy-rectangle-to-register") (#\w . "window-configuration-to-register")
      (#\k . "kill-rectangle") (#\y . "yank-rectangle") (#\o . "open-rectangle") (#\c . "clear-rectangle") (#\t . "string-rectangle")))
  (bind-prefix-key! #\x18 "exchange-point-and-mark")
  (bind-key! 'control-meta-space "mark-sexp"))
(set! workflow-workspace-names (unique-module-symbols (append workflow-workspace-names '(global-mark-ring editor-registers))))

(set! workspace-state-names (unique-module-symbols (append workspace-state-names '(global-mark-ring))))
