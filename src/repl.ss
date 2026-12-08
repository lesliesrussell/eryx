;; The REPL is a normal named buffer with a protected transcript and live input.
(define-state repl-input-starts (make-eq-hashtable))
(define-state repl-output-target #f)
(define-state repl-awaiting? #f)
(define-state repl-history-position -1)
(define-state repl-capturing-output? #f)
(define (repl-buffer?) (string=? (document-name active-document) "*scheme*"))
(define (repl-append! document text)
  (let* ([old-end (string-length (document-text document))]
         [followers (if window-root
                        (filter (lambda (window) (and (eq? document (editor-window-document window))
                                                       (= old-end (editor-window-point window))))
                                (window-leaves window-root)) '())])
  (document-text-set! document (string-append (document-text document) text))
  (set-document-point! document (string-length (document-text document)))
  (document-saved-set! document (document-text document))
  (document-undo-set! document '()) (document-redo-set! document '())
  (when (and selected-window (eq? document (editor-window-document selected-window)))
    (editor-window-point-set! selected-window (document-point document)))
  (for-each (lambda (window) (editor-window-point-set! window (document-point document))) followers)))
(define (repl-prompt! document)
  (repl-append! document "> ")
  (hashtable-set! repl-input-starts document (string-length (document-text document)))
  (set! repl-awaiting? #f))
(define (run-scheme!)
  (let ([document (find (lambda (document) (string=? (document-name document) "*scheme*")) documents)])
    (if document (activate-document! document)
        (begin
          (new-document! "*scheme*" "Eryx — Chez Scheme shared environment\n" #f)
          (document-ephemeral-set! active-document #t)
          (repl-prompt! active-document)))))
(define (repl-send-input!)
  (when repl-awaiting? (error 'scheme "Evaluation is paused; resume or cancel it first"))
  (let* ([document active-document] [start (hashtable-ref repl-input-starts document (string-length buffer))]
         [input (substring buffer start (string-length buffer))])
    (set! repl-history (cons input repl-history)) (set! repl-history-position -1)
    (repl-append! document "\n")
    (set! repl-awaiting? #t) (set! repl-output-target document)
    (guard (c [else (repl-append! document (string-append (condition-text c) "\n"))
                   (set! repl-output-target #f) (repl-prompt! document)])
      (evaluate-text! input #f 0 "*scheme*"))))
(define (repl-history-move! direction)
  (unless repl-awaiting?
    (set! repl-history-position (max -1 (min (+ repl-history-position direction) (- (length repl-history) 1))))
    (let ([start (hashtable-ref repl-input-starts active-document (string-length buffer))])
      (replace-range! start (string-length buffer)
        (if (< repl-history-position 0) "" (list-ref repl-history repl-history-position))))))
(define (repl-key! key)
  (cond [(eqv? key #\return) (repl-send-input!) #t]
        [(eqv? key #\newline) (insert! "\n") #t]
        [(eq? key 'meta-p) (repl-history-move! 1) #t]
        [(eq? key 'meta-n) (repl-history-move! -1) #t]
        [(eqv? key #\x01) (move! (max (line-start cursor) (hashtable-ref repl-input-starts active-document 0))) #t]
        [else #f]))
(define (initialize-repl-buffers!)
  (for-each
    (lambda (document)
      (when (and (string=? (document-name document) "*scheme*")
                 (not (hashtable-contains? repl-input-starts document)))
        (document-ephemeral-set! document #t)
        (repl-append! document "\n;; New process; earlier input and output are retained above.\n")
        (repl-prompt! document))) documents))
(define-state runtime-hook-bases (make-eq-hashtable))
(define-state runtime-hook-installed (make-eq-hashtable))
(define-state runtime-hook-layers (make-eq-hashtable))
(define (install-runtime-hook! owner name build)
  (let* ([current (top-level-value name)] [installed (hashtable-ref runtime-hook-installed name #f)]
         [base (if (eq? current installed) (hashtable-ref runtime-hook-bases name current) current)]
         [layers (hashtable-ref runtime-hook-layers name '())]
         [layers (if (assq owner layers)
                     (map (lambda (entry) (if (eq? owner (car entry)) (cons owner build) entry)) layers)
                     (append layers (list (cons owner build))))])
    (hashtable-set! runtime-hook-bases name base)
    (hashtable-set! runtime-hook-layers name layers)
    (let ([wrapped (fold-left (lambda (procedure layer) ((cdr layer) procedure)) base layers)])
      (hashtable-set! runtime-hook-installed name wrapped)
      (set-top-level-value! name wrapped))))
(define (install-repl-hook! name build) (install-runtime-hook! 'repl name build))
(install-repl-hook! 'log-evaluation!
  (lambda (base)
    (lambda (text)
      (base text)
      (when (and repl-capturing-output? repl-output-target (memq repl-output-target documents) (not (string-prefix? "; done" text)))
        (repl-append! repl-output-target (string-append text (if (and (> (string-length text) 0)
                                           (char=? (string-ref text (- (string-length text) 1)) #\newline)) "" "\n")))))))
(install-repl-hook! 'pump-evaluation!
  (lambda (base)
    (lambda (job)
      (let ([result (let ([prior repl-capturing-output?])
                      (dynamic-wind
                        (lambda () (set! repl-capturing-output? #t))
                        (lambda () (base job))
                        (lambda () (set! repl-capturing-output? prior))))])
        (when (and repl-output-target (not active-evaluation))
          (let ([document repl-output-target]) (set! repl-output-target #f) (repl-prompt! document)))
        result))))
(install-repl-hook! 'cancel-evaluation!
  (lambda (base)
    (lambda ()
      (base)
      (when repl-output-target
        (let ([document repl-output-target]) (set! repl-output-target #f)
          (when (memq document documents)
            (repl-append! document "; interrupted\n") (repl-prompt! document)))))))
