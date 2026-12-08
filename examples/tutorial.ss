;; Welcome to Eryx. This is an editable Scheme buffer.
;; C-h t returns here. C-g cancels; C-x C-c exits.
;; C-x C-f visits a file; C-x C-s saves; C-x b switches buffers.
;; C-x 2 splits below; C-x 3 splits beside; C-x o changes window.
;; C-x 1 keeps this window. C-/ undoes your last edit.
;; M-x searches commands by name or words from their documentation.
;; C-h a searches help; C-h k describes a key; a prefix followed by C-h
;; lists its bindings. Try C-x p C-h for project commands.

;; 1. Evaluate this definition with point inside it using C-M-x,
;;    or select M-x eval-expression. Eryx and your code share Chez.
(define (tutorial-double n)
  (* n 2))

;; 2. On tutorial-double, try M-. (definition), M-, (back), M-?
;;    (lexical project references), C-c h (signature), M-x live-symbol.
(tutorial-double 21)

;; 3. Place point on b below. Try M-x raise-sexp, then undo.
;;    Try wrap-sexp, splice-sexp, forward-slurp-sexp and forward-barf-sexp.
;;    Structural commands validate Scheme before applying one undo group.
'(a (b c))

;; 4. Try M-x indent-sexp or C-M-q on the next expression, then undo.
(let ([n 21])
(+ n
n))

;; 5. M-x run-test-buffer registers and runs these checks.
;;    The entire tutorial is valid Scheme. You can also select just the
;;    definition and test below and use M-x eval-region, then run-live-tests.
;;    RET on a failure visits its retained source.
(define (tutorial-increment n) (+ n 1))
(define-editor-test "tutorial increment"
  (check-editor! "increment" (tutorial-increment 4) 5))

;; 6. In a new Scheme buffer, write:
;;      (define (tutorial-increment n) (+ n 2))
;;    M-x preview-live-change, review the bindings and selected tests,
;;    then press e. The failing test restores the previous procedure.
;;    Select tests with SPC. C-g cancels and restores owned replacements.
;;    New bindings, mutations inside objects and external effects remain.

;; 7. M-x show-problems combines evaluation errors, test failures, parse
;;    checks, compiler locations and search results. M-g n / M-g p visit
;;    them. Inside a grep or compiler report, navigation uses that report.

;; 8. M-x load-theme: midnight, paper or terminal. M-x customize-face
;;    changes foreground/background colors. M-x persist-theme stages
;;    the palette; review-customizations and save-customizations write it.
;;    Nothing in this tutorial saves or stages your source automatically.
