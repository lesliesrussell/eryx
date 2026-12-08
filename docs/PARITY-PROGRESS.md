# Editor parity implementation progress

Updated December 8, 2026. **The complete roadmap remains in progress.** This
checkpoint implements substantial slices of the motion, editing, UI and language
service foundations. [PARITY.md](PARITY.md) remains the capability checklist;
partial rows are not completion claims.

Gnus, all mail and TRAMP remain excluded. Eryx keeps its own name, a shared live
Chez image, ordinary buffers and the single echo/minibuffer line below the mode
line. No graphical backend or multiple-display/frame implementation is present.

## Navigation and registers

| Keys / command | Behavior |
| --- | --- |
| C-SPC; C-u C-SPC | Set a tracked mark; pop the local mark ring |
| C-x C-x | Exchange point/mark and activate the region |
| `pop-global-mark` | Visit bounded tracked marks across buffers in this workspace |
| M-g g / M-g c | Go to one-based line / character |
| `move-to-column`, M-m | Display column / indentation |
| M-a / M-e; M-{ / M-} | Sentence / paragraph motion |
| C-x [ / C-x ] | Page motion |
| C-M-a / C-M-e | Top-level Scheme form boundaries |
| C-M-d / C-M-n / C-M-p | Down / forward / backward list |
| C-M-k; `backward-kill-sexp` | Kill complete expressions |
| `subword-forward`, `subword-backward` | Camel case, acronyms and separators |
| `jump-back`, `jump-forward` | Source history with edit-tracking positions |
| C-x r SPC / j / s / i | Position register / jump / text register / insert |
| C-x r n / + / r / w | Number / increment / rectangle / window-layout register |
| C-x r m / b / l | Set / jump / list persistent file bookmarks |

Marks/registers are bounded or explicit session state; bookmarks persist as
validated Scheme data. Bookmarks follow live edits and attempt unique surrounding
context relocation after reopening. Ambiguous/missing context falls back to a
saved, clamped position with a message. Missing files are refused.

Word classification can add constituents through buffer-local `word-characters`.
`register-boundary-provider!` supplies an inherited mode-specific algorithm for
word/sentence/paragraph/page boundaries. Its procedure receives absolute position
and direction and must return a valid position in that direction. This is a useful
boundary API, not a full syntax-table implementation.

## Editing

Word/region case commands, character/word/line/expression transposition,
open/join lines, whitespace cleanup, tab stops, line sorting/deduplication,
comment/uncomment and paragraph fill/unfill are available through M-x. M-u retains
its numeric-prefix meaning; use `upcase-word` for uppercase conversion.

`overwrite-mode` replaces the next grapheme while typing, and `auto-fill-mode`
wraps at buffer-local `fill-column` when whitespace is typed. Their initial
implementations do not establish every tab/cell/count convention or comment-aware
prose behavior.

C-x r k/y/o/c/t kill/yank/open/clear/string rectangles. `copy-rectangle-as-kill`
and `delete-rectangle` are also available. Rectangle operations work in display
columns, expand tabs on edited rows and pad short rows when needed. A boundary
that splits a wide glyph refuses the entire edit before mutation. Rectangle
numbering is still missing. `C-x Space` / `rectangle-mark-mode` enables a
buffer-local `[Rect]` mode with visible column selection, including virtual
padding on short rows. `C-w` and `M-w` kill/copy rectangles, and `C-y` preserves
the shape of those kill-ring entries. Ordinary rectangle commands finish the
selection; `C-g` cancels it. Typing a single-line string replaces every selected
row as one edit; multiline replacements refuse before mutation. Rectangle
entries currently do not support `yank-pop`.

`narrow-to-region`, `narrow-to-defun` and `widen` retain absolute source positions
while hiding excluded text and fencing ordinary motion, search, edits and undo.
Saving writes the entire document. `call-with-saved-restriction` restores bounds
across exceptions and engine suspension. Normal trusted Scheme record mutation
is not a security boundary. Command-by-command restriction conformance remains
ongoing.

M-% (`query-replace`) reviews literal matches: y/space replace, n skip, ! replace
all, . replace and stop, ^ backtrack, q/RET finish. Accepted changes form one undo
group; cancellation retains accepted changes. `replace-string` applies all
literal replacements. `occur` shows retained-source matches.

`query-replace-regexp`, `replace-regexp`, `re-search-forward/backward` and
`occur-regexp` use a cancellable, bounded background worker. Moving away from its
source defers the result to `show-regexp-results`; source/restriction changes
refuse stale work. Invalid patterns and worker timeout leave source untouched.

The regexp subset supports ordinary character/range expressions, line anchors,
repetition, escaped groups/alternation/counts, word boundaries and backreferences.
Parentheses and vertical bars are literal unless escaped. Replacements accept
`\&`, `\1`–`\9` and `\\`. Common POSIX alphabetic classes currently use ASCII;
word constructs use the worker's Unicode word classification plus extra configured
constituents. Syntax/category-table constructs, point assertions, full dialect
compatibility and incremental regexp search remain unsupported. The worker caps
source/request size at 16 MiB, matches at 10,000 and matching time at two seconds.

## Windows, display, mouse and minibuffer

`balance-windows`, enlarge/shrink commands, directional `windmove-*`,
`swap-window-buffers` and `window-undo/redo` manipulate the existing split tree.
Saved window points and starts use markers. Layout and mark navigation histories
are isolated per workspace in memory.

```scheme
(add-display-rule! 'tests
  (lambda (document) (string=? (document-name document) "*Live Tests*"))
  'below '((slot . tests) (size . 1/3) (dedicated? . #t)))
```

Named predicates choose same/other/left/right/above/below display, with optional
slot reuse, exact size fraction, dedication and selection. First matching rule
wins. Side display preserves editing focus by default. `toggle-window-dedicated`
protects a window from accidental replacement. Ordinary auxiliary dismissal
continues to preserve buffers.

Mouse handling adds shift/drag selection, double-click words, triple-click lines,
wheel scrolling, divider resizing and contextual actions. `context-menu` is also
keyboard accessible. Cross-window drag/autoscroll, full mouse bindings and terminal
compatibility testing remain incomplete.

Recursive minibuffers retain parent text, point, callbacks, completion and search
context. M-x inside a prompt opens a child; accepting or cancelling returns to the
parent. `recursive-minibuffers?` controls this; recursion is capped at twelve
parents. Emergency recovery clears the prompt stack and unsafe custom UI/advice,
and restores built-in register bindings and writing modes.

## Decorations, folding and extension APIs

`make-marker`, `make-overlay`, `overlay-put!`, `overlay-remove!`, `delete-overlay!`,
`overlays-at`, `put-text-property!` and `get-text-property` expose tracked source
positions and ranges. Overlay properties include named face, priority, inline
before/after text, help text, read-only, invisible and intangible behavior.
Properties are registry entries so later overrides can be distinguished from
owned contributions. Normal text changes leave source bytes and save baselines
independent of display metadata.

`fold-region`, `fold-sexp`, `unfold-at-point` and `unfold-all` use invisible ranges
with placeholders; normal motion skips intangible interiors. The renderer skips
fully hidden rows. Folding remains line-oriented at multiline boundaries, rather
than a complete arbitrary display-object layout engine. Copy/undo of text
properties, richer insertion/stickiness behavior and arbitrary graphical objects
remain future work.

Hook APIs now accept integer ordering depth and buffer-local ownership, with
pre-command, before-change, kill and before/after-revert events in addition to
existing lifecycle hooks. Before-change/revert hooks can veto without performing
the requested edit. Same-event recursion stays guarded and throwing hooks disable
themselves. Additional window/process events are still needed.

```scheme
(add-buffer-local-hook! 'before-change 'my-check
  (lambda (event context) (message! "About to edit")) -10)
(define (my-command) (message! "Example command"))
(advice-add! 'my-command 'trace 'before
  (lambda arguments (log-evaluation! "Running my-command")) 0)
(advice-enable! 'my-command 'trace #f)
```

Named advice supports before/after/around, argument/result filters, depth,
replacement, enable/disable and removal. Ordinary registry restoration immediately
changes advice behavior. Existing arbitrary shared-object mutation and direct
redefinition limitations still apply; this is not Elisp compatibility or heap
rollback.

## Local language servers

M-x `lsp-start` reads an explicit Scheme argv list, for example `("clangd")` when
that executable is already installed. No server is downloaded automatically.
Connections are scoped to project/language, and `language-id` can override file
extension inference. `lsp-stop`, `lsp-restart` and `list-language-servers` manage and
inspect connections. Supervisors terminate their child group after stop/editor
exit; graceful protocol shutdown and dynamic registration remain open.

Ordinary completion, definition lookup and `find-references` choose a ready LSP
backend for non-Scheme buffers. Scheme keeps its local Chez tooling by default;
set buffer-local `language-backend` to `lsp` or `chez` to choose explicitly.

Available explicit commands include completion, hover, signature help,
definition/references, document/workspace symbols, diagnostics, rename, formatting,
resolved text-only code actions, semantic tokens, inlay hints and line folding.
Capabilities are negotiated; unavailable or unsupported forms are reported.
Snippet completions, completion commands, lazy symbol/action resolution,
command-bearing actions, code lenses, file create/rename/delete workspace edits
and the full LSP feature surface are not implemented.

Formatting, rename and supported actions produce `*Language Edits*`: x applies,
d diffs, u batch-undoes. They use existing preflight/rollback and leave buffers
unsaved and Scheme source unevaluated. Versioned inputs and project signatures
reject stale work. UTF-8/UTF-16/UTF-32 positions are converted explicitly; positions
splitting encoded characters are refused. Diagnostics/tokens/hints use overlays;
stale server decorations expire on edits rather than remaining authoritative.

## Reviewed directory operations

Directory buffers support `m`/`u` to mark/unmark, `U` to clear marks, `C` to copy,
`R` to rename, `D` to delete and `M` for octal permissions. Operations use marked
entries, falling back to the entry at point. Marks remain visible after refresh.
Each action first creates a normal read-only `*File Operations*` review buffer;
`x` applies, `u` undoes and `r` recovers an interrupted journal. No source buffer
is saved. Refresh directory listings with `g` after a batch.

Scanning and mutation run in a supervised Python worker. Chez owns commands,
marks, policy, review buffers and file-entry-point guards. Source content and
identity are checked before mutation; destinations must be absent and publication
uses the platform's exclusive rename primitive. Failed batches attempt rollback.
Undo/recovery refuse externally changed targets or newly occupied source names.
Deletion moves entries into the private journal directory; copy undo retains the
created copy there. No purge or permanent-delete command is provided.

Use `cancel-file-operation` to request cancellation, `show-file-operation` to
return to the result, and `load-file-operation-journal` to inspect a retained
`plan.json` after restart. Cancellation can require explicit recovery: process
termination may interrupt rollback. The journal describes each operation and
reverse-operation intent; it does not make an entire batch atomic against
unrelated external writers or promise power-loss durability of source data.

Current limits: source, destination and journal must share a filesystem. Up to
1,000 selected sources, 50,000 nodes and 2 GiB scanned per tree. Special nodes
are refused. Permission changes retain owner read access and directory traversal
so snapshot verification and undo remain possible. Rename/delete and their restoration require affected file buffers
to be killed first, including buffers in stored workspaces. Copy accepts a
visiting source; its destination must be unvisited before apply/undo. Active or
stored project roots cannot be moved/deleted. Busy paths are guarded against
open/save/save-as/revert through editor commands. Direct Scheme filesystem calls
and external programs remain under the caller's control. Journal discovery,
space reclamation, cross-filesystem work, visiting-buffer retargeting and
editable directory listings remain open.

## Evidence and remaining work

Focused suites currently cover **139 parity**, **45 language-server**, and **10
asynchronous regexp** checks, plus Python framing/regexp tests. Existing Scheme,
PTY, crash/concurrency and install suites have been rerun during implementation;
the earlier checkpoint passed **1,588 Scheme checks**, eight Python protocol/regexp tests,
real clangd integration and isolated install checks. The full existing terminal,
focused parity/rename terminal and crash/concurrency suites passed. Remote Ubuntu
CI has not been observed from this checkout. A real
locally installed clangd passed initialization, synchronization, definition and
hover checks. This is one real server, not a server compatibility matrix.

Directory operations add **13 Scheme** and **13 Python filesystem** checks. The
combined Scheme total was **1,601** before the recenter, rectangle mark and
everyday init additions; the current total is **1,643**; the Python protocol/regexp/filesystem total
is **21**. A separate real-terminal test covers marking, copy preview, apply and
undo using disposable files.

The everyday [init example](../examples/init.ss) has 15 startup-evaluator checks
covering reload idempotence, existing/new buffer defaults, unchanged source,
explicit cleanup/undo and no automatic process startup. A real terminal workflow
also verifies startup, personal keys, reload and edit-init. The rectangle/recenter
PTY workflow exercises `C-x Space`, `C-w`, shaped `C-y`, cancellation and repeated
`C-l` through middle/top/bottom. Rectangle highlighting includes virtual padding;
normal editing suites continue to cover linear selection.

The new PTY workflow exercises goto/mark, rectangle undo, query replace,
narrow/widen and layout history through actual keys. The full existing terminal
suite also passed after display integration. A prefix-help regression caused by
the new register prefix was reproduced and fixed by retaining the canonical
prefix dispatch while allowing deeper scoped bindings.

Still open: graphical frames/display backend, remaining UI surfaces, complete
motion/editing conformance, remaining directory workflows, interactive merge, indirect
buffers, richer macros/snippets/abbreviations, general syntax/language modes,
spelling/tables/markup/help, advanced debugging, package archives and the remaining
LSP features. No feature count or check count is a compatibility percentage.
