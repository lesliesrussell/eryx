# Eryx continuation handoff

Updated December 8, 2026. The user requested this handoff; no further feature
implementation is requested by this message. The broad editor parity roadmap
remains authorized and unfinished. Start with this file, then
[the capability audit](docs/PARITY.md),
[implementation details and limits](docs/PARITY-PROGRESS.md), and
[the runtime contract](docs/RUNTIME.md).

The previous binding-aware rename handoff is preserved as
[historical acceptance context](docs/HANDOFF-BINDING-RENAME.md).
It is not the current task list.

## Product direction and user preferences

- Eryx is a Chez Scheme editor that can change its own commands, bindings,
  buffers, modes, UI and behavior in the running shared Chez image.
- Follow familiar editor conventions heavily for UI, motion and editing,
  buffers/windows, LSP, hooks and extensibility. Use **Eryx** names in the product.
- Explicit exclusions: Gnus, all mail functionality, and TRAMP.
- Keep a compact, one-line message/minibuffer area beneath the mode line.
  Longer output belongs in ordinary buffers; do not add a permanent output pane.
- **Just is the default task runner.** The Makefile delegates to just recipes,
  keeping both interfaces in parity. It also requires just.
- The project license is MIT.
- Do authorized work without unnecessary confirmation. A question about current
  behavior is not permission to redesign that behavior: see install clarification
  below. Do not spawn subagents unless the user or applicable instructions ask.

## Exact latest user clarification: installation

The user asked whether they could say `just install destination=~/.local/bin`.
They were asking how the existing interface works, not requesting a new syntax
or a change to installation layout. They accepted the explanation and asked to
put it in the README. That README update is done and currently uncommitted.
**Do not implement a new destination flag or change these semantics as follow-up.**

Current interface:

```sh
just install                  # default prefix ~/.local when PREFIX is unset
just uninstall
just install /some/prefix      # positional installation PREFIX
just uninstall /some/prefix
```

Default launcher: `~/.local/bin/eryx`. Default runtime: `~/.local/lib/eryx`.
The recipe parameter happens to be called `destination`, but its meaning is
**installation prefix**, not bin directory. An explicit argument overrides the
`PREFIX` environment variable; without an argument, `$PREFIX` is used if set,
otherwise `~/.local`. Passing `~/.local/bin` would add another `/bin` level.
`destination=...` after the recipe name is treated as a literal positional path,
not as a named argument. Add the actual bin directory to PATH.

Installation still copies the **source-loading edition**. It refuses existing
installations; uninstall checks its marker and launcher before removal. No
installation into the user's home was performed during this work. Installer
checks used disposable directories.

## Repository/checkpoint state

Latest local commit: `e7f5df5` — canonical just runner with Make compatibility.
Earlier checkpoints, newest first:

| Commit | Change |
| --- | --- |
| `bbce98e` | Chez native compilation, live binding support, stale-build checks |
| `ac5542e` | Rectangle mark mode, Ctrl+L cycling and everyday init |
| `2b73113` | Reviewed marked directory operations with journal recovery |
| `213f120` | Editor parity foundations and local language-server workflows |
| `73e19ed` | Binding-aware editing and MIT release foundation |

At the start of this handoff, `git status --short` showed only `M README.md`.
This handoff also replaces `HANDOFF.md` and adds the historical archive under
`docs/`. These documentation changes are intentionally left for review; do not
mistake the README edit for unrelated user work or discard it. No push was made.
`build/` is ignored and contains local compiled artifacts.

Persistent epic: **`eryx-ai7`**, status **in_progress**. Use the beads skill when
continuing this multi-session work. Notes are historical and appended; the most
recent notes supersede old counts, pending session IDs and earlier uncertainty.
Do not close the epic or claim full parity. Do not initialize another tracker.

Avoid unrelated `.DS_Store`, `.omc/`, `manuscript.json*`, and direct edits to the
beads database. No known running task needs collecting at this handoff; old
terminal session identifiers in tracker notes are historical.

## Recently delivered behavior

**Editor foundations:** tracked markers, mark rings/navigation, registers,
word/list/subword/sentence/paragraph motion, ordinary text transformations,
rectangles, narrowing, window sizing/history, recursive minibuffers, bookmarks,
bounded asynchronous regexp, writing modes, display rules, mouse interactions,
hooks/advice, decorations/read-only overlays, folds and local LSP workflows.
See the capability audit for which features remain partial.

**Ctrl+L:** `recenter-top-bottom` cycles middle → top → bottom → middle in the
selected window, using display rows for wrapped text. Another command, changed
point/buffer/window or changed window dimensions resets the cycle. Numeric
arguments select a display row, with negative values counted from the bottom.
Implementation is in `src/polish.ss`; the binding/command is in `src/eryx.ss`.

**Rectangle mark mode:** `C-x Space` / `rectangle-mark-mode` enables a buffer-local
`[Rect]` indicator and column highlighting, including virtual padding on short
intermediate lines. Motion changes the opposite corner. `C-w`/`M-w` kill/copy
selected columns; ordinary `C-y` preserves those entries' rectangular shape.
Typing a single-line replacement and deletion use grouped rectangle edits;
`C-g` cancels. Existing C-x r rectangle commands remain available. Multiline
rectangle replacements are refused. Rectangle yank-pop, numbering and full
virtual-corner motion remain unfinished. See `src/rectangles.ss`, `src/ui.ss`,
`src/piece-display.ss`, `src/gutter.ss` and late-bound region commands in
`src/eryx.ss`.

**Directory operations:** m/u mark/unmark, U clears, C/R/D/M review
copy/rename/retained-delete/chmod. `*File Operations*` uses x apply, u undo,
r recovery; restart recovery can inspect a retained journal. Chez owns policy
and review UI; `scripts/file_operations.py` supervises filesystem work with
exclusive publication and a journal. Same-filesystem only; no overwrite or purge.
Affected visiting buffers must be killed before moves/restoration; stored
workspaces and project roots are checked. Permission changes retain owner read
access and directory traversal for verification/undo. Cross-filesystem work,
editable listings and visiting-buffer retargeting remain open. Full limits and
recovery caveats are in the progress guide.

**Everyday init:** `examples/init.ss`, documented by `examples/README.md`, is a
usable starting point: midnight palette, relative gutter, per-buffer prose/code
defaults, TODO/FIXME provider and personal C-c bindings. C-c h opens its guide;
C-c i edits the actual init; C-c w explicitly cleans trailing whitespace; C-c l
starts configured local LSP on request. Reload is idempotent. Loading init does
not save source files, start external jobs/servers, or install packages. The
before-save cleanup example stays commented. Try it without installation:

```sh
ERYX_INIT=examples/init.ss ./eryx
```

**Native compilation:** `scripts/build.py` stages a Chez build driven by
`scripts/build.ss`: 78 modules compiled with `compile-file`, plus startup via
`compile-script`, at optimization level 2 with inspector/source information.
`build/runtime.so`, `build/eryx.so` and `build/eryx` are local artifacts.
`scripts/run-compiled.ss` validates Chez version, machine type and source/object
checksums before launch. Stale/incompatible builds direct the user to
`just build`. Live procedure rebinding/evaluation and source-module reload still
work. Init files remain source. This is not a standalone executable or bundled
Chez runtime. Python and optional external tools remain dependencies.

```sh
just                          # list recipes
just build
./build/eryx
ERYX_INIT=examples/init.ss ./build/eryx
```

Rebuild after source edits or a Chez upgrade. In-memory live changes do not
require a rebuild. `./eryx` always remains the source-loading launcher.

## Verification already completed

Local environment: Chez 10.4.1, macOS arm64 (`tarm64osx`), just 1.59.0.
This documentation-only handoff did not rerun runtime suites.

- Current Scheme suites total **1,643 checks**. The full run passed before the
  final two rectangle yank checks; the updated focused parity suite passed all
  **139** afterward. Interaction suite: **94**; everyday init: **15**.
- Python framing/regexp/filesystem workers: **21 tests** passed.
- The original full terminal suite passed after rectangle rendering/init changes.
  Focused parity terminal checks cover Ctrl+L, rectangle mode, shaped kill/yank,
  cancellation, narrowing, query replacement and window history.
- Everyday init startup/reload/personal keys/edit-init passed in a real terminal.
- Directory marked-copy preview/apply/undo passed through the real terminal.
- Compiled core/interaction/parity/init checks total **264**, plus an explicit
  live procedure rebind. Compiled terminal startup, everyday init, live command
  installation and stale-source refusal passed. This is not a claim that every
  source suite has also been run against compiled code.
- Isolated install/collision refusal/uninstall passed, including paths with
  spaces. Just install + Make uninstall were also checked with spaces, an
  apostrophe and a literal dollar in the prefix.
- All Just/Make recipe names and dry-run delegation matched. Just formatting and
  Git whitespace checks passed. CI uses just and installs just 1.59.0.
- Real local clangd initialization/sync/definition/hover and crash/concurrency
  suites passed at earlier checkpoints. Remote Ubuntu CI has not been observed.

Useful commands (PTY commands can require sandbox escalation):

```sh
just test-scheme test-protocol test-install
just test-terminal
just test-recovery
just test-compiled
just test-compiled-terminal
just test-lsp-real             # optional installed clangd; ERYX_TEST_CLANGD overrides
```

`just test` covers Scheme, source terminal, recovery, install and protocol tests;
compiled and real-LSP checks are separate recipes. Do not rerun broad suites for
this documentation change alone.

## Where to continue when asked

Consult `docs/PARITY.md` rather than reviving the narrow historical rename task.
The full roadmap is still in progress. Major remaining areas include graphical
frames/display backend and multiple frames, indirect buffers, interactive merge,
remaining directory/bulk-buffer workflows, complete motion/editing conformance,
richer macros/snippets/abbreviations and language modes, spelling/tables/markup,
help/debugging/package archives, and remaining LSP features (including lazy or
command actions, resource operations, snippets and broader server compatibility).

Useful integration facts:

- `src/bootstrap.ss` defines source load order and conservative reload order.
- Canonical `activate-document!` lives in `src/windows.ss`, overriding the older
  definition in `src/buffers.ss`.
- `src/workbench.ss` installs commands and services asynchronous work; `src/ui.ss`
  wakes the event loop for ready work. Preserve responsiveness and cancellation.
- Shared edits use `src/edit-batch.ss` for preflight, grouped mutation and rollback.
  Source text edits do not automatically evaluate or save code.
- Preserve the canonical root-prefix dispatch when adding deeper key sequences;
  earlier C-x r bindings exposed a prefix-help regression that was fixed.
- Keep runtime failure recovery separate from heap rollback: new identifiers,
  syntax, shared object mutations and external effects may remain after recovery.
