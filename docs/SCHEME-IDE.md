# Scheme IDE workflows

[Documentation home](INDEX.md) · [Command quick reference](COMMANDS.md)

## Evaluate and inspect

Use **C-x C-e** for the expression ending at point, **C-M-x** for the enclosing
top-level form, or **C-c C-b** for the whole buffer. **C-c C-z** opens the
shared REPL. The source buffer, REPL, and editor commands see the same live
bindings. Use **M-x inspect-binding** to inspect a value.

If evaluation raises an error, run **M-x jump-error** to visit the retained
source location. **M-x debug-last-error** opens captured stack frames.
Use **n/p** to move between frames, **RET** to visit source, and **i** to
inspect a local when Chez has retained it. A long computation can pause
when it uses its evaluation budget. Use **C-g** to cancel or
**M-x resume-evaluation** to continue. Effects already performed can remain.

## Use local completion and Scheme-langserver

Tab indents leading whitespace and completes identifiers elsewhere. Eryx
can complete local bindings and names in the live Chez image. With a ready
Scheme language server, it can also use server completions. An empty response
falls back to Eryx's local Scheme completion.

Install [scheme-langserver](https://www.type-inference.io/doc/build-and-startup.html)
separately, then open a Scheme file and run **M-x scheme-lsp-start**.
**M-x list-language-servers** shows whether the server is ready. Use
**M-x lsp-hover** for documentation and **M-x lsp-diagnostics** for current
diagnostics. To start it when you visit Scheme files, add this to
**M-x edit-init**, save, and run **M-x reload-init**:

```scheme
(set! scheme-language-server-auto-start? #t)
```

Without a server, **M-.** and **M-,** jump to a definition and back.
**M-x project-find-symbol** helps find definitions across files in the current
project. See the [project reference](../README.md#projects-and-results) for how
Eryx chooses a project root.

## Define a command you can also call from source

```scheme
(define (greet-editor)
  (message! "Hello from Chez."))

(register-command! "greet-editor" "Show a greeting in the echo area." greet-editor)
```

Evaluate both forms. Use **M-x greet-editor** to invoke the registered command,
or `(greet-editor)` to call the Scheme procedure. Registering a command adds a
string to the live command registry. Defining the procedure gives Scheme code
a binding to call.

The registry also works from Scheme source. In `(execute-command! "greet-ed")`,
place point before the closing quote and press Tab. With point on the completed
name, **C-h .** or **M-x lsp-hover** shows the registered help.

## Refactor with a preview

1. Put point on the Scheme binding and run **M-x rename-binding**.
2. Enter the new name. In the rename preview, press **d** to inspect the
   proposed diff or **RET** to visit the selected occurrence.
3. Press **x** to apply the reviewed edits to buffers. Press **u** in the
   preview to undo the batch. Review and save affected buffers separately.

Eryx checks for changed inputs and name capture. Its analysis has limits
around macro-generated bindings, and it refuses unsupported or ambiguous
changes. Rename updates source text. To test the new bindings, evaluate the
changed code first.

## Run tests in the live editor

Open `examples/tests.ss` and run **M-x run-test-buffer** to evaluate its test
registrations and run them. **M-x run-live-tests** reruns registered tests
against the current live image. Test editing state is temporary. Arbitrary
Scheme side effects can still affect the running process or external files.

For a change to the editor itself, **M-x preview-live-change** shows the
bindings and registrations it expects to touch. Review the selected tests
and press **e** to evaluate and test. See the
[live change reference](../README.md#changing-eryx-with-tests) for what Eryx
can restore when a change fails.
