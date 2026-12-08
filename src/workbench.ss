(define-state macro-last-evaluation #f)
(define (workbench-mode-status)
  (string-append (if macro-recording? " [recording]" "")
                 (if macro-play-vector " [macro]" "")
                 (if (module-reload-work?) " [reload]" "")
                 (if (project-check-running?) " [checking]" "")
                 (if (and (top-level-bound? 'jobs-running?) (jobs-running?)) " [job]" "")))
(define (install-workbench-commands!)
  (install-project-commands!) (install-macro-commands!)
  (install-reload-commands!) (install-debugger-commands!)
  (install-structural-commands!) (install-discovery-commands!)
  (install-change-commands!) (install-project-diagnostic-commands!)
  (when (top-level-bound? 'install-daily-commands!) (install-daily-commands!))
  (when (top-level-bound? 'install-custom-editor-commands!) (install-custom-editor-commands!))
  (when (top-level-bound? 'install-development-workflows!) (install-development-workflows!))
  (when (top-level-bound? 'install-theme-commands!) (install-theme-commands!))
  (when (top-level-bound? 'install-live-development-commands!) (install-live-development-commands!))
  (when (top-level-bound? 'install-component-commands!) (install-component-commands!) (install-minibuffer-commands!) (install-project-index-commands!) (install-theme-browser-commands!))
  (when (top-level-bound? 'install-buffer-diff-commands!) (install-buffer-diff-commands!) (install-change-impact-commands!) (install-live-version-commands!) (install-workspace-commands!) (install-package-lock-commands!))
  (when (top-level-bound? 'install-semantic-commands!) (install-semantic-commands!)))
(define (service-workbench!)
  (when (top-level-bound? 'service-semantic-project!) (service-semantic-project!))
  (when (top-level-bound? 'service-project-index!) (service-project-index!))
  (when (top-level-bound? 'service-live-change!) (service-live-change!))
  (when (top-level-bound? 'service-live-tests!) (service-live-tests!))
  (when (top-level-bound? 'service-extension-operation!) (service-extension-operation!))
  (when (top-level-bound? 'service-project-jobs!) (service-project-jobs!))
  (service-module-reload!)
  (service-project-check!)
  (service-debugger-evaluation!)
  (when (and macro-play-vector (not (eq? macro-last-evaluation last-evaluation-job)))
    (set! macro-last-evaluation last-evaluation-job)
    (when (and last-evaluation-job (eq? (evaluation-job-state last-evaluation-job) 'failed))
      (finish-macro-playback! "Keyboard macro stopped after evaluation failed"))))
(define (workbench-key! key)
  (cond [(and (pair? key) (eq? (car key) 'mouse) (top-level-bound? 'handle-mouse!)) (handle-mouse! key) #t]
        [(and (top-level-bound? 'scoped-key!) (scoped-key! key)) #t]
        [(discovery-key! key) #t]
        [(and (buffer-derived-mode? 'inspection) (top-level-bound? 'editor-inspector-key!) (editor-inspector-key! key)) #t]
        [(and (buffer-derived-mode? 'customization) (top-level-bound? 'customization-key!) (customization-key! key)) #t]
        [(and (not prefix-pending?) (buffer-derived-mode? 'preview) (top-level-bound? 'evaluation-preview-key!) (evaluation-preview-key! key)) #t]
        [(and (not prefix-pending?) (buffer-derived-mode? 'directory) (top-level-bound? 'directory-key!) (directory-key! key)) #t]
        [(and (not prefix-pending?) (buffer-derived-mode? 'completion) (top-level-bound? 'completion-key!) (completion-key! key)) #t]
        [(and (not prefix-pending?) (buffer-derived-mode? 'compilation) (top-level-bound? 'project-job-key!) (project-job-key! key)) #t]
        [(and (not prefix-pending?) (buffer-derived-mode? 'grep) (project-result-key! key)) #t]
        [(and (not prefix-pending?) (buffer-derived-mode? 'debugger) (debugger-key! key)) #t]
        [else #f]))
