(define-state mouse-drag #f)
(define-state mouse-last-click #f)
(define-state context-menu-rows (make-weak-eq-hashtable))
(define (cancel-mouse-drag!)
  (when (and mouse-drag (eq? (vector-ref mouse-drag 0) 'selection)) (detach-marker! (vector-ref mouse-drag 1)))
  (set! mouse-drag #f))
(define (mouse-source-position window x y)
  (let* ([rectangle (assq window (window-rectangles))] [view (hashtable-ref window-screen-rows window #f)]
         [row (- y (caddr rectangle))])
    (and view (<= 0 row) (< row (vector-length (vector-ref view 0)))
      (let* ([visible (vector-ref (vector-ref view 0) row)] [entry (vector-ref (vector-ref view 2) (vector-ref visible 0))]
             [column (+ (vector-ref visible 2) (max 0 (- x (cadr rectangle) (vector-ref view 1))))])
        (+ (vector-ref entry 1)
          (let loop ([clusters (line-entry-clusters entry)])
            (if (null? clusters) (string-length (vector-ref entry 0))
              (if (< column (+ (vector-ref (car clusters) 4) (vector-ref (car clusters) 3))) (vector-ref (car clusters) 0)
                  (loop (cdr clusters))))))))))
(define (scroll-window-lines! window count)
  (let* ([rectangle (assq window (window-rectangles))] [view (hashtable-ref window-screen-rows window #f)]
         [document (editor-window-document window)] [entries (and view (vector-ref view 2))]
         [body (max 1 (- (list-ref rectangle 4) 1))])
    (when entries
      (let* ([low (line-index-row entries (point-min document))] [high (line-index-row entries (point-max document))]
             [start (max low (min (max low (- (+ high 1) body)) (+ (editor-window-start window) count)))]
             [point (if (eq? window selected-window) cursor (editor-window-point window))] [row (line-index-row entries point)]
             [new-row (max start (min row (+ start body -1)))]
             [point (if (= new-row row) point (vector-ref (vector-ref entries new-row) 1))])
        (editor-window-start-set! window start) (editor-window-point-set! window point)
        (when (eq? window selected-window) (set! scroll-row start) (move! point))))))
(define (show-context-menu!)
  (let* ([source active-document] [table (document-table source)] [point cursor] [mark selection-anchor]
         [names (append '("describe-mode" "describe-symbol-at-point" "find-definition" "find-references")
           (if (selection-range) '("kill-ring-save" "copy-to-register") '())
           (if (buffer-read-only? source) '() '("yank" "undo" "redo" "fill-paragraph" "comment-region")))]
         [text (string-append "Eryx context menu\nRET runs action; q dismisses\n"
           (apply string-append (map (lambda (name) (string-append name "\n")) names)))])
    (workflow-popup! "*Context Menu*" text 'context-menu (line-position text 3))
    (hashtable-set! context-menu-rows active-document (vector source table point mark (list->vector names)))))
(define (context-menu-choose!)
  (let* ([context (hashtable-ref context-menu-rows active-document #f)] [row (- (cursor-row) 2)])
    (unless (and context (<= 0 row) (< row (vector-length (vector-ref context 4)))) (error 'menu "Move to an action row"))
    (unless (and (memq (vector-ref context 0) documents) (eq? (document-table (vector-ref context 0)) (vector-ref context 1)))
      (error 'menu "Source changed; open a fresh context menu"))
    (quit-window!) (activate-document! (vector-ref context 0)) (move! (vector-ref context 2)) (set! selection-anchor (vector-ref context 3))
    (run-eryx-command! (vector-ref (vector-ref context 4) row))))
(define (mouse-click-source! window x y shift?)
  (select-window! window)
  (let ([previous cursor])
    (let ([position (mouse-source-position window x y)])
      (when position
        (when (top-level-bound? 'record-ui-inspection!) (record-ui-inspection! window
          (let ([rectangle (assq window (window-rectangles))] [view (hashtable-ref window-screen-rows window #f)])
            (if (and view (< (- x (cadr rectangle)) (vector-ref view 1))) 'gutter 'source))))
        (if shift? (unless selection-anchor (set! selection-anchor previous)) (set! selection-anchor #f))
        (move! position)
        (let* ([time (current-time 'time-monotonic)] [now (+ (* 1000000000 (time-second time)) (time-nanosecond time))]
               [count (if (and mouse-last-click (eq? window (vector-ref mouse-last-click 0)) (= position (vector-ref mouse-last-click 1))
                 (< (- now (vector-ref mouse-last-click 2)) 400000000)) (+ 1 (modulo (vector-ref mouse-last-click 3) 3)) 1)])
          (set! mouse-last-click (vector window position now count))
          (case count
            [(2) (when (and (< cursor (point-max)) (word-constituent? (string-ref buffer cursor)))
              (let ([end (forward-word-position cursor)] [start (backward-word-position (+ cursor 1))])
                (move! end) (push-mark! start #t)))]
            [(3) (let ([start (max (point-min) (line-start cursor))] [end (min (point-max) (+ 1 (line-end cursor)))])
              (move! end) (push-mark! start #t))]))
        (cancel-mouse-drag!)
        (set! mouse-drag (vector 'selection (make-marker active-document (or selection-anchor position)) window))
        (when (and (not shift?) (exists buffer-derived-mode?
          '(compilation grep directory completion inspection live-tests project-replace git-status git-diff recovery-dashboard extensions problems
            live-change theme-browser buffer-diff live-versions rename bookmarks language-diagnostics language-actions language-edits)))
          (cancel-mouse-drag!) (handle-key! #\return))))))
(define (dispatch-mouse-event! event)
  (let* ([button (cadr event)] [x (- (caddr event) 1)] [y (- (cadddr event) 1)] [release? (list-ref event 4)]
         [rectangles (window-rectangles)]
         [rectangle (find (lambda (rectangle) (and (<= (cadr rectangle) x) (< x (+ (cadr rectangle) (list-ref rectangle 3)))
           (<= (caddr rectangle) y) (< y (+ (caddr rectangle) (list-ref rectangle 4))))) rectangles)]
         [divider (find (lambda (rectangle) (and (= x (+ (cadr rectangle) (list-ref rectangle 3)))
           (<= (caddr rectangle) y) (< y (+ (caddr rectangle) (list-ref rectangle 4))))) rectangles)])
    (cond
      [(not (= 0 (bitwise-and button 64))) (when rectangle (scroll-window-lines! (car rectangle) (if (= 0 (bitwise-and button 1)) -3 3)))]
      [release? (cancel-mouse-drag!)]
      [(not (= 0 (bitwise-and button 32)))
        (when mouse-drag
          (case (vector-ref mouse-drag 0)
            [(selection) (let ([marker (vector-ref mouse-drag 1)] [window (vector-ref mouse-drag 2)])
              (when (and (marker-live? marker) rectangle (eq? window (car rectangle)))
                (select-window! window)
                (let ([point (mouse-source-position window x y)]) (when point (set! selection-anchor (text-marker-position marker)) (move! point)))))]
            [(right below) (let* ([axis (vector-ref mouse-drag 0)] [position (if (eq? axis 'right) x y)] [previous (vector-ref mouse-drag 2)])
              (select-window! (vector-ref mouse-drag 1))
              (guard (condition [else (message! (condition-text condition))])
                (parameterize ([restoring-window-configuration? #t]) (resize-window! axis (- position previous))) (vector-set! mouse-drag 2 position)))]))]
      [(= 2 (bitwise-and button 3)) (when rectangle (select-window! (car rectangle))
        (let ([position (mouse-source-position selected-window x y)]) (when position (move! position))) (show-context-menu!))]
      [(= 0 (bitwise-and button 3))
        (set! prefix-pending? #f) (set! universal-argument #f)
        (cond [divider (cancel-mouse-drag!) (select-window! (car divider)) (record-window-configuration!)
          (set! mouse-drag (vector 'right selected-window x))]
          [(and rectangle (= y (- (+ (caddr rectangle) (list-ref rectangle 4)) 1)))
            (select-window! (car rectangle))
            (when (top-level-bound? 'record-ui-inspection!) (record-ui-inspection! selected-window 'mode-line))
            (when (< (+ (caddr rectangle) (list-ref rectangle 4)) (- screen-rows 1))
              (cancel-mouse-drag!) (record-window-configuration!) (set! mouse-drag (vector 'below selected-window y)))]
          [rectangle (mouse-click-source! (car rectangle) x y (not (= 0 (bitwise-and button 4))))])])) #t)
(define (install-mouse-commands!)
  (workflow-mode! 'context-menu "Context Menu" '(((#\return) . "context-menu-choose")))
  (register-command! "context-menu" "Open the keyboard-accessible contextual action menu." show-context-menu!)
  (register-command! "context-menu-choose" "Run this action against its reviewed source context." context-menu-choose!))
