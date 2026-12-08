# Eryx runtime and extension contract

Eryx and user code share Chez's interaction environment. Editing source, evaluating
source, saving files and restoring live bindings are four separate operations.
An edit or rename does not evaluate or save source. Sessions preserve editor data;
they do not serialize the live heap.

## Canonical boundaries

| Responsibility | Authoritative API and implementation |
| --- | --- |
| Text and grouped undo | `replace-range!`, `with-edit-group!`, `undo!`; `core.ss`, `text.ss`, `model.ss` |
| Commands and keys | `register-command!`, `bind-key!`, `bind-mode-key!`; `commands.ss`, `modes.ss`, `customization.ss` |
| Owned hooks and UI | `add-editor-hook!`, `register-ui-provider!`, `define-buffer-view!`; `components.ss` |
| Runtime procedure composition | `install-runtime-hook! owner name builder`; `repl.ss` |
| Source reading and locations | `read-source`, `visit-source!`; `language.ss` |
| Binding identity | `prepare-binding-unit`, `walk-binding-unit!`; `bindings.ss` |
| Import/export edges and capture | `link-binding-project!`, `binding-project-edits`; `binding-project.ss` |
| Rename interaction and analysis scheduling | `request-binding-rename!`, `service-semantic-project!`; `semantic.ss` |
| Multi-buffer mutation | `apply-edit-batch!`, `undo-edit-batch!`; `edit-batch.ss` |
| External long-running commands | `project-command! command kind`; `jobs.ss`, `scripts/job.py` |
| Evaluation and tests | `evaluate-text!`, `run-live-tests!`; `evaluation.ss`, `live-tests.ss` |

The binding model supplies local completion and local definition navigation
through their original canonical entry points. Semantic references have a separate
command from the lexical project index. Rename and literal replacement share one
mutation/rollback protocol. Adding another wrapper for these operations should
not be necessary.

Use named registration APIs for extensions: ownership allows disabling a package
without removing a later user override. Runtime hook installation is keyed by
owner and target and replaces that owner's layer on reload. A builder accepts
the preceding procedure and returns its replacement. Do not capture an old global
procedure in an ad hoc wrapper that accumulates on every reload.

`define-state` preserves an existing value. Nongenerative record identities must
remain compatible across reloads; changing a record layout requires a new identity
and an explicit migration. The bootstrap order and conservative reload chain are
not a semantic dependency graph. Source caches use document table identity and
retained source snapshots; a source location may refer to old evaluated text.

## Protected recovery kernel

`run-editor!` in `ui.ss` captures its initial reader, execution-budget procedure,
condition formatting/logging and default renderer/handler. It also retains recovery
copies of commands, keymaps and prompt/evaluation cancellation callbacks. This
keeps broken live replacements from disabling emergency recovery. Some recovery
copies refresh through `capture-editor-defaults!`; rebinding a global does not
replace every lexical capture in the running loop. Recovery restores UI defaults
and preserves buffers. It does not roll back the shared heap.

Prefer UI providers, commands, modes and named hooks for ordinary customization.
Directly replacing the event loop or recovery procedures requires restarting the
loop to replace its captures.

## Responsiveness and blocking-I/O audit

Chez engines bound Scheme execution fuel, not wall-clock time in an OS call.
Rendering, key handlers and provider callbacks use the hook budget. Evaluation,
tests, module reload, project indexing and binding analysis are serviced in slices
outside that hook engine because Chez engines cannot nest. Project binding
analysis has a slice limit, checks reviewed input snapshots and can be cancelled
with C-g. Analysis errors discard its pending engine rather than retrying a broken
operation on each idle tick. Workspace switches also cancel it.

| Blocking boundary | Current behavior / intended use |
| --- | --- |
| Arbitrary `system`, port reads and FFI in evaluated code | Can block the shared thread. Fuel and C-g cannot preempt a foreign call. Use `project-command!` for external commands. |
| Compiler/tests/grep jobs | Supervised subprocess; incremental nonblocking output reads, output cap, cancellation and historical report on restart. |
| Git, diff, package hashing (`workflow-run`) | Synchronous subprocesses. Intended for finite local operations; slow executables or filesystems can stall input. |
| Project enumeration and source reads | Filesystem work can block despite sliced Scheme parsing. Avoid slow remote trees. |
| Clipboard (`pbcopy`/`pbpaste`) | Synchronous OS boundary; internal clipboard avoids this dependency. |
| Save/session/autosave/recovery | Synchronous, conflict-checked local filesystem operations; atomic rename protects complete contents, not latency. |
| Terminal setup/restore | Synchronous `stty` and tty operations are part of entering/leaving the protected loop. |

This is an explicit limitation of a shared native Chez image. Tests isolate editor
state; they are not a security sandbox. Binding rollback restores eligible existing
values and owned registrations; syntax, newly introduced names, object mutations,
external effects and FFI cannot be generally undone.

## Parity foundation additions

`positions.ss` owns tracked markers; canonical document range/whole-text changes
adjust them. `edit-batch.ss` snapshots marker positions during failure rollback.
`restrictions.ss` keeps absolute accessible bounds, while `decorations.ss` owns
source-range display metadata. Text, restrictions and decorations remain distinct;
see [the implementation guide](PARITY-PROGRESS.md) for supported semantics.

`lsp.ss` owns versioned requests, coordinate conversion and server lifecycle;
`lsp-features.ss` adapts results to existing completion/source/edit buffers, and
`lsp-decorations.ss` adapts diagnostic/token/hint/fold ranges. The Python framing
supervisor performs nonblocking external stdio and bounded data conversion; server
responses are read as data, never evaluated. The client follows the explicitly
supported subset of the [LSP 3.17 specification](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/).

`regexp.ss` uses a supervised background job for potentially expensive pattern
matching. Its Python worker has source/match/time caps and an explicit regexp
subset. Filesystem mailbox operations and project snapshot enumeration still
cross synchronous local filesystem boundaries. Neither this transport nor Chez
fuel makes arbitrary user FFI/I/O preemptible.
