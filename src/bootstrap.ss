;; Bootstrap order is also the conservative dependency order for self reload.
(define bootstrap-module-names
  '("model" "runtime-hooks" "text" "core" "buffers" "scheme" "language" "evaluation" "editing" "commands" "eryx" "repl"
    "project" "macros" "reload" "debugger" "session" "terminal" "display" "windows" "performance" "structural" "discovery" "changes" "diagnostics" "workbench" "ui" "piece-display" "gutter" "safety" "completion" "jobs" "directory" "resilience" "modes" "customization" "inspect-ui" "polish" "workflows" "live-tests" "project-replace" "git" "recovery-dashboard" "extensions" "themes" "live-change" "live-development" "components" "minibuffer" "project-index" "theme-browser" "buffer-diff" "change-impact" "live-versions" "workspaces" "package-lock" "bindings" "binding-project" "edit-batch" "semantic" "positions" "motion" "text-commands" "rectangles" "window-tools" "advice" "restrictions" "lsp" "lsp-features" "query-replace" "minibuffer-stack" "bookmarks" "regexp" "writing" "display-rules" "mouse" "decorations" "lsp-decorations" "directory-operations" "process-work" "async-workflows" "async-clipboard" "checkpoint"))
(for-each (lambda (name) (load (string-append root "/src/" name ".ss"))) bootstrap-module-names)
(install-workbench-commands!)
(finalize-mode-defaults!)
(when capture-editor-defaults! (capture-editor-defaults!))
(initialize-reload-modules! root bootstrap-module-names)
(unless active-document (new-document! "*scratch*" "" #f))
