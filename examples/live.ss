;; Open this file with ./eryx examples/live.ss
;; Press M-x eval-buffer RET to evaluate it, then type ! to see the new key binding.
;; C-x C-e evaluates the expression immediately before point.

(define editor-accent "\x1b;[35m")

(set! handle-key!
  (let ([previous handle-key!])
    (lambda (key)
      (if (eqv? key #\!)
          (insert! ";; Changed from inside the running editor!\n")
          (previous key)))))

(message! "Live code installed: purple mode line; ! inserts a message")
