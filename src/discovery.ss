(define (discovery-map prefix)
  (case prefix [(x) prefix-keymap] [(help) help-keymap] [(scheme) scheme-keymap]
    [(project) project-keymap] [(project-goto) project-goto-keymap] [else keymap]))
(define (discovery-label prefix)
  (case prefix [(x) "C-x"] [(help) "C-h"] [(scheme) "C-c"]
    [(project) "C-x p"] [(project-goto) "M-g"] [else ""]))
(define (command-prefix command)
  (cond [(string=? command "project-prefix") 'project]
        [(string=? command "goto-prefix") 'project-goto] [else #f]))
(define (prefix-hint)
  (and prefix-pending? (symbol? prefix-pending?)
       (memq prefix-pending? '(x help scheme project project-goto))
       (string-append (discovery-label prefix-pending?) "  "
         (apply string-append (map (lambda (entry) (format "~a ~a; " (key-description (car entry)) (cdr entry)))
                                  (discovery-map prefix-pending?))) "C-h: all keys")))
(define (show-prefix-help!)
  (popup-text! "*Help*"
    (string-append (discovery-label prefix-pending?) " prefix bindings (prefix remains active)\n\n"
      (apply string-append
        (map (lambda (entry)
               (let ([command (assoc (cdr entry) commands)])
                 (format "~a ~a  ~a\n    ~a\n" (discovery-label prefix-pending?) (key-description (car entry))
                   (cdr entry) (if command (cadr command) "")))) (discovery-map prefix-pending?))))))
(define (command-bindings name)
  (apply append
    (map (lambda (prefix)
           (filter-map (lambda (entry) (and (string=? name (cdr entry))
             (string-append (discovery-label prefix) (if prefix " " "") (key-description (car entry))))) (discovery-map prefix)))
         '(#f x help scheme project project-goto))))
(define (command-help-text entry)
  (format "~a\n  ~a\n  Keys: ~a\n\n" (car entry) (cadr entry) (command-bindings (car entry))))
(define (describe-command! name)
  (let ([entry (assoc name commands)])
    (unless entry (error 'help "Unknown command" name))
    (popup-text! "*Help*" (command-help-text entry))))
(define (apropos-command! query)
  (let* ([words (filter (lambda (s) (not (string=? s ""))) (split-at-character (string-downcase query) #\space))]
         [matches (sort (lambda (a b) (string<? (car a) (car b)))
                    (filter (lambda (entry)
                      (let ([text (string-downcase (string-append (car entry) " " (cadr entry)))])
                        (for-all (lambda (word) (string-find text word 0)) words))) commands))])
    (popup-text! "*Help*" (string-append (format "Command search: ~a (~a matches)\n\n" query (length matches))
                             (apply string-append (map command-help-text matches))))))
(define (describe-symbol-at-point!)
  (cond [(command-name-at-point) => describe-command!]
        [(identifier-at-point) => describe-function!]
        [else (message! "No Scheme identifier or command name at point")]))
(define (describe-key-event! key)
  (let* ([prefix (if (pair? prefix-pending?) (cdr prefix-pending?) #f)]
         [next (cond [(and (not prefix) (eqv? key #\x18)) 'x]
                     [(and (not prefix) (eqv? key #\x08)) 'help]
                     [(and (not prefix) (eqv? key #\x03)) 'scheme]
                     [else (let ([entry (assoc key (discovery-map prefix))]) (and entry (command-prefix (cdr entry))))])])
    (if next (begin (set! prefix-pending? (cons 'describe next))
                    (message! (string-append "Describe key: " (discovery-label next))))
        (let* ([entry (assoc key (discovery-map prefix))] [command (and entry (assoc (cdr entry) commands))])
          (set! prefix-pending? #f)
          (popup-text! "*Help*" (string-append
            (format "~a~a~a\n\n" (discovery-label prefix) (if prefix " " "") (key-description key))
            (if command (command-help-text command) "This key is unbound.\n")))))))
(define (discovery-key! key)
  (cond [(or (eq? prefix-pending? 'describe-key)
             (and (pair? prefix-pending?) (eq? (car prefix-pending?) 'describe)))
         (if (eqv? key #\x07) (keyboard-quit!) (describe-key-event! key)) #t]
        [(and prefix-pending? (eqv? key #\x08)) (show-prefix-help!) #t]
        [else #f]))
(define (install-discovery-commands!)
  (register-command! "apropos-command" "Search command names and documentation."
    (lambda () (begin-prompt! "Command help search: " apropos-command! #f '())))
  (register-command! "describe-command" "Show documentation and every binding for a command."
    (lambda () (begin-prompt! "Describe command: " describe-command! (map car commands) '())))
  (register-command! "describe-symbol-at-point" "Explain the Scheme binding or editor command at point." describe-symbol-at-point!)
  (set! help-keymap (cons '(#\a . "apropos-command") (cons '(#\. . "describe-symbol-at-point")
    (filter (lambda (entry) (not (memv (car entry) '(#\a #\.)))) help-keymap)))))
