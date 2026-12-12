# Eryx

Eryx is an **IDE for Chez Scheme** that runs in the terminal. Edit and evaluate
Scheme in the same live Chez image, navigate definitions, review binding-aware
renames, and run tests with diagnostics that take you back to source. The editor
itself is written in Chez Scheme, so you can change its commands, keymaps, and
rendering while it runs.

[Documentation](docs/INDEX.md) · [First session](docs/FIRST-SESSION.md) ·
[Scheme IDE workflows](docs/SCHEME-IDE.md) · [Command reference](docs/COMMANDS.md)

## Quick start

On macOS with Homebrew:

```sh
brew install lesliesrussell/tap/eryx
eryx
```

Run **M-x eryx-tutorial** to try the bundled tutorial. Scheme-langserver is
an optional separate installation. If Homebrew asks you to trust the formula,
review [the formula in the tap](https://github.com/lesliesrussell/homebrew-tap/blob/main/Formula/eryx.rb)
and trust just that formula:

```sh
brew tap lesliesrussell/tap
brew trust --formula lesliesrussell/tap/eryx
brew install lesliesrussell/tap/eryx
```

### Run from source

Download a [source release](https://github.com/lesliesrussell/eryx/releases)
or clone this repository. Install Chez Scheme for the editor, Python 3 for installation and background
tools, and ripgrep for project search. Git and `diff` support the workbench's
version control and comparison features. Scheme-langserver is optional.

| Platform | Install the quick-start dependencies |
| --- | --- |
| macOS with Homebrew | `brew install chezscheme python ripgrep` |
| Debian or Ubuntu | `sudo apt install chezscheme python3 ripgrep` |

From your checkout:

```sh
./eryx examples/development.ss
```

Press **M-x**, type **eval-buffer**, and press **Return**. Then run **M-x greet**
to see the new command in the echo area. **C-h b** lists key bindings, and
**M-x eryx-tutorial** opens the bundled tutorial. `C-` means Control and `M-` means
Alt/Meta. On terminals that intercept Alt, press Escape followed by the key.

The launcher recognizes both `chez` and `chezscheme`. Set `ERYX_CHEZ` to use
a specific Chez executable.

Use [the installation instructions](#installation-checks-and-license) to add a
launcher to PATH, or start with `./eryx --no-init --no-session` to try a clean
session. See the [editor parity roadmap](docs/PARITY.md) for implemented
capabilities and known gaps.

## Compiled build

`just` is the default task runner. Run `just` to list recipes. The Makefile is a
compatibility interface that delegates to the same recipes, so both stay in
parity; it also requires `just`.

```sh
just build
./build/eryx
ERYX_INIT=examples/init.ss ./build/eryx
```

This compiles all editor modules and the startup script into Chez native-code
objects at optimization level 2, keeping runtime checks and inspector/source
information. The compiled editor retains live Scheme evaluation, mutable
commands and source-module reloading. Init files continue to load as Scheme
source. `./eryx` remains the source-loading launcher.

The compiled launcher checks the Chez version, machine type, source checksums
and object checksums before startup. Run `just build` again after changing the
editor's source files or upgrading Chez. In-memory live changes do not require a
rebuild. Build artifacts belong to this checkout and local Chez installation;
this is not a standalone executable or a bundled runtime. Chez, Python and
optional tools such as ripgrep/language servers remain external dependencies.
`just install` continues to install the source-loading edition.

`just test-compiled` runs existing core, interaction, parity and everyday-init
checks against compiled code, including live procedure rebinding.
`just test-compiled-terminal` checks the compiled launcher, init, live commands
and stale-build refusal through a real terminal. Compilation uses Chez's
[top-level script compilation](https://cisco.github.io/ChezScheme/csug/use.html),
which retains the interactive top-level semantics required by Eryx.

## Gutter and line numbers

Source buffers show an absolute line number gutter by default. Auxiliary
buffers and the REPL keep their full text width. `M-x line-numbers` chooses:

| Mode | Numbering |
| --- | --- |
| `absolute` | Logical buffer line numbers |
| `relative` | Logical-line distance from point; the current line shows its absolute number |
| `visual` | Wrapped-screen-row distance from point; the cursor row shows its absolute logical line number |
| `off` | Hide numbers; gutter marks can remain enabled |

`visual` enables wrapping. `toggle-line-wrap` also enables wrapping with the
other modes, where continuation rows show ↪. Numbering and cursor positions
are computed separately for each split window. C-n/C-p and the arrow keys move
by visual rows when wrapping; Home/End move within the visual row. C-a/C-e
retain logical-line boundaries, and `next-logical-line` /
`previous-logical-line` explicitly move by buffer lines. Unicode clusters stay together
at wrap boundaries. The gutter uses `+` for lines that differ from the saved
line at that position and `!` for current parse, evaluation, or compiler
locations. An inserted line can mark following lines as changed too.

`toggle-gutter` controls markers independently. Init code can call
`(set-line-numbers! 'relative)` or set `gutter-enabled?` and `wrap-lines?`.
`ERYX_LINE_NUMBERS=absolute|relative|visual|off` and `ERYX_GUTTER=off` set startup
defaults. Terminal mouse clicks place point; clicking a result entry or compiler
location visits it. RET provides the same navigation from the keyboard.

## Files, buffers, and windows

A buffer has a name and may visit a file. A window displays a buffer. Killing a
buffer and deleting a window are separate operations.

| Keys | Command |
| --- | --- |
| C-x C-f | Find or create a file |
| C-x C-s | Save the current buffer; ask for a filename when needed |
| C-x C-w | Write to another file; confirm before overwriting |
| C-x s | Offer to save modified file buffers |
| C-x b | Switch to a named buffer; create it if necessary |
| C-x k | Kill a buffer; confirm before discarding modified text |
| C-x C-b | Display `*Buffer List*` |
| C-x 2 | Split the selected window below |
| C-x 3 | Split the selected window to the right |
| C-x o | Select the next window |
| C-x 0 | Delete the selected window |
| C-x 1 | Keep only the selected window |
| C-x C-c | Offer to save modified files, then exit |

Window point and scrolling are independent, including when two windows show
the same buffer. Their positions track edits in the shared buffer. Buffers
survive window deletion. Each window has its own mode line showing the buffer
name, modification state, position, and mode. Small terminal resizes collapse
windows when necessary to keep the selected buffer usable.

`C-x b RET` selects the default previous buffer. A new name creates an unnamed
file-independent buffer. Files with the same basename get distinct buffer
names such as `item.ss<2>`.

Help, completions, buffer lists, and messages have ordinary named buffers:

- `*Help*` and `*Completions*` appear in another window without taking selection.
- `*Buffer List*` supports motion, `n`/`p`, RET to visit a buffer, and `d`/`k` to
  kill the buffer on the current line.
- `q` dismisses an auxiliary window without killing its buffer.
- Read-only help and history buffers protect their contents from accidental edits.
- **C-h e** or **M-x show-messages RET** visits `*Messages*`.

The echo area is always one line below the last mode line. Routine results,
errors, and prompts use it without reserving a separate output pane. Full
output remains in `*Messages*`.

## Commands, cancellation, and minibuffer

**M-x** reads a command name. Tab completes the common prefix and shows
ambiguous choices in `*Completions*`. File and buffer prompts also complete.
Each kind of prompt retains its own history; use M-p/M-n, Up/Down, or C-p/C-n.
C-a/C-e and C-b/C-f move within input, C-d deletes, C-k kills to the end, and
C-y yanks. RET accepts the input.

**C-g** cancels the current operation, clears a pending key prefix or numeric
argument, deactivates the region, and cancels a paused evaluation. It preserves
your commands, keymaps, styling, and buffer contents.

**M-x restore-editor RET** explicitly restores the default UI hooks and keymaps.
If a custom input hook ignores keys, **Escape then C-g** reaches the same
emergency recovery path outside the replaceable hook. Buffer contents and
histories are preserved. A throwing or non-returning Scheme UI hook also
triggers recovery automatically.

| Keys | Help |
| --- | --- |
| C-h h / C-h C-h | Key binding help |
| C-h b | Describe current bindings |
| C-h f | Describe a Scheme function |
| C-h v | Describe a binding |
| C-h k | Read and describe a key, including C-x sequences |
| C-h m | Describe the current mode |
| C-h e | Visit the echo-area history |

## Editing

| Keys | Action |
| --- | --- |
| C-f / C-b, Right / Left | Move by Unicode clusters |
| C-n / C-p, Down / Up | Move by lines using display columns |
| C-a / C-e, Home / End | Start/end of line |
| M-f / M-b | Move by words |
| M-< / M-> | Beginning/end of buffer |
| C-v / M-v | Scroll forward/backward |
| C-l | Recenter the selected window |
| DEL / C-d | Delete backward/forward |
| RET | Newline with Scheme indentation |
| TAB | Indent leading whitespace; otherwise complete an identifier |
| C-SPC / Shift-arrows | Set the mark / extend the region |
| C-x h | Mark the whole buffer |
| C-w / M-w | Kill the region / save it in the kill ring |
| C-k | Kill to end of line; kill the newline when already at line end |
| M-d / M-DEL | Kill following/preceding words |
| C-y / M-y | Yank / replace the last yank with another kill-ring entry |
| C-_ / C-x u | Undo |
| M-x undo-redo RET | Redo |
| C-s / C-r | Incremental forward/backward search |

Consecutive kills append to the latest kill-ring entry; the ring retains up to
60 entries. M-y is allowed immediately after a yank or another yank-pop.
Typing groups end at whitespace, motion, a command, or a pause. Paste and
newline-with-indentation are each one undoable edit. New edits clear redo.

**C-u** or **M-u** supplies a numeric prefix argument. Repeating it multiplies by four;
typing digits supplies an explicit count. M-digits and M-minus also work.
Motion, word/expression navigation, killing, character insertion, and window
selection honor the argument. For example, `C-u 3 C-f` moves three characters,
`C-u C-u x` inserts sixteen `x` characters, and `M-2 C-x o` advances two windows.
Unsupported command-specific argument meanings are not implemented.

Search highlights matches as you type, repeats with C-s/C-r, and wraps. RET
accepts the match. C-g cancels and restores the starting position. The macOS
clipboard uses `pbcopy`/`pbpaste`; set `ERYX_CLIPBOARD=internal` to use only the
kill ring and internal clipboard. Other platforms use the internal fallback
unless you install `clipboard-reader` and `clipboard-writer` procedures. macOS
clipboard operations run in cancellable workers. Copy/kill updates the internal
kill ring immediately; a pending system paste is refused if its buffer, point,
selection or prompt changes before the clipboard arrives.
Terminal bracketed paste preserves source text as one edit.

## Scheme development

| Keys or command | Action |
| --- | --- |
| C-x C-e | Evaluate the complete expression ending before point, including a nested expression |
| C-M-x | Evaluate the enclosing top-level definition |
| C-M-f / C-M-b / C-M-u | Next expression / previous expression / enclosing list |
| C-c C-z | Switch to the shared Scheme REPL |
| C-c C-r | Evaluate the region |
| C-c C-b / M-x eval-buffer | Evaluate the buffer |
| C-c C-c | Cancel a paused evaluation |
| M-. / M-, | Find a definition / jump back |
| M-x inspect-binding | Inspect a value and its structure |
| M-x restore-binding | Restore a previous binding value |
| M-x find-command-definition | Visit a registered command's implementation |
| M-x restore-command | Restore a previous registered command |
| M-x jump-error | Visit the latest evaluation error |
| M-x next-stack-frame | Navigate stack frames with source |

`C-M-` sequences can be entered as Escape followed by the Control key.

**M-x run-scheme RET** opens `*scheme*`. The transcript is read-only; type at
the final `> ` prompt. RET evaluates input, C-j inserts a newline, and M-p/M-n
browse input history. It shares the editor's running environment. Ordinary
window and buffer commands work in the REPL; switch back with C-x b.

Completion combines the running environment, source definitions, and lexical
bindings from surrounding lambdas, procedure definitions, named lets, let/let*
and letrec forms, value bindings, and case-lambda clauses. Simple missing closing
delimiters can be repaired in a temporary completion context without editing
the source. This is reader-based scope analysis; macro-generated scopes and
arbitrary malformed source may lack local candidates. Candidate rows in
`*Completions*` show signatures, documentation, and local/source/global origin.
Use M-n/M-p to select from the source buffer and M-RET to insert, or switch
to the completion window and use n/p, arrows, TAB/Shift-TAB, and RET. A mouse
click also inserts an entry. Selection leaves the source unchanged until
acceptance, and the selected row is highlighted.
Later source changes invalidate an insertion target. A unique match inserts
directly. Binding descriptions show a
value, arity, source signature, and available registered documentation, command
help, or preceding source comments. `inspect-child` and `inspect-back` navigate
fields, indices, pairs, and captured procedure variables.

Reader annotations carry source locations through evaluation and compilation.
Errors retain navigable source and stack frames. If the source has since
changed, navigation opens its original snapshot and preserves current edits.
Some native or optimized frames lack source; the enclosing evaluated form is
a fallback.

Evaluation runs in a resumable Chez engine with `evaluation-fuel` ticks
(default 1,000,000). A long computation pauses and returns control. Use
`resume-evaluation` to continue, or C-g to cancel. Effects already performed
remain. UI hooks have a separate `hook-fuel` budget. UI commands queue evaluator
work because engines cannot nest. Direct `evaluate-text!` calls outside hooks
return `#t`, `#f`, or `suspended`; calls within hooks return `queued`.

Engine fuel does not guarantee a wall-clock timeout for blocking native calls
or subprocesses. Evaluated Scheme has the editor's full authority; recovery
restores UI entry points, not every binding or external effect.

## Live customization

A name registered with `register-command!` is an Eryx command string. Run it
with `M-x`, or call it from Scheme with `(execute-command! "my-command")`.
In the command-name string, Tab completes names from the live command registry.
Use `M-x describe-symbol-at-point` or `M-x lsp-hover` there for the registered
documentation. For an ordinary Scheme call such as `(my-command)`, first
define a Scheme procedure with that name.

For Scheme LSP, install [scheme-langserver](https://www.type-inference.io/doc/build-and-startup.html)
and open a Scheme file. Run `M-x scheme-lsp-start` to start the server for its
project or containing directory. Eryx passes an explicit file filter so ordinary
`.ss`, `.scm`, `.sls`, `.sps`, and `.sld` sources work without an Akku
workspace. To check a real installation, run `just test-lsp-scheme-real`.
Set `ERYX_TEST_SCHEME_LANGSERVER` to test a launcher outside your PATH.
A ready server supplies completion and navigation. Set a buffer's
`language-backend` to `chez` to use Eryx's live Scheme tools for navigation
and completion.

Use `M-x edit-init` to open or create the configuration file. To start a Scheme
server when visiting a Scheme file, add this to your init:

```scheme
(set! scheme-language-server-auto-start? #t)
;; Set scheme-language-server-command to an argv list for a custom executable.
```

At startup Eryx evaluates `~/.config/eryx/init.ss` or
`$XDG_CONFIG_HOME/eryx/init.ss`. `ERYX_INIT` overrides the path, `--no-init`
bypasses it, and `M-x reload-init` evaluates it again.

```sh
ERYX_INIT=examples/init.ss ./eryx
```

[The everyday init](examples/init.ss) includes a readable dark theme, relative
line numbers, a gutter, prose wrapping, per-buffer defaults, TODO markers, a
personal `C-c` prefix and explicit local LSP commands. `C-c h` opens its key
guide. It is safe to reload: named registrations replace themselves. See the
[setup notes](examples/README.md) to install and customize it.

```scheme
(register-command! "insert-greeting" "Insert my greeting."
  (lambda () (insert! "; Hello from Eryx!\n")))
(bind-key! #\! "insert-greeting")
(register-binding-documentation! 'insert! "Insert text or replace the region.")
```

Commands immediately appear in M-x and help. Re-registering a name replaces
its behavior. `bind-prefix-key!` adds keys after C-x. You can also redefine
`handle-key!` or `render-buffer!`. C-g preserves these changes; use the explicit
recovery command when you want defaults back. Emergency recovery also clears
active local/mode key overrides and returns buffers to automatic modes. Saved
init code is preserved; `reload-init` reinstalls it when requested.

Binding and command histories retain up to 20 prior versions. Rollback restores
previous values, while mutations inside shared objects remain. New bindings
have no previous value, and syntax-transformer rollback is not supported.

## Evaluation previews and recovery

C-c p (`preview-eval-buffer`) opens `*Evaluation Preview*` with the direct
names the source will replace or introduce. `preview-eval-region` and
`preview-eval-expression` provide narrower previews. e executes the captured
source, q dismisses it, and C-g cancels. Changed source or changed target
bindings require a fresh preview. Previewing does not evaluate the source.
The preview covers direct definitions and assignments; macros, `eval`, and
called procedures can produce additional bindings and effects.

Ordinary evaluations, including REPL input, now retain up to 20 change groups.
`show-evaluation-changes` shows before/after values; `restore-evaluation-change`
restores a group's prior bindings and command/keymap registries after checking
for subsequent changes. Successful effects before a failure or cancellation
can be recovered too. Existing evaluation keys still execute directly.
Debugger frame evaluations and module reloads use their own contexts.

Recovery restores captured values and source locations. It retains newly
introduced bindings, syntax changes, mutations inside shared objects, and
external effects. It cannot reverse arbitrary Scheme side effects.

## Buffer-local modes and customization

Buffers now have named modes with inheritance, keymaps, and defaults. Scheme
files and scratch use `scheme`; other file types use `text`. Directories,
grep/results, compiler output, the REPL, completion menus, inspectors, and help
have their own modes. `M-x set-buffer-mode` chooses a mode, `scheme-mode` and
`text-mode` switch directly, and `auto-buffer-mode` restores automatic selection.
Custom modes also get a `NAME-mode` command. Changing modes changes the buffer's
key behavior; the protected REPL transcript remains protected.

Key precedence is buffer overrides, the active mode and its parents, global
overrides, then global defaults. Local maps can add multiple-key prefixes or
disable a binding with `#f`. C-g always cancels. C-h k, prefix hints, command
help, and `inspect-key-binding` resolve the same effective keymap.

```scheme
(define-editor-mode! 'my-scheme "My Scheme" 'scheme
  '(((#\x03 #\j) . "eval-buffer"))
  '((line-number-mode . relative) (tab-width . 2)))
(set-buffer-mode! active-document 'my-scheme)
(bind-buffer-key! (parse-key-sequence "C-c e") "eval-last-sexp")
(set-buffer-local! 'wrap-lines? #t)
```

`bind-mode-key!` changes a mode's keys; `bind-global-key-sequence!` changes a
global sequence. `set-mode-default!` changes inherited defaults.
`buffer-local-value` resolves a setting, and `kill-buffer-local!` restores its
mode/global fallback. Numbering, gutter visibility, wrapping, tab width, mode
line accent, and evaluation budgets can be local. Local state belongs to the
buffer, follows it across windows, and is retained in sessions. Mode definitions
remain executable init code; an unavailable restored custom mode temporarily
falls back to automatic mode selection until init registers it.

To customize interactively:

1. Run `rebind-key` or `customize-option`, choosing global, mode, or buffer scope.
   Key notation accepts sequences such as `C-c j`, `M-u`, `C-M-f`, `M-RET`, and
   `Shift-TAB`. Option values are Scheme data such as `relative`, `#t`, or `8`.
2. Changes apply immediately and are staged for saving. Use `persist-binding`,
   `persist-command`, or `persist-mode` to stage other selected live changes.
3. Open `review-customizations`. SPC selects or deselects a change, v shows its
   Scheme source, s saves selected changes, and q dismisses the review.
   `save-customizations` saves directly.

Selected changes go between `BEGIN ERYX CUSTOMIZATIONS` / `END ERYX
CUSTOMIZATIONS` comment markers in `init.ss`. Handwritten code outside that
section is preserved, and later saves retain earlier selections. A dirty init
buffer, malformed markers, or unrecognized code inside the managed section
blocks the write. Saving uses the same atomic writer and file locks as source
files. The existing `ERYX_INIT` override and `--no-init` flag still apply.

Persistence stores readable values and top-level Scheme source, rather than
serializing the running heap. Commands need a top-level `register-command!`
form; functions need an evaluated top-level definition. Captured mutable state
is reconstructed from source initializers, not copied from memory. Also select
any custom dependencies, such as a parent mode or command used by a saved
keymap. Init code remains executable Scheme; review the staged source before
saving. Unselected process-wide code and keys are not written to init. Buffer-local
mode data can still return through ordinary session restoration.

## Inspecting the running editor

C-h i (`inspect-editor-at-point`) explains the binding at point, the current
buffer, or the last clicked gutter/mode-line area. `inspect-editor` chooses a
component explicitly; `inspect-gutter`, `inspect-mode-line`, and
`inspect-key-binding` are direct entry points.

`*Editor Inspector*` reports the buffer's mode, inheritance, local settings,
effective binding scope, and the Scheme procedures that provide the selected
behavior. RET visits a provider's live source, i inspects its current value or
closure, g refreshes, and q dismisses. Source navigation preserves changed
buffers through snapshots. The source is editable Scheme: change it, preview
or evaluate it, then explicitly persist the changes you want at the next start.

## Structural editing and command help

C-M-f / C-M-b move across expressions and C-M-u moves out of the enclosing
expression. These commands use reader spans rather than searching raw delimiters.

| Keys | Command |
| --- | --- |
| C-M-SPC | Select the expression at point (`mark-sexp`) |
| M-(, C-c w | Wrap the selected region or expression in a list |
| C-c s | Splice the enclosing list, removing its delimiters |
| C-c > / C-c { | Slurp the next / previous expression into the list |
| C-c < / C-c } | Barf the last / first expression out of the list |

Structural edits ignore delimiters in comments and strings, preserve bracket
style, and form one undo step. The reader validates the original and proposed
text before editing; fix incomplete source first. List transformations refuse
vector delimiters. Wrapping a region requires it to fall on valid Scheme
boundaries. Structural edits can change program meaning, as ordinary edits do.

After a prefix, the bottom echo area shows available keys. Press C-h for the
full prefix map and command documentation; the prefix stays active. C-g cancels.
C-h k explains a key sequence, including nested project and Scheme prefixes.
C-h a (`apropos-command`) searches command names and documentation with
case-insensitive words. M-x TAB prefers command-name prefixes; when there are
no prefix matches it searches names and documentation by words. TAB/Down move
through candidates, Shift-TAB/Up move backward, and RET accepts the selected
candidate through the original prompt. Editing the query invalidates the old
menu. Acceptance and cancellation restore the preceding window layout. `describe-command` shows a command's documentation and
current bindings; C-h . explains the Scheme identifier at point.

## Projects and results

The project root is the nearest ancestor containing `.git`, `.eryx-project`,
or `.eryx-modules.scm`. C-x p p selects a different root. Project commands
honor ripgrep ignore rules and search the current text of visiting buffers,
including unsaved changes.

| Keys | Command |
| --- | --- |
| C-x p f | Find a project file with completion |
| C-x p g | Search literal text throughout the project |
| C-x p G | Asynchronous regular-expression grep |
| C-x p d, C-x d | Browse the project root / choose a directory |
| C-x p b / C-x p t | Run a shell build / test command |
| C-x p r, M-? | Find lexical references to a Scheme identifier |
| C-x p c | Parse project Scheme files and visiting Scheme buffers |
| M-g n / M-g p | Visit the next / previous result |

Search and reference buffers use n/p to move, RET to visit, and q to dismiss.
Locations retain source snapshots, so later edits cannot silently send a
result to unrelated text. References match complete Scheme atoms and exclude
comments and strings; they include declarations and quoted symbols and do
not resolve lexical binding identity.

`check-project` checks disk files and live buffer text without evaluating code.
It includes untitled Scheme buffers and reports the first reader error in each
source in `*Diagnostics*`. Parsing runs in bounded slices; the mode line shows
checking activity and C-g cancels it. RET visits a diagnostic, n/p move through
the list, and M-g n/p navigate its results. `show-project-diagnostics` reopens
the report. Error locations identify the unreadable form; they may precede the
exact offending character. Locations preserve the checked source snapshot.

`grep` and `rgrep` use ripgrep regular expressions recursively; `grep-literal`
uses literal text. They honor ignore rules, replace visiting-file disk matches
with live snapshots, and put results in `*Grep*`. RET or a mouse click visits
a match; M-g n/p navigate results. Invalid patterns report failure and exit
status. Grep searches text rather than Scheme binding identity.

`compile` and `project-test` prompt for noninteractive shell commands run in
the project root. Output streams into `*Compilation*` or `*Tests*`, with
running/completed/failed/cancelled state and an exit status. Standard
`file:line[:column]:` locations are navigable by RET or mouse; column conventions
vary by compiler. Output is capped at two million characters and partial grep
results are labeled. Arguments to grep are shell-quoted; build/test commands
are intentionally interpreted as shell commands.

`cancel-project-job`, C-g, and editor exit terminate active command groups,
with a one-second grace period before forced termination. Input and editing
remain available while commands run. Interactive programs need a separate
terminal. Build commands read disk files; save source changes first when needed.
Job transcripts remain ordinary read-only buffers; running jobs are not
restored by sessions.

Directory buffers list exact filenames, including spaces and Unicode. RET or
a mouse click visits an entry; ^ visits its parent, g refreshes, n/p move, f
finds or creates a file buffer, + creates a directory, and q dismisses the view.
C-x C-f also recognizes directory paths.

## Keyboard macros and repeat

C-x ( starts recording and C-x ) finishes. C-x e replays; a numeric prefix
repeats it that many times. Prompts and buffer switches can be recorded too.
Playback yields to keyboard input and evaluation, and groups edits into one
undo step per affected buffer. C-g cancels; command or evaluation failures
stop playback. The selected mode line shows recording and playback activity.

`M-x name-last-kbd-macro` saves the last macro as an M-x command. Named macros
are stored as event data in `keyboard-macros.scm` under the state directory
and loaded on startup. Existing commands cannot be overwritten by naming a
macro. C-x z repeats the last repeatable editing command or insertion,
including its numeric argument; a new prefix overrides that argument.

## Dependency-aware live reload

Eryx registers its own source modules in bootstrap order. Use `reload-module`
to select one, or `reload-changed-modules` to reload changed source and its
dependents. Visiting buffer text takes precedence over disk without saving it.
`define-state` retains initialized values. Reload runs in bounded evaluation
slices; C-g cancels pending work.

For project modules, create `.eryx-modules.scm` at the project root:

```scheme
((storage "src/storage.ss" ())
 (application "src/application.ss" (storage)))
```

Run `load-module-manifest`, then `reload-changed-modules`. Paths are relative
to the manifest. Dependencies load before dependents, including prerequisites
that have never loaded. Cycles, missing dependencies, and syntax errors are
rejected before executing the queued plan. `show-reload-report` displays order,
changed definitions, removed declarations, and failures. A runtime failure stops
remaining work; effects already performed remain. Removing a declaration does
not unbind its previous value. Changes to an active event loop or record schema
still require restarting Eryx.

`show-reload-changes` displays the last 20 reload groups with before/after
binding summaries, including command and keymap registries. Completed, failed,
and cancelled reloads all retain changes already made. `restore-reload-change`
asks for a group number and restores its previous value bindings and source
locations, plus module baselines so the changed source can be reloaded again.
It checks every restorable binding first and refuses the whole restore if any
has since changed. A group can be restored once.

Recovery retains newly introduced bindings, syntax definitions, mutations
inside shared objects, and external effects. It restores captured values,
not deep object snapshots. Groups live in the running process and are not
serialized into sessions.

## Frame debugging

After an evaluation error, `debug-last-error` opens `*Debugger*`. Use n/p to
select a frame, e to evaluate Scheme with that frame's lexical bindings,
i to inspect a local, and RET or v to visit its source. q dismisses the view.
Frame evaluation uses the same bounded evaluator as the REPL. Its output stays
in the debugger alongside the selected frame's locals.

Chez may discard dead or optimized locals; those bindings cannot be displayed
or evaluated. Source information is shown when retained. This debugger inspects
captured error frames; it does not resume a faulted computation.

## Saving, recovery, and sessions

File saves write a sibling temporary file and rename it into place, preserving
permission bits. External text changes or deletion block a conflicting save.
Use `reload-file` to read the disk version (undo retains your prior edits), or
C-x C-w to preserve your work in a separate file. Symlink destinations must be
opened via their target path.

Idle maintenance writes separate recovery snapshots about every two seconds.
`M-x autosave` writes them immediately. Reopen a file and run `recover-buffer`
to review a snapshot. Scratch recovery is available after switching to
`*scratch*`.

Sessions retain buffer contents, unsaved work, point, mark, scrolling, up to
100 undo/redo snapshots per buffer, and the split-window layout with its
selected window and independent points. With no filenames on the command line,
Eryx automatically restores the last session. Clean file buffers refresh from
disk. Dirty ones retain their saved disk baseline for conflict detection.
Named buffers and REPL transcripts are retained; running Scheme definitions
must be reinstalled by init code after a process restart.

C-x C-c offers to save modified file buffers. Answering no keeps their unsaved
text in session/recovery data and leaves source files unchanged. C-g cancels
the exit. Killing a modified buffer is a separate, explicitly confirmed discard.

| Option or command | Behavior |
| --- | --- |
| `--no-session` | Disable automatic session loading and writing |
| `--restore-session` | Restore a session even when filenames are supplied |
| `save-session` | Explicitly save the current session |
| `restore-session` | Merge saved data while preserving already modified file buffers |

Malformed session files are reported and automatic writes are disabled for
that launch, preserving the file for inspection. State lives in
`$XDG_STATE_HOME/eryx` (default `~/.local/state/eryx`); `ERYX_STATE_DIR` overrides
it. State directories and snapshots have private permissions. Snapshots cannot
guarantee the last keystrokes before a crash or power-loss durability.
Source writes use kernel advisory locks around conflict checking and rename.
Locks release after process death; the empty hidden `.NAME.eryx-lock` files
remain for reuse and are excluded from project search. If another instance
changes a session, recovery file, or named-macro file, Eryx keeps that version
and writes its own `.instance-PID-TOKEN` copy. `list-recovery-files` lists these
files; `recover-session-file` merges a chosen session while preserving modified
buffers. The default session remains the first writer's version. State readers
reject trailing data and invalid recovery positions before changing buffers.
Crash tests verify process termination around rename boundaries and concurrent
writers; power-loss durability is not guaranteed.

## Source and checks

| Module | Responsibility |
| --- | --- |
| `model.ss`, `text.ss`, `core.ss` | Document records, persistent piece tables, editing, undo |
| `buffers.ss`, `session.ss` | Files, recovery, sessions |
| `scheme.ss`, `language.ss` | Parsing, indentation, completion, source navigation, inspection |
| `evaluation.ss`, `repl.ss` | Engine scheduling, diagnostics, shared REPL |
| `project.ss`, `macros.ss` | Project results, keyboard recording and replay |
| `reload.ss`, `debugger.ss`, `workbench.ss` | Module graph, frame debugging, event-loop integration |
| `performance.ss`, `piece-display.ss`, `gutter.ss` | Piece-based line analysis, gutters, wrapping, mouse navigation |
| `safety.ss`, `completion.ss` | Evaluation previews/recovery and lexical completion |
| `jobs.ss`, `directory.ss`, `scripts/job.py` | Async commands, grep, directory buffers, process supervision |
| `resilience.ss` | File locks, strict state reads, concurrent-instance preservation |
| `modes.ss`, `customization.ss` | Inherited modes, local settings/keymaps, selected init persistence |
| `inspect-ui.ss`, `polish.ss` | Live UI source inspection, completion selection, wrapped navigation |
| `structural.ss`, `discovery.ss` | Reader-validated transformations and searchable command help |
| `changes.ss`, `diagnostics.ss` | Grouped reload recovery and scheduled project parse checks |
| `editing.ss`, `eryx.ss`, `commands.ss` | Search, clipboard, Eryx commands, keymaps, minibuffer |
| `windows.ss`, `ui.ss` | Window tree, per-window state, frames, input, recovery |
| `terminal.ss`, `display.ss` | Terminal I/O, widths, Unicode clusters, resize |

`buffer`, `cursor`, and related public names are identifier macros accessing
the current document, including through `set!`. Buffer strings are immutable.
Use editing operations to retain undo history. `define-state` initializes
state only once. Reload modules from within Eryx with:

```scheme
(load (string-append root "/src/bootstrap.ss"))
```

Source reload preserves live state; reloading the UI reinstalls default
commands. Changes to an already active event loop or record schema require a
restart. Tokens, spans, styles, and layouts are cached, and rendering writes
changed rows. Unicode support covers wide characters, combining sequences,
flags, keycaps, and common ZWJ emoji. Some font-specific shaping and grapheme
rules remain unsupported. Rendering incrementally relexes affected lines and
builds glyph/style data for visible lines. Structural span discovery traverses
reader annotations once. Text storage uses persistent piece tables: original
text and append-only chunks are shared by edits and undo history. Adjacent pieces
coalesce, and old undo snapshots do not retain full compatibility-string caches.
The public `buffer` and `document-text` APIs still return immutable strings,
materialized lazily for parsing, saving, and user Scheme code. Rendering reads
piece ranges and cached line fragments directly; edits relex only through a
neutral lexical boundary. Status, gutters, cursor placement, and delimiter
matching also avoid requesting a compatibility string.
Session files keep their existing plain-string format. Materialization and
very long individual lines remain expensive, and piece lookup is linear in
the number of pieces. See [measured rendering results](benchmarks/README.md).

```sh
just test
```

Scheme tests cover editing, live evaluation, rollback, Eryx key sequences,
kill/yank, prefix arguments, windows, buffers, help, REPL protection, session
restoration, project results, macros, reload dependencies, native frame locals,
and incremental lexing compared with full scans over randomized edits.
Additional checks exercise structural transformations, nested prefix help,
random piece-table edits, shared undo storage, parse checks, and recovery from
successful, failed, cancelled, and subsequently modified reload groups.
Customization checks cover mode inheritance, key precedence, local settings,
managed init sections, source persistence, inspector links, and prompt layout
restoration. Daily-workflow tests cover numbering modes, wrapping, lazy rendering, lexical
completion, preview invalidation, ordinary evaluation recovery, UTF-8 process
output, regular-expression grep, command cancellation, and state conflicts.
PTY tests run the actual event loop, including save prompts,
window layouts, customization-preserving cancellation, emergency recovery,
Unicode, resizing, crashes, project navigation, reload, debugger evaluation,
counted macros, structural editing, command discovery, parse diagnostics,
grouped recovery, default gutters, evaluation previews, grep, compiler links,
job cancellation, interactive rebinding, selected customization persistence,
mode-aware source inspection, emergency recovery, and process restarts. Separate process tests kill writers
before and after rename and exercise concurrent sessions, recovery, and source
saves. They use isolated state and
the internal clipboard, and require terminal access outside restrictive sandboxes.

### Live development workflows

`M-x run-test-buffer` evaluates test definitions from the current buffer and
runs them against the running image. See [examples/tests.ss](examples/tests.ss).
Use `(define-editor-test "name" ...)` and `(check-editor! "label" actual expected)`.
`run-live-tests` runs registered tests; `rerun-failed-tests` repeats failures.
The report supports `RET` to visit source, `i` for captured output, `g` to rerun,
and `f` for failures. Tests run in bounded, cancellable slices with temporary
editing workspaces. Editing state and registrations are isolated; arbitrary
Scheme globals, mutable objects and filesystem effects share the live runtime.
This is not a security sandbox. Avoid nested evaluation engines inside tests.

`M-x project-replace` (`C-x p R`) previews literal replacements throughout the
project, including unsaved visiting buffers. `SPC` selects a match, `f` toggles
a file, `a` selects all, `U` clears selection, `RET` visits a snapshot, and `x`
applies. Binary files, symlinks and editor state are skipped. Apply checks every
selected source for changes before editing. It changes buffers without saving
files. `undo-project-replace` undoes the batch across buffers, refusing if later
edits would be overwritten. Each buffer also has its ordinary undo group.

`M-x git-status` (`C-x p v`) opens Git status. `d` opens the working-tree diff,
`D` the staged diff, `s` stages the selected whole file, and `g` refreshes.
In a diff, `n`/`p` move between hunks, `RET` visits the source snapshot, `s`
stages a working-tree hunk, and `u` unstages a staged hunk. Index and diff
changes invalidate stale hunks. These commands use disk and index contents;
save buffer edits before staging them. Added, deleted, binary and mode-changing
files require whole-file staging. Git must be available on PATH.

Interactive Git and buffer/recovery comparisons run in background workers. C-g
cancels pending work; typing remains available while external tools run. A Git
mutation may already have completed when cancelled, so refresh status to inspect
its outcome. Each external command has a 15-second limit and a 2 MB combined
output limit; oversized results are refused. Clipboard commands use two seconds.

`M-x recovery-dashboard` compares the current buffer, saved baseline, disk,
autosave and session versions, including concurrent-session forks. `RET` opens
a captured version, `d` compares it with the buffer, `r` restores it as one
undoable buffer edit, and `g` refreshes. Restore refuses a buffer changed since
review. It does not save the file or delete recovery snapshots. Invalid records
are listed without being evaluated.

`M-x register-extension` reads a local `.eryx-package.scm` manifest, then opens
`*Extensions*`. See the complete [example package](examples/package/README.md).
Manifest fields declare a symbolic name, description, dependencies, source
modules, test files and documentation. Register dependency directories first.
`e` enables a package and its dependencies; `d` disables it; `t` runs its tests;
`RET` opens documentation; `g` refreshes states. Source runs in bounded slices;
`C-g` cancels activation and rolls back owned registrations, including newly
enabled dependencies. Enabled dependents must be disabled first.

Packages own their command, keymap, mode and test registrations. Disable restores
previous entries when they still match the installed entries, preserving later
user changes. Existing top-level values can be restored, but newly introduced
bindings, syntax, persistent state and arbitrary side effects remain in the
Chez image. Disable is not a heap unload. Use `reload-extension` after editing
package source so ownership stays accurate. `persist-extension` stages startup
registration for the package and its dependencies; review it with
`review-customizations`, then write selected entries with `save-customizations`.
No package downloads occur automatically.

### Changing Eryx with tests

`M-x preview-live-change` previews the current buffer; `preview-live-change-region`
uses the selection. The preview lists direct binding replacements, statically
visible command/mode/theme registrations, and selected tests. `SPC` toggles a
test on its row. Press `e` to evaluate the reviewed source, then run the selected
live tests automatically. Tests already registered and literal
`define-editor-test` declarations in the source are selected initially; at
least one must be selected. `show-live-change` reports the outcome.

A failed evaluation, failed test, exhausted execution budget or `C-g` restores
existing bindings and owned command, keymap, mode, theme and test registrations.
Ownership is recorded per evaluation slice, so unrelated user registrations made between
slices are preserved. Changed source, bindings or registrations invalidate the
preview. Ordinary evaluation, package operations and module reload cannot start
while a change is running. Editing buffers remains available.

This is a transaction over replaceable bindings and registrations, not the Chez
heap or filesystem. Newly introduced bindings and syntax, mutations inside
shared objects, buffer edits performed by candidate code, and external effects
remain. Dynamically generated effects may not appear in the static preview.
Avoid changing the transaction machinery while relying on it for recovery.

### Scheme editing and discovery

The existing wrap, splice, forward/backward slurp and barf commands now have
`raise-sexp` (`C-c ^`) alongside them. Raise replaces the enclosing list with the
expression at point. `indent-sexp` (`C-M-q`), `indent-region` and `indent-buffer`
apply indentation as a single undo group, preserving multiline literals and
point's position relative to edited content. `C-M-u` retains upward-list motion.

`M-.` visits the current live definition, falling back to Chez procedure source
metadata when available; `M-,` returns. `M-?` searches lexical project references.
`C-c h` / `show-signature` shows the live signature and arity in the message
area. `live-symbol` opens a buffer with value, signature, source and documentation.
Built-in procedures without retained source can still show arity and available
documentation.

`show-problems` collects evaluation errors, failed live tests, project parse
checks, compiler locations and search results. `M-g n` / `M-g p` use the current
report, or the combined collection, and retain that navigation sequence after
you jump into source. `RET` visits an entry; `g` refreshes the combined report.
Locations retain source snapshots, so changed files do not silently redirect an
old error to unrelated text. Reports include navigable locations; locationless
messages remain in their original output buffers.

`C-h t` / `eryx-tutorial` opens an editable Scheme tutorial covering movement,
buffers, windows, structural edits, live evaluation, tests, rollback and colors.
Reopening it preserves your exercises. `M-x` searches command names and
documentation; `C-h a` searches help, `C-h k` describes a key, and a prefix
followed by `C-h` lists its contextual bindings.

### Live color themes

`M-x load-theme` selects `eryx-light`, `eryx-dark`, `midnight`, `paper`, or
`terminal` (the original terminal palette). The two Eryx themes use the
project website's paper, charcoal, vermilion, and gold. Try them in
`M-x browse-themes`, or add `(load-theme! 'eryx-dark)` or
`(load-theme! 'eryx-light)` to your init.

`customize-face` changes a face's foreground and background using
`#RRGGBB` or `default`. Changes repaint immediately, including cached syntax.
Named faces cover default text/background, comments, strings, delimiters,
numbers, keywords, selection, search, evaluation, errors, matching delimiters,
gutters, active/inactive mode lines and the message area. RGB palettes require
a terminal with true-color support; `terminal` uses the original ANSI colors.
Legacy `editor-accent` customizations remain active with the terminal palette.

Themes are readable Scheme:

```scheme
(define-theme! 'my-theme
  '((default "#d8dee9" "#202632")
    (comment "#8c98aa" "#202632")
    (string "#a3be8c" "#202632")
    (mode-line "#202632" "#88c0d0")))
(load-theme! 'my-theme)
(set-theme-face! 'search "#202632" "#ebcb8b")
```

Omitted faces inherit the default face. Loading a theme clears face overrides.
`persist-theme` stages the complete current palette and overrides;
`review-customizations` and `save-customizations` write selected changes into
the managed init section. They load again on restart. Defining or loading a
theme never writes your configuration automatically. Extension packages can
own theme registrations just as they own commands and modes.

### Scheme UI components, lifecycle hooks and minor modes

Evaluate [examples/components.ss](examples/components.ss) to try named mode-line
segments, a TODO gutter marker, a minor mode and a generated buffer view. These
APIs change individual parts of Eryx without replacing its renderer:

```scheme
(register-mode-line-segment! 'size
  (lambda (context)
    (format "~a chars" (document-length (context-ref context 'document)))))
(register-gutter-marker! 'todo
  (lambda (context)
    (and (string-find (context-ref context 'text) "TODO" 0) "?")))
(register-message-formatter! 'prefix
  (lambda (context) (string-append "Eryx: " (context-ref context 'text))))
```

Providers receive an association list read with `context-ref`. Every context
contains `document`. Mode-line contexts also contain `selected?`, `row`, `column`
and `default`; gutter contexts contain `row`, `text` and `default`; message
contexts contain `text`. Rows and columns start at zero. Return plain text;
gutter markers must occupy one terminal cell or return `#f` to defer. Message
formatters affect messages and prefix hints while preserving editable prompts.
Keep rendering providers free of editing effects.

Mode-line segments append in registration order. `(set-mode-line-layout!
'(default size))` chooses a global layout; pass a document as its second argument
for a buffer-local layout. Omit `default` to replace the standard segments.
`remove-ui-provider!` takes an area (`mode-line`, `gutter`, or `message`) and name.
Providers that raise an error are disabled individually. Callbacks share the
existing execution budget; emergency UI recovery clears component registrations.

`define-buffer-view!` takes a symbolic name, title, renderer and key bindings.
Its renderer receives a context whose `document` is the originating source
buffer and returns multiline text. It creates a `view-NAME` command, or use
`(show-buffer-view! 'NAME)`. Views are read-only; `g` regenerates their contents
from the same source buffer and `q` dismisses them. Custom bindings use the
same key-sequence format as mode bindings.

```scheme
(define-minor-mode! 'compact "Compact"
  '(((#\x03 #\!) . "show-signature"))
  '((tab-width . 2) (wrap-lines? . #t)))
(add-editor-hook! 'after-save 'compact-saved
  (lambda (event context)
    (message! (string-append "Saved " (context-ref context 'path))))
  '(minor compact))
```

`compact-minor-mode` toggles this behavior in the current buffer. Use
`toggle-minor-mode` to choose a registered mode, or `(set-minor-mode! 'compact
#t document)` / `(set-minor-mode! 'compact #f document)`. The latest enabled minor
mode takes precedence over other minor modes, followed by the major mode.
Explicit buffer keys and settings take precedence over minor modes. Minor
mode labels appear in the mode line, and enabled names survive session restore;
their definitions must be loaded from init or a package after restarting.

Named hook events are `buffer-created`, `buffer-selected`, `before-save`,
`after-save`, `after-change`, `mode-changed`, `after-command`,
`minor-mode-enabled`, and `minor-mode-disabled`. Callbacks receive the event and
context. Save events include `path`; selection includes `previous`; mode changes
include `mode`; command events include `command`; minor-mode events include
`minor-mode`. `after-change` covers normal range edits and undo/redo. Direct
internal document record changes do not publish editing hooks. Same-event
recursion on the same buffer is suppressed.

`add-editor-hook!` replaces a hook with the same event/name. Its optional owner
can be `(minor NAME)` to run only while that behavior is enabled, or a symbolic
label for inspection. `remove-editor-hook!` takes event and name. A failing
`before-save` hook cancels that save and disables the hook; after-save runs only
after a successful write. `list-editor-components` lists registered components
and hook owners. Packages and tested live changes own UI providers, hooks, views,
minor-mode definitions and their generated commands, so disable or rollback
removes their registrations while preserving unrelated components.

### Completion and project symbols

The standard minibuffer now uses prefix completion when available, then ranked
case-insensitive substring/subsequence matching. `M-x` also matches documentation
words. Press `TAB` to show candidates and a read-only preview; `TAB`/Down cycles,
Shift-TAB/Up reverses, `RET` accepts, and `C-g` restores the previous window
layout. Editing the query refreshes an open menu. Previews show command help,
file text, buffer contents, or symbol signatures and source, including project
symbols that have never been evaluated. File previews read at most 1,600
characters and never evaluate candidate code.

Accepted history is retained by prompt category in the private data-only
`minibuffer-history.scm` state file. `M-p`/`M-n` browse history when the candidate
menu is closed. Concurrent writes merge under a file lock. Cancelled queries
are excluded; malformed history files are preserved and automatic writes are
disabled for that file during the session. `save-minibuffer-history` explicitly
merges current accepted histories.

`project-find-symbol` (`C-x p s`) completes definitions across unopened and
visiting Scheme sources; `project-symbols` (`C-x p i`) lists navigable definitions.
`M-.` still prefers the live definition and falls back to indexed project
sources when no live source is available. Multiple definitions produce a choice
buffer. `M-?` uses the same cache for lexical project references.

The index honors ripgrep ignore rules, excludes editor state, and reads source
without evaluating it. It handles definitions inside top-level `begin`,
`library` and `module` forms. Visiting buffer text takes precedence. Initial
indexing and changed files run in bounded background slices; file timestamps
and live piece-table identities invalidate cached entries. Once used, the
current project's index checks for changes during maintenance. New/deleted
files and changed ignore rules are reconciled too. `refresh-project-index`
checks changes; `rebuild-project-index` reparses every source; `C-g` cancels.
Invalid sources retain complete prefix definitions and a parse-error record.
References are lexical occurrences, not a binding-aware macro expansion analysis.

### Browsing and saving themes

`browse-themes` opens the palette list and visible samples for every face.
`n`/`p` previews palettes across the editor; `RET` accepts the palette; `q` or
`C-g` cancels and restores the previous selection and overrides. An intervening
explicit theme change is preserved. Use ordinary `C-n`/`C-p` movement or the
mouse to reach a face sample, then `e` to edit foreground and background with
immediate feedback.

`s` saves the current RGB palette and overrides under a new runtime name;
existing names are protected from accidental replacement. Choose an RGB palette
before saving: the `terminal` palette inherits host terminal colors that Eryx
cannot capture. `P` stages the palette for init using `persist-theme`; review
and save selected customizations to retain it after restarting. Saving a runtime
name does not write init automatically. Face samples are rendered with their
actual colors while remaining read-only Scheme buffer content.

### Impact review, focused tests and accepted versions

`preview-live-change` now adds a conservative lexical impact review to the
binding/registration preview. It follows retained live definitions and cached
project definitions to identify dependent commands, hooks, views, UI providers,
modes and tests. Missing callback source is reported explicitly. Use
`show-change-impact` to refresh the project index before reviewing consumers.
Dynamic calls, rebinding and macro expansion can introduce additional dependencies;
this review does not claim to prove that a change is safe.

Associate tests with definitions, commands, or reload modules:

```scheme
(associate-live-test! "greeting test"
  '((binding greet!) (command "greet") (module greeting)))
(associate-live-test! "parser tests" '((module "src/parser.ss")))
```

Module selectors accept registered module symbols or file paths; relative paths
are resolved against the current project when the association is registered.
The preview automatically selects matching tests, tests with visible lexical
references to affected bindings, new tests declared in the candidate source,
and all unassociated tests. If nothing matches, it falls back to all registered
tests. Unrelated associated tests remain visible but unchecked, and `SPC` can
change any selection before execution. Associations are live Scheme data;
declare them in init, test source, or a package to recreate them after restarting.
Packages and tested live changes own association registrations too.

`show-live-versions` lists the last 40 accepted live changes from this process.
`RET` compares the selected change with retained previous definition source;
`compare-live-versions` compares two accepted source snapshots. `r` or
`restore-live-version` restores the selected accepted image version by reversing
all newer active accepted changes, across source files. Every affected binding
and registration is checked before any inverse is applied. Intervening user
edits and retained mode dependencies refuse the whole restoration; errors during
restoration roll back the inverses already applied. Restored branches remain
inspectable; test their source as a new change to apply them again.

Version history retains live procedures, so it is process-local. Restoration
covers existing bindings and owned registrations; it cannot unbind new Chez
identifiers, undo mutation inside shared objects, undo source-buffer edits or
reverse external effects. Source comparisons may have no previous source for
bindings introduced for the first time. Try [examples/live-versions.ss](examples/live-versions.ss).

### Buffer comparisons

`diff-buffers` compares the current buffer with another open buffer, including
unsaved text. `diff-buffer-with-file` compares an existing text file with the
current buffer; `diff-buffer-with-disk` uses its visited file without prompting.
The left side is the first buffer or disk file; the right side is the other
buffer or the current buffer, respectively.

Diffs are read-only unified comparisons. `n`/`p` moves between hunks, `RET` visits
the captured right-hand source, `o` visits the left, and `g` recaptures both
sources. Historical version comparisons remain immutable. Navigation opens a
snapshot when a buffer or file no longer matches the reviewed text, including
when a disk file has a different unsaved visiting buffer. Comparisons handle
empty text and missing final newlines. They never save either source or apply
patches. A local `diff` executable is required.

### Project workspaces

`switch-project-workspace` (`C-x p w`) selects a project directory. Each workspace
retains its buffers, unsaved text, window layout, jump history, result navigation,
command history and jobs. The first switch preserves the current editing state
as its original project's workspace. New workspaces start with a scratch buffer.
`list-project-workspaces` summarizes them; `save-project-workspaces` explicitly
saves snapshots without writing source files. The Chez image, commands, packages
and UI configuration remain shared.

Inactive workspace jobs continue draining output without stealing focus or
replacing the current workspace's job list. `cancel-project-job` affects the
current workspace; exiting cancels jobs across all workspaces. Save prompts
include modified file buffers in inactive workspaces. Source saves still refuse
external disk conflicts.

Normal session saves also retain all workspace snapshots in data-only
`workspaces.scm`; restarting restores the current session and makes the other
workspaces available when selected. Jump history is remapped to restored buffers.
Saved job output is historical text after restart: old processes are never
resumed. Up to 40 archived job reports are retained per workspace. Malformed
workspace data is preserved and disables automatic writes to that file. Concurrent
writers use the existing state-lock/fork mechanism to avoid overwriting another
instance's snapshots. Session snapshots retain unsaved text; they do not save
source files or evaluate configuration.

### Versioned, reproducible local packages

Package manifests optionally declare a `MAJOR.MINOR.PATCH` version; older
manifests default to `0.0.0`. Dependencies can remain bare names or add numeric
constraints:

```scheme
(eryx-package 1
  (name my-tools)
  (version "1.2.0")
  (requires ((base-tools (>= "1.0.0") (< "2.0.0"))))
  (modules ("main.ss"))
  (tests ("tests.ss")))
```

Supported operators are `=`, `<`, `<=`, `>` and `>=`; all constraints on a
dependency must hold. Versions use three nonnegative integers without leading
zeros; prerelease labels and remote version resolution are not supported.
Register dependency directories before enabling the package. Missing packages,
cycles, changed manifests and unsatisfied constraints fail before activation.
The extension list displays package versions.

`write-extension-lock` pins enabled packages and their dependency closure to
versions, directories relative to the lock file, and SHA-256 digests for manifests,
modules, tests and documentation. Programmatic callers can pass a package-name
list as the second argument to `write-extension-lock!` without enabling them.
`enable-locked-extensions` verifies the complete data-only lock, constraints,
registered identities and effective source before queueing any activation.
Unsaved package buffers that differ from locked disk contents are refused. The
exact queued UTF-8 source is checked again against its pinned digest immediately
before evaluation, closing the gap between verification and execution.

Locked activation uses one dependency queue so failures roll back newly enabled
package registrations together. While a lock is active, subsequent enables must
match it; a changed lock must be explicitly enabled again. An already enabled
package with modified contributions must be disabled before locked activation.
`clear-extension-lock` removes this requirement for subsequent enables.
`persist-extension-lock` stages verified activation in init; review and save
selected customizations to reproduce it after restart. Locks pin local source,
not the entire mutable Chez heap or arbitrary package side effects. No package
sources are downloaded automatically. The digest helper uses Python's standard
library, already required by asynchronous project jobs.

## Binding-aware Scheme editing

At an identifier, **C-c r** (`rename-binding`) asks for a new name and opens a
read-only `*Rename*` preview. **x** applies the complete plan, **d** compares the
reviewed file with its proposed text, **RET** visits the captured occurrence,
**t** runs associated tests, and **u** safely undoes the applied batch. **M-?**
finds resolved references. `project-find-references` remains the lexical search
command. Local definition lookup and completion use the same scope model.

Rename distinguishes procedure/rest arguments, internal definitions, parallel and
sequential lets, recursive lets, named lets, multiple-value bindings, assignments,
shadowing and capture. It preserves comments, strings and quoted data, and follows
unquotes through nested quasiquotes. It links project libraries through `only`,
`except`, `prefix`, `rename`, reexports and explicit public aliases. An internal
rename preserves an explicit public alias; a bare export propagates through
importing prefixes and selectors. Rename a defining library binding or an explicit
local import alias; imports without a local alias declaration cannot be renamed
at the importing reference.

The analyzer does not expand user macros or evaluate source. Macro-generated
bindings, transformer scopes, non-run import phases, unavailable/ambiguous
libraries and uncertain forms are refused where they affect a rename. Script
files share a global only when its declaration is unique. This is a supported
binding subset, not general hygienic Scheme refactoring. Quoted command names,
test associations and other configuration metadata remain unchanged for review.

Project analysis runs in cancellable Scheme slices. Applying rechecks every
reviewed input, including disk and unsaved buffer contents. Required edits are
indivisible: one undo group per affected buffer, with whole-plan preflight and
rollback on an intermediate failure. Unopened affected files become unsaved
buffers. Later edits cause batch undo to refuse rather than overwrite them.

Source edits do **not** evaluate or save source. Automatic associated tests after
apply exercise the **existing live image**. Explicitly evaluate changed definitions
and rerun tests to verify their new behavior. The rename review keeps focus while
the automatic test report updates. See [the runtime contract](docs/RUNTIME.md) for
canonical extension APIs, recovery behavior and blocking-I/O boundaries.

## Installation, checks and license

```sh
just install
just uninstall
just test
```

With `PREFIX` unset, `just install` installs the launcher at
`~/.local/bin/eryx` and the runtime at `~/.local/lib/eryx`. Add `~/.local/bin`
to PATH to run `eryx` from any directory. `just uninstall` removes that installation.

To choose another installation prefix, pass it as a positional argument:

```sh
just install /some/prefix
just uninstall /some/prefix
```

The recipe parameter is named `destination`, but it means the **installation
prefix**, not the bin directory: `/some/prefix` produces
`/some/prefix/bin/eryx` and `/some/prefix/lib/eryx`. Use `just install ~/.local`,
not `just install ~/.local/bin`. The form `just install destination=...` is
treated as a literal path, not a named argument. If no argument is supplied,
the prefix defaults to `$PREFIX` when set, otherwise `~/.local`.

Existing destinations are
refused; uninstall verifies the installation marker and launcher before removing
the managed tree. Runtime dependencies must already be available on PATH.

Release checks have run on **macOS arm64 with Chez Scheme 10.4.1** and
**Ubuntu 26.04 arm64 with Chez Scheme 10.0.0**, including installation, the
bundled demo, and the compiled launcher in a controlling terminal.
`just test` includes Scheme, terminal, crash recovery, worker, and isolated
installation checks. No third-party test libraries are required.

Eryx is distributed under the [MIT license](LICENSE). See [Contributing](CONTRIBUTING.md)
for local checks and useful details to include in an issue.

`M-x revert-buffer` reloads the current file from disk and asks before discarding
unsaved edits. It preserves the buffer and clamps point to the new text; undo can
restore the previous contents. Missing files leave the buffer unchanged.

## Expanded editing and language tools

See the [parity implementation guide](docs/PARITY-PROGRESS.md) for the new motion,
mark rings/registers/bookmarks, text transformations, rectangles, narrowing,
query-replace/regexp, window policies, mouse, recursive minibuffer, hooks/advice,
overlays/folding and local LSP commands. The [roadmap](docs/PARITY.md) tracks which
capabilities are still partial or missing; full parity is an ongoing effort.

`just test-protocol` runs framing and regexp worker tests. `just test-lsp-real`
optionally exercises an installed `clangd`; set `ERYX_TEST_CLANGD` to select its
path. The normal `just test` does not require a language-server installation.

The [project website guide](docs/GITHUB-PAGES.md) covers local preview and GitHub Pages publishing.
