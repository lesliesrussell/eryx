;; A window displays a buffer; each window retains its own point and start.
(define-record-type editor-window
  (nongenerative eryx-window-v1)
  (fields (mutable document) (mutable point) (mutable start) (mutable previous)))
(define-state window-root #f)
(define-state selected-window #f)
(define-state buffer-mru '())
(define (window-leaves tree)
  (if (editor-window? tree) (list tree)
      (append (window-leaves (caddr tree)) (window-leaves (cadddr tree)))))
(define (ensure-windows!)
  (when (or (not window-root) (not selected-window)
            (not (memq selected-window (window-leaves window-root)))
            (not (memq (editor-window-document selected-window) documents)))
    (set! selected-window (make-editor-window active-document cursor scroll-row #f))
    (set! window-root selected-window))
  (unless (eq? (editor-window-document selected-window) active-document)
    (editor-window-previous-set! selected-window (editor-window-document selected-window))
    (editor-window-document-set! selected-window active-document))
  (set! buffer-mru (filter (lambda (document) (memq document documents)) buffer-mru)))
(define (remember-window!)
  (ensure-windows!)
  (editor-window-point-set! selected-window cursor)
  (editor-window-start-set! selected-window scroll-row))
(define (activate-document! document)
  (unless (memq document documents) (error 'buffer "Buffer is not live"))
  (ensure-windows!)
  (when (and (top-level-bound? 'window-dedicated?) (window-dedicated? selected-window)
             (not (eq? document (editor-window-document selected-window))))
    (error 'buffer "Selected window is dedicated; remove its dedication before switching buffers"))
  (remember-window!)
  (end-edit-group!)
  (unless (eq? document active-document)
    (editor-window-previous-set! selected-window active-document))
  (set! active-document document)
  (editor-window-document-set! selected-window document)
  (editor-window-point-set! selected-window cursor)
  (editor-window-start-set! selected-window scroll-row)
  (set! buffer-mru (cons document (remq document buffer-mru)))
  (set! evaluation-highlight #f)
  (when (top-level-bound? 'language-services-visit-buffer!) (language-services-visit-buffer! document)))
(define (select-window! window)
  (remember-window!)
  (set! selected-window window)
  (set! active-document (editor-window-document window))
  (set! cursor (editor-window-point window))
  (set! scroll-row (editor-window-start window))
  (end-edit-group!))
(define (replace-window-tree tree target replacement)
  (cond [(eq? tree target) replacement] [(editor-window? tree) tree]
        [else (list (car tree) (cadr tree)
                    (replace-window-tree (caddr tree) target replacement)
                    (replace-window-tree (cadddr tree) target replacement))]))
(define (window-rectangles)
  (ensure-windows!)
  (let walk ([tree window-root] [x 0] [y 0] [width screen-columns] [height (- screen-rows 1)])
    (if (editor-window? tree) (list (list tree x y width height))
        (if (eq? (car tree) 'below)
            (let ([first (max 1 (min (- height 1) (inexact->exact (floor (* height (cadr tree))))))])
              (append (walk (caddr tree) x y width first)
                      (walk (cadddr tree) x (+ y first) width (max 0 (- height first)))))
            (let ([first (max 1 (min (- width 2) (inexact->exact (floor (* (- width 1) (cadr tree))))))])
              (append (walk (caddr tree) x y first height)
                      (walk (cadddr tree) (+ x first 1) y (max 0 (- width first 1)) height)))))))
(define (split-window! axis)
  (remember-window!)
  (let* ([rectangle (assq selected-window (window-rectangles))]
         [width (list-ref rectangle 3)] [height (list-ref rectangle 4)])
    (when (if (eq? axis 'below) (< height 6) (< width 41))
      (error 'split-window "Window is too small to split"))
    (when (top-level-bound? 'record-window-configuration!) (record-window-configuration!))
    (let ([new (make-editor-window active-document cursor scroll-row #f)])
      (set! window-root (replace-window-tree window-root selected-window (list axis 1/2 selected-window new)))
      new)))
(define (other-window! count)
  (ensure-windows!)
  (let* ([windows (window-leaves window-root)]
         [index (let loop ([rest windows] [i 0]) (if (eq? (car rest) selected-window) i (loop (cdr rest) (+ i 1))))])
    (select-window! (list-ref windows (modulo (+ index count) (length windows))))))
(define (remove-window-tree tree target)
  (cond [(eq? tree target) #f] [(editor-window? tree) tree]
        [else (let ([a (remove-window-tree (caddr tree) target)] [b (remove-window-tree (cadddr tree) target)])
                (cond [(not a) b] [(not b) a] [else (list (car tree) (cadr tree) a b)]))]))
(define (delete-window!)
  (ensure-windows!)
  (when (editor-window? window-root) (error 'delete-window "Cannot delete the only window"))
  (when (top-level-bound? 'record-window-configuration!) (record-window-configuration!))
  (let ([old selected-window] [next (car (remq selected-window (window-leaves window-root)))])
    (select-window! next)
    (set! window-root (remove-window-tree window-root old))))
(define (delete-other-windows!) (remember-window!)
  (when (and (not (editor-window? window-root)) (top-level-bound? 'record-window-configuration!)) (record-window-configuration!))
  (set! window-root selected-window))
(define (display-buffer! document)
  ;; Show help and auxiliary buffers without stealing the selected window.
  (ensure-windows!)
  (or (and (top-level-bound? 'display-buffer-by-rule!) (display-buffer-by-rule! document))
  (let* ([existing (find (lambda (window) (eq? document (editor-window-document window))) (window-leaves window-root))]
         [other (find (lambda (window) (and (not (eq? window selected-window))
            (or (not (top-level-bound? 'window-dedicated?)) (not (window-dedicated? window))))) (window-leaves window-root))]
         [target (or existing other
                     (guard (c [else #f]) (split-window! 'below)))])
    (if target
        (begin
          (unless (eq? target selected-window)
            (editor-window-previous-set! target (editor-window-document target))
            (editor-window-document-set! target document)
            (editor-window-point-set! target (document-point document))
            (editor-window-start-set! target 0))
          target)
        (begin (activate-document! document) selected-window)))))
(define (quit-window!)
  (ensure-windows!)
  (when (top-level-bound? 'window-dedications) (hashtable-delete! window-dedications selected-window))
  (let ([previous (editor-window-previous selected-window)])
    (cond [(not (editor-window? window-root)) (delete-window!)]
          [(and previous (memq previous documents)) (activate-document! previous)]
          [else (activate-document! (or (find (lambda (document) (not (eq? document active-document))) documents)
                                       active-document))])))
(define (buffer-mode-name document)
  (cond [(string=? (document-name document) "*scheme*") "Scheme REPL"]
        [(string=? (document-name document) "*Help*") "Help"]
        [(string=? (document-name document) "*Buffer List*") "Buffer Menu"]
        [(string=? (document-name document) "*Completions*") "Completion List"]
        [(or (document-path document) (string=? (document-name document) "*scratch*")) "Scheme"]
        [else "Fundamental"]))
(define (ansi-plain text)
  (let ([port (open-output-string)] [n (string-length text)])
    (let loop ([i 0])
      (when (< i n)
        (if (and (char=? (string-ref text i) #\esc) (< (+ i 1) n) (char=? (string-ref text (+ i 1)) #\[))
            (let skip ([j (+ i 2)])
              (when (< j n)
                (if (<= 64 (char->integer (string-ref text j)) 126) (loop (+ j 1)) (skip (+ j 1)))))
            (begin (display (string-ref text i) port) (loop (+ i 1))))))
    (get-output-string port)))
(define (render-windows-frame!)
  (remember-window!)
  (when (exists (lambda (rectangle) (or (< (list-ref rectangle 3) 11) (< (list-ref rectangle 4) 3))) (window-rectangles))
    (delete-other-windows!))
  (let ([segments (make-vector (- screen-rows 1) '())]
        [original active-document] [original-point cursor] [original-scroll scroll-row]
        [cursor-row-result 1] [cursor-column-result 1])
    (define (segment! y x width text)
      (when (and (<= 0 y) (< y (vector-length segments)) (> width 0))
        (vector-set! segments y (cons (list x width text) (vector-ref segments y)))))
    (dynamic-wind
      (lambda () (void))
      (lambda ()
        (for-each
          (lambda (rectangle)
            (let* ([window (car rectangle)] [x (cadr rectangle)] [y (caddr rectangle)]
                   [width (list-ref rectangle 3)] [height (list-ref rectangle 4)]
                   [document (editor-window-document window)] [selected? (eq? window selected-window)]
                   [saved-point (document-point document)] [saved-start (document-scroll document)])
              (when (and (> width 0) (> height 0))
                (dynamic-wind
                  (lambda ()
                    (set! active-document document)
                    (unless selected? (set! cursor (editor-window-point window)) (set! scroll-row (editor-window-start window))))
                  (lambda ()
                    (let* ([body (max 0 (- height 1))]
                           [view (window-source-view window document width body selected?)]
                           [row (vector-ref view 1)] [column (vector-ref view 2)])
                      (do ([i 0 (+ i 1)]) [(= i body)]
                        (segment! (+ y i) x width (vector-ref (vector-ref view 0) i)))
                      (let* ([label (cell-slice (editor-mode-line document selected? row column (format "~a ~a  ~a:~a  (~a)~a"
                                                   (cond [(buffer-read-only? document) "-%%-"] [(dirty?) "-**-"] [else "-:--"])
                                                   (document-name document)
                                                   (+ row 1) (+ column 1) (buffer-mode-name document)
                                                   (if selected?
                                                       (string-append (workbench-mode-status)
                                                         (if (and active-evaluation (not (module-reload-work?))) " [eval paused]" "")) ""))) 0 width)]
                             [padding (make-string (max 0 (- width (text-cell-width label))) #\space)])
                        (segment! (+ y height -1) x width
                          (string-append (theme-style (if selected? 'mode-line 'inactive-mode-line)) (if (eq? current-theme 'terminal) (buffer-local-value 'editor-accent document editor-accent) "") label padding "\x1b;[0m")))
                      (when selected?
                        (set! cursor-row-result (+ y 1 (vector-ref view 3)))
                        (set! cursor-column-result (+ x 1 (vector-ref view 4))))))
                  (lambda ()
                    (unless selected? (document-point-set! document saved-point) (document-scroll-set! document saved-start)))))))
          (window-rectangles)))
      (lambda () (set! active-document original) (set! cursor original-point)
                  (set! scroll-row (editor-window-start selected-window))))
    (let ([frame (make-vector screen-rows "")])
      (do ([i 0 (+ i 1)]) [(= i (vector-length segments))]
        (let ([out (open-output-string)])
          (let loop ([rest (sort (lambda (a b) (< (car a) (car b))) (vector-ref segments i))] [column 0])
            (unless (null? rest)
              (let* ([part (car rest)] [x (car part)] [width (cadr part)] [text (caddr part)])
                (when (> x column) (display (make-string (- x column) #\│) out))
                (display text out)
                (display (make-string (max 0 (- width (text-cell-width (ansi-plain text)))) #\space) out)
                (loop (cdr rest) (+ x width)))))
          (vector-set! frame i (get-output-string out))))
      (let* ([text (if prompt-label (string-append prompt-label prompt-text) (editor-message-text (or (prefix-hint) status)))]
             [point (if prompt-label (text-cell-width (string-append prompt-label (substring prompt-text 0 prompt-point))) 0)]
             [offset (max 0 (- point (- screen-columns 1)))])
        (vector-set! frame (- screen-rows 1) (string-append (theme-style 'message) (cell-slice (safe-text text) offset screen-columns)))
        (values frame (if prompt-label screen-rows cursor-row-result)
                      (if prompt-label (+ 1 (- point offset)) cursor-column-result))))))
(define viewport-width (make-parameter 80))

(define (window-session-data kept)
  (if (null? kept) #f
      (begin
        (remember-window!)
        (let encode ([tree window-root])
          (if (editor-window? tree)
              (let ([index (let loop ([rest kept] [i 0])
                             (cond [(null? rest) 0] [(eq? (car rest) (editor-window-document tree)) i]
                                   [else (loop (cdr rest) (+ i 1))]))])
                (list 'leaf index (editor-window-point tree) (editor-window-start tree) (eq? tree selected-window)))
              (list (car tree) (cadr tree) (encode (caddr tree)) (encode (cadddr tree))))))))
(define (valid-window-session? data count)
  (define (valid? tree depth)
    (and (< depth 16) (list? tree)
         (cond [(and (= (length tree) 5) (eq? (car tree) 'leaf))
                (and (integer? (cadr tree)) (<= 0 (cadr tree)) (< (cadr tree) count)
                     (integer? (caddr tree)) (>= (caddr tree) 0)
                     (integer? (cadddr tree)) (>= (cadddr tree) 0) (boolean? (list-ref tree 4)))]
               [(and (= (length tree) 4) (memq (car tree) '(below right)))
                (and (real? (cadr tree)) (< 0 (cadr tree) 1)
                     (valid? (caddr tree) (+ depth 1)) (valid? (cadddr tree) (+ depth 1)))]
               [else #f])))
  (or (not data) (valid? data 0)))
(define (restore-window-session! data restored)
  (if (not data) (begin (set! window-root #f) (ensure-windows!))
      (let ([chosen #f])
        (set! chosen #f)
        (set! window-root
          (let decode ([tree data])
            (if (eq? (car tree) 'leaf)
                (let* ([document (list-ref restored (cadr tree))]
                       [window (make-editor-window document (min (caddr tree) (string-length (document-text document))) (cadddr tree) #f)])
                  (when (list-ref tree 4) (set! chosen window)) window)
                (list (car tree) (cadr tree) (decode (caddr tree)) (decode (cadddr tree))))))
        (set! selected-window (or chosen (car (window-leaves window-root))))
        (set! active-document (editor-window-document selected-window))
        (set! cursor (editor-window-point selected-window))
        (set! scroll-row (editor-window-start selected-window)))))

(define (adjust-window-points! document old new . context)
  (when (and window-root (exists (lambda (window) (and (eq? document (editor-window-document window))
                                                       (not (eq? window selected-window)))) (window-leaves window-root)))
    (let* ([old-length (string-length old)] [new-length (string-length new)]
           [edit (and (pair? context) (car context))]
           [start (if edit (vector-ref edit 1) (let loop ([i 0])
                    (if (and (< i old-length) (< i new-length) (char=? (string-ref old i) (string-ref new i)))
                        (loop (+ i 1)) i)))]
           [suffix (if edit (- old-length (vector-ref edit 2)) (let loop ([n 0])
                     (if (and (< n (- old-length start)) (< n (- new-length start))
                              (char=? (string-ref old (- old-length n 1)) (string-ref new (- new-length n 1))))
                         (loop (+ n 1)) n)))]
           [end (- old-length suffix)] [delta (- new-length old-length)]
           [newlines (lambda (text a b)
                       (let loop ([i a] [count 0])
                         (if (= i b) count (loop (+ i 1) (+ count (if (char=? (string-ref text i) #\newline) 1 0))))))]
           [row (newlines old 0 start)]
           [row-delta (- (newlines new start (- new-length suffix)) (newlines old start end))])
      (for-each
        (lambda (window)
          (when (and (eq? document (editor-window-document window)) (not (eq? window selected-window)))
            (let ([point (editor-window-point window)])
              (editor-window-point-set! window
                (max 0 (min new-length (cond [(<= point start) point] [(>= point end) (+ point delta)] [else start])))))
            (when (< row (editor-window-start window))
              (editor-window-start-set! window (max 0 (+ (editor-window-start window) row-delta))))))
        (window-leaves window-root)))))
(define (adjust-window-table-points! document old new start end)
  (when window-root
    (let* ([delta (- (piece-table-length new) (piece-table-length old))]
           [others (filter (lambda (window) (and (eq? document (editor-window-document window))
                                                (not (eq? window selected-window)))) (window-leaves window-root))])
      (unless (null? others)
        (let* ([count-lines (lambda (text) (let ([n 0]) (string-for-each (lambda (c) (when (char=? c #\newline) (set! n (+ n 1)))) text) n))]
               [row (count-lines (piece-table-substring old 0 start))]
               [row-delta (- (count-lines (piece-table-substring new start (+ end delta)))
                             (count-lines (piece-table-substring old start end)))])
          (for-each
            (lambda (window)
              (let ([point (editor-window-point window)])
                (editor-window-point-set! window
                  (max 0 (min (piece-table-length new)
                    (cond [(<= point start) point] [(>= point end) (+ point delta)] [else start])))))
              (when (< row (editor-window-start window))
                (editor-window-start-set! window (max 0 (+ (editor-window-start window) row-delta))))) others))))))
