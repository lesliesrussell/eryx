;; Evaluate this buffer to reshape parts of the running Eryx UI.
(register-mode-line-segment! 'characters
  (lambda (context)
    (format "~a chars" (document-length (context-ref context 'document)))))

(register-gutter-marker! 'todo
  (lambda (context)
    (and (string-find (context-ref context 'text) "TODO" 0) "?")))

(define-minor-mode! 'compact "Compact"
  '(((#\x03 #\!) . "show-signature"))
  '((tab-width . 2) (wrap-lines? . #t)))

(add-editor-hook! 'after-save 'compact-saved
  (lambda (event context)
    (message! (format "Compact saved ~a" (document-name (context-ref context 'document)))))
  '(minor compact))

(define-buffer-view! 'buffer-summary "Buffer summary"
  (lambda (context)
    (let ([document (context-ref context 'document)])
      (format "Buffer: ~a\nMode: ~a\nCharacters: ~a\nMinor modes: ~s\n"
        (document-name document) (buffer-mode-name document)
        (document-length document) (enabled-minor-modes document))))
  '())

;; M-x compact-minor-mode toggles this behavior in the current buffer.
;; M-x view-buffer-summary opens the view; g refreshes it; q dismisses it.
;; TODO: This comment receives the custom gutter marker.
;; To remove a provider: (remove-ui-provider! 'mode-line 'characters).
