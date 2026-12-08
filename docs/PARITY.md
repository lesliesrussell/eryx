# Eryx editor parity roadmap

Scope agreed December 8, 2026: pursue broad parity with the familiar editor's UI,
motion, editing, programming tools and extension facilities. Eryx remains a Chez
Scheme editor whose own behavior can be changed in its running image.

**Excluded:** Gnus, every kind of mail functionality, and TRAMP. Do not implement
mail transports, readers, composition or remote-file access as part of this plan.
Local subprocesses and local language servers are in scope.

Keep the Eryx product/API naming. Preserve the one-line echo/minibuffer area below
the mode line; full results belong in ordinary buffers. Familiar command names and
key conventions are desirable. Keep the existing choice of M-u as an alternate
universal argument; case conversion needs another accessible binding.

This is a repository audit and implementation backlog, not a declaration of full
compatibility. Reference material: [the editor manual](https://www.gnu.org/software/emacs/manual/html_node/emacs/index.html)
and [the Eglot manual](https://www.gnu.org/software/emacs/manual/html_mono/eglot.html).
The roadmap groups editor behavior, not the entire third-party package ecosystem.
It does not add an Elisp interpreter or require exact internal API equivalence.

## Reading the checklist

- **Implemented:** the stated, deliberately bounded behavior exists in source and
  has existing regression coverage. It does not mean exhaustive parity.
- **Partial:** a useful implementation exists, but an identified part is missing.
- **Missing:** no implementation was found in the current source/command registry.

The audit inspected the current bootstrap, live command registry, modules and
existing tests. It includes the `revert-buffer` addition and the implementation slices recorded
in [PARITY-PROGRESS.md](PARITY-PROGRESS.md). Status updates distinguish working
subsets from remaining parity work; the roadmap is still in progress. Evidence paths below are relative to
the repository root; representative suites are listed after each area.

## UI, input and display

| ID | Capability | Status | Repository evidence / remaining work |
| --- | --- | --- | --- |
| U01 | Named buffers, selected window, independent point/start, per-window mode lines | Implemented | `src/windows.ss`, `src/buffers.ss`; shared-buffer positions track edits. |
| U02 | Split/delete/cycle windows and persist layouts | Implemented | `src/windows.ss`, `src/session.ss`; below/right splits, other-window, delete-window/delete-other-windows. |
| U03 | Window resizing, balancing, directional selection, swapping and layout undo | Implemented | `src/window-tools.ss`: resize/balance, directional selection, swap, tracked-point layout undo/redo. Graphical resizing is separate. |
| U04 | Buffer display rules, reusable/side/dedicated windows and reliable dismissal | Partial | `src/display-rules.ss`: named predicates, same/other/side-window actions, slots, dedication and focus policy; persistent per-frame policy and richer rule options remain. |
| U05 | One-line echo area and normal messages/help/results buffers | Implemented | `src/windows.ss`, `src/eryx.ss`; preserve this layout. |
| U06 | Minibuffer editing, completion selection, history and cancellation | Partial | `src/minibuffer-stack.ss` adds recursive prompt input/callback restoration; completion category/predicate contracts and broader conformance remain. |
| U07 | Keymaps, prefixes, numeric arguments, live rebinding and key discovery | Partial | `src/eryx.ss`, `src/modes.ss`, `src/discovery.ss`; argument meanings are command-specific and incomplete; terminal key normalization needs a compatibility matrix. |
| U08 | Themes, named faces, live previews and configurable mode-line/gutter providers | Implemented | `src/themes.ss`, `src/theme-browser.ss`, `src/components.ss`; terminal text faces and named providers. |
| U09 | Gutter, absolute/relative/visual numbering, wrapping and visual-line motion | Implemented | `src/gutter.ss`, `src/piece-display.ss`, `src/polish.ss`; keep logical and display positions distinct. |
| U10 | Mouse selection, drag, wheel, mode-line controls and window dividers | Partial | `src/mouse.ss`: click/shift/drag selection, double/triple clicks, wheel, divider resizing and contextual menu. Cross-window drag/autoscroll and platform matrix remain. |
| U11 | Persistent text properties, overlays, invisible ranges and priority composition | Partial | `src/decorations.ss`: tracked priorities, faces, inline strings, read-only ranges and invisibility. Property copy/undo, arbitrary display objects and complete multiline layout remain. |
| U12 | Header/tab lines, buffer tabs, menu bar, contextual menus and toolbars | Partial | Keyboard-accessible contextual actions exist in `src/mouse.ss`; header/tab lines, tab bar, menu bar and toolbars remain missing. |
| U13 | Multiple frames and independent displays | Missing | One controlling terminal/event loop; debugger stack frames are unrelated. Define shared-buffer/image semantics before adding displays. |
| U14 | Graphical display: fonts, images, tooltips, child surfaces, scrollbars | Missing | Current renderer is terminal-only. Keep a separate backend milestone; do not require graphical widgets for terminal workflows. |
| U15 | International input, encodings/EOL choices, bidi and accessibility | Partial | Unicode clusters/cell geometry and UTF-8 behavior exist; input methods, bidi layout, explicit coding systems and accessibility integrations need design and tests. |

Evidence: `tests/eryx.ss`, `tests/daily.ss`, `tests/customization.ss`,
`tests/reshape.ss`, `tests/terminal.py`.

## Motion, point, mark and navigation

| ID | Capability | Status | Repository evidence / remaining work |
| --- | --- | --- | --- |
| M01 | Character/word/line/buffer motion, display columns and negative counts | Partial | Core motions and signed counts exist; `src/eryx.ss` now supports live word constituents and `src/motion.ss` mode boundary providers. Complete command/boundary conformance remains. |
| M02 | Sentence, paragraph and page motion; matching marking/killing commands | Partial | `src/motion.ss`: sentence/paragraph/page motion, marking and killing with signed counts and mode providers; sophisticated prose/abbreviation rules remain. |
| M03 | Expression/list motion and structural selection | Partial | List/down/up/defun motion and kill-sexp now complement structural transforms; broader malformed-source and language syntax behavior remains. |
| M04 | Explicit goto line/character/column, indentation and subword motion | Implemented | `src/motion.ss`: one-based goto line/character, display column, indentation, camel-case/acronym/underscore subwords; tested bounded behavior. |
| M05 | Mark activation, exchange point/mark, local/global mark rings | Implemented | `src/positions.ss`: tracked current mark, exchange, local/global rings; prefix set-mark pops local marks. Rings are bounded session state. |
| M06 | Named registers for positions, text, rectangles, numbers and layouts | Implemented | `src/positions.ss`: named position/text/rectangle/number/window registers with familiar C-x r sequences; registers are session state. |
| M07 | Persistent bookmarks and navigable location history | Partial | `src/bookmarks.ss` persists/relocates file bookmarks; source back/forward history now tracks edits. Forward history persistence and broader relocation policies remain. |
| M08 | Scrolling without moving point, other-window scrolling and horizontal scroll | Partial | Mouse wheel scrolling preserves focus and moves point only to keep it visible; complete independent keyboard/other-window/horizontal policies remain. |

Evidence: `tests/eryx.ss`, `tests/advanced.ss`, `tests/daily.ss`,
`tests/customization.ss`.

## Editing and text transformation

| ID | Capability | Status | Repository evidence / remaining work |
| --- | --- | --- | --- |
| E01 | Insert/delete, bracketed paste, grouped undo/redo | Implemented | `src/core.ss`, `src/text.ss`, `src/editing.ss`; persistent text tables, grouped edits and redo. |
| E02 | Kill ring, append consecutive kills, yank/yank-pop | Implemented | `src/eryx.ss`; protected yank context and bounded ring. |
| E03 | General marker positions that track edits with insertion affinity | Implemented | `src/positions.ss`: marker affinity, replacement collapse, whole-text/undo tracking, killed-buffer detachment and batch rollback snapshots. |
| E04 | Transpose characters/words/lines/expressions; case conversion | Partial | `src/text-commands.ss`: character/word/line/expression transposition and word/region case conversion. Full count/edge behavior still needs conformance work; M-u remains a prefix. |
| E05 | Whitespace repair, join/open/split lines and overwrite mode | Partial | Open/join lines, horizontal/blank/trailing whitespace, tab stops and grapheme overwrite mode exist; broaden tab/cell/negative-count semantics. |
| E06 | Fill/unfill paragraphs, auto-fill, justification and comment-aware filling | Partial | Explicit paragraph fill/unfill and auto-fill minor mode exist; comment-aware filling, justification and richer prose handling remain. |
| E07 | Rectangle selection, copy/kill/yank, open/clear/string/number rectangles | Partial | Atomic copy/kill/delete/yank/open/clear/string rectangles handle tabs, short rows and wide-glyph refusal. `C-x Space` rectangle mark mode, column highlighting and ordinary kill/copy/yank integration are implemented; numbering and rectangle yank-pop remain. |
| E08 | Narrow/widen, narrow-to-region/definition, temporary restriction | Partial | `src/restrictions.ss`: tracked bounds, clipped display, normal motion/search/edit/undo guards and saved restrictions. Broaden command-by-command restriction conformance. |
| E09 | Incremental search, regexp search, query-replace and replacement history | Partial | Literal query-replace has skip/all/backtrack/grouped undo; `src/regexp.ss` adds cancellable regexp search/query/replace/occur for a documented subset. Incremental regexp and full syntax-table semantics remain. |
| E10 | Keyboard macros, counts, naming, persistence and repeat | Partial | `src/macros.ss`; recording/replay/repeat exist; counters, query points, step/edit macro and richer repeat maps missing. |
| E11 | Abbreviations, dynamic text expansion and snippet fields | Missing | Scheme identifier completion is not text expansion or snippet navigation. |
| E12 | Comment/uncomment, region operations, sorting, alignment and text conversion | Partial | Line comment/uncomment, sorting/deduplication, whitespace repair and case conversion exist; alignment and broader mode-specific conversion remain. |
| E13 | Structural Scheme transforms and indentation | Partial | Slurp/barf/wrap/raise/splice and region/buffer/sexp indentation exist; extend malformed-source behavior, syntax customization and coverage. |
| E14 | Undo selection/region policy and clean-state semantics | Partial | Grouped undo is implemented; selective/region undo and explicit conformance across revert/save/async batches need specification. |
| E15 | Multiple cursors and coordinated edits | Missing | Additional requested editing depth, not a prerequisite for single-point command correctness. Build on markers and atomic batches. |

Evidence: `tests/core.ss`, `tests/editor.ss`, `tests/advanced.ss`,
`tests/workbench.ss`, `tests/workflows.ss`, `tests/bindings.ss`.

## Buffers, files, directories and projects

| ID | Capability | Status | Repository evidence / remaining work |
| --- | --- | --- | --- |
| B01 | Visit/save/write/revert files, modified-buffer confirmation | Implemented | `src/buffers.ss`, `src/commands.ss`; revert is undoable, stale confirmations refuse, missing disk files preserve text. |
| B02 | Buffer list with filtering/grouping, marks and bulk actions | Partial | Buffer menu visits/kills; no rich sorting/filtering/grouping or marked bulk workflow. |
| B03 | File backups, auto-revert notification and recent-file navigation | Partial | Atomic save, conflict checks, autosave/session recovery exist; backup policies, file watching/auto-revert mode and recent-file list missing. |
| B04 | Directory editor: mark/copy/rename/delete/chmod/batch operations | Partial | `src/directory.ss` and `src/directory-operations.ss` provide marks, reviewed copy/rename/retained-delete/chmod, conflict checks, journal undo/recovery and supervised scans. Cross-filesystem moves, editable listings, visiting-buffer retargeting and broader directory commands remain open. |
| B05 | Indirect/shared-text buffers and cloning | Missing | Windows share a document, but separate buffer identities cannot yet share text with independent restrictions/settings. |
| B06 | Buffer/file diffs, interactive merge and patch application | Partial | `src/buffer-diff.ss` provides snapshot comparisons/navigation; no merge session, conflict resolution or patch application workflow. |
| B07 | Project roots, file search, grep, references and workspaces | Partial | `src/project.ss`, `src/project-index.ss`, `src/workspaces.ss`; useful local-project workflows, not a general project backend interface. |
| B08 | Version control workflow | Partial | `src/git.ss` status/diff/file and hunk staging exist; commit/log/blame/branch/merge interfaces missing. |
| B09 | Shell commands, region filters and interactive terminals | Partial | `src/jobs.ss` supervised compilation/tests/grep exist; region replacement/filtering, interactive shell and terminal modes missing. |

Evidence: `tests/editor.ss`, `tests/workflows.ss`, `tests/evolution.ss`,
`tests/terminal.py`, `tests/resilience.py`, `tests/rename_terminal.py`.

## Programming and LSP

| ID | Capability | Status | Repository evidence / remaining work |
| --- | --- | --- | --- |
| P01 | Major/minor modes, inherited maps and buffer-local options | Implemented | `src/modes.ss`, `src/components.ss`; bounded current mode/option API. |
| P02 | General syntax tables, language modes and incremental parsing backends | Partial | Scheme reader/highlighter is implemented; general syntax classification and non-Scheme language backends missing. |
| P03 | Completion/hover/signatures/definitions/references through shared providers | Partial | Ordinary completion/definition/references can select local Chez or connected LSP services; hover/signatures exist. A general third-party service-provider contract remains. |
| P04 | Diagnostics, next-error, compilation and tests | Partial | Version-matched server diagnostics now join existing reports and overlays. General multi-producer diagnostic navigation still needs consolidation. |
| P05 | LSP transport, server configuration and lifecycle | Partial | `src/lsp.ss` and `scripts/lsp_transport.py`: bounded framed local stdio, project/language connections, request IDs/cancellation/timeouts, crash handling and restart. Graceful shutdown/dynamic registration and broader server coverage remain. |
| P06 | LSP document synchronization and coordinates | Partial | Versioned open/change/save/close, full and whole-range incremental updates, local URIs and negotiated UTF-8/16/32 coordinates exist; broaden sync/save capability and encoding/EOL edge coverage. |
| P07 | LSP completion, hover, signatures and cross-reference navigation | Partial | Async plain-text completion, hover/signatures and definition/reference navigation use ordinary buffers. Snippets, lazy resolution and broader provider unification remain. |
| P08 | LSP diagnostics, symbols, formatting, rename and code actions | Partial | Diagnostics/symbols plus previewed formatting/rename/resolved text code actions use shared batch guards. Command-bearing/lazy actions and resource operations remain unsupported. |
| P09 | LSP semantic tokens, inlay hints, folding and code lenses | Partial | Semantic token faces, inline hints and line folding use tracked decorations. Code lenses, refresh scheduling and full geometry/composition coverage remain. |
| P10 | Live Chez evaluation, inspection, reload and tested changes | Implemented | `src/evaluation.ss`, `src/reload.ss`, `src/live-change.ss`, `src/live-versions.ss`; shared-image behavior with documented rollback limits. |
| P11 | Debugger with breakpoints, stepping and external debug adapters | Partial | `src/debugger.ss` inspects retained Chez error frames and evaluates locals; interactive stepping/breakpoints and DAP missing. |
| P12 | Binding-aware Scheme refactoring | Partial | Supported scope/library rename and references exist; hygienic macro expansion/transformer phases remain deliberately unsupported. |

Evidence: `tests/development.ss`, `tests/workbench.ss`, `tests/bindings.ss`,
`tests/live-development.ss`, `tests/reshape.ss`, `tests/evolution.ss`.

## Hooks, customization and discoverability

| ID | Capability | Status | Repository evidence / remaining work |
| --- | --- | --- | --- |
| X01 | Named lifecycle hooks, ownership, recursion guards and failure handling | Partial | Ordered global/buffer-local hooks now include pre-command, before-change, kill and revert with veto rules. Window/process events and complete conformance remain. |
| X02 | Named advice with before/after/around/filter composition | Partial | `src/advice.ss`: named before/after/around/argument/result filters, depth and enable/disable. Broaden reload/redefinition and ownership conformance. |
| X03 | Live command/function/variable/key/mode inspection and searchable help | Implemented | `src/discovery.ss`, `src/inspect-ui.ss`, `src/language.ss`; current Scheme sources and command metadata are inspectable. |
| X04 | Customization persistence and safe local/directory settings | Partial | `src/customization.ss` stages selected init changes and locals; directory-local values, trust validation and richer option schemas missing. |
| X05 | Local extensions with dependencies, owned contributions and source locks | Implemented | `src/extensions.ss`, `src/package-lock.ss`; local packages only. |
| X06 | Package archives, installation/update workflow and compatibility metadata | Missing | Keep separate from local package correctness; no mail/remote-file subsystem required. |
| X07 | Integrated manuals, help navigation, tutorials and command examples | Partial | Editable tutorial and command help exist; cross-linked manuals/history/search need a coherent help browser. |
| X08 | Outline/folding, text/markup/table editing and spelling | Partial | Tracked source folding exists. Outline/table/markup/spelling modes remain missing. |

Evidence: `tests/customization.ss`, `tests/reshape.ss`, `tests/workflows.ss`,
`tests/live-development.ss`, `tests/evolution.ss`.

## Implementation sequence and acceptance gates

Each stage should land as reviewable vertical slices, retaining the live Chez
workflow. Status rows above remain open until their stated acceptance behavior is
implemented and verified; a registered command name alone does not complete a row.

| Stage | Rows / work | Depends on | Acceptance gate |
| --- | --- | --- | --- |
| 1. Point and ordinary editing | E03, M02–M07, E04–E06, E12; refine M01/M03 | Existing grouped edits | Marker insertion affinity and deletion adjustment; positive/negative/zero counts; point/mark exchange and ring traversal; transpose/case/fill undo as one command; modes can define word/paragraph/comment behavior. |
| 2. Region and search depth | E07–E09, E14; regexp/query-replace | Stage 1 markers and boundary APIs | Rectangle round trips across tabs/wide glyphs/short lines; narrowing blocks motion/search/edit outside restriction; query skip/replace/all/backtrack/cancel; one coherent undo policy and no unintended disk writes. |
| 3. Window/minibuffer and hooks | U03/U04/U06/U07/U10, M08, X01/X02 | Stage 1 markers; existing window tree | Resize/balance/directional selection/layout undo preserve each window's point; display rules respect focus/dedication; nested prompt cancellation restores its parent; ordered local hooks/advice reload without duplication; hook failures have specified outcomes. |
| 4. Shared language services and LSP foundation | P02–P06, U11 | Markers, edit notifications, async process path; can overlap stages 2–3 | A mock server exercises fragmented/coalesced frames, Unicode positions, document versions, cancellation, out-of-order replies, malformed responses, crashes and restart. Typing/C-g stays responsive; stale replies never edit current text. |
| 5. End-to-end programming features | P07–P09, P04/P12 refinements | Stage 4; shared edit batches; decorations | A real local server provides completion/hover/navigation/diagnostics; formatting/rename/code-action previews span unsaved and unopened files; stale/version/read-only conflicts refuse the whole edit; batch undo works. Unsupported capabilities fall back cleanly. |
| 6. File/project workbench | B02–B09, E10/E11 | Markers, shared batch edits, stage 3 display policy | Marked directory operations preview targets and refuse conflicts; bookmark relocation survives edits/restart; indirect buffers share text with independent state; merge/filter/macro workflows have explicit cancellation and undo boundaries. |
| 7. Rich display and editing modes | U12/U15, X04/X07/X08, language modes | Decorations, syntax APIs, stage 3 hooks/UI | Keyboard-accessible menus/tabs/help, folding that does not alter text, mode-specific filling/commenting, coding/EOL round trips, Unicode/input-method and accessibility acceptance cases. |
| 8. Frames and graphical backend | U13/U14; remaining display parity | Stable buffer/window/display separation | Two displays share buffers/image but retain independent focus/layout; closing one preserves buffers and the other display; native font/image/clipboard/menu behavior has backend-specific tests. Terminal backend still passes its suite. |

LSP should begin with a deterministic mock-server suite and one explicitly chosen
real server. No server is bundled or downloaded implicitly. Its settings, lifecycle
and capabilities must be visible from Scheme and ordinary inspectable buffers.
Reserve exact protocol-version/encoding choices for implementation against the
then-current specification; do not silently approximate positions.

## Cross-cutting acceptance requirements

- Familiar keys resolve through one inspectable precedence model. Keep a command
  conformance table for counts, region behavior, read-only buffers, restriction,
  mark activation, cancellation, repeat and undo grouping.
- New editing operations use the canonical text API; async/multi-file operations
  use versioned snapshots and shared batch validation. Track markers, windows,
  decorations and restrictions together rather than adding unrelated offset fixes.
- UI, hooks, language backends and providers remain redefinable from Chez. Named
  ownership prevents duplicate registrations after reload. Emergency recovery and
  data preservation remain available after a broken customization.
- Keep long-running work off blocking UI callbacks. Chez fuel does not preempt OS
  calls; see [RUNTIME.md](RUNTIME.md). Measure typing latency during server traffic,
  large buffers, project scans and decoration updates; report percentiles and
  workload, not just parser/frame microbenchmarks.
- Add focused Scheme checks, mock protocol/process tests and real PTY workflows
  appropriate to each slice. Graphical behavior needs graphical tests; terminal
  assertions alone cannot establish it.
- Preserve the current exclusions and distinguish implemented behavior from a
  future plan in user-facing documentation. Do not market a compatibility
  percentage from the number of checked boxes.

## Foundation slice and continuation

Tracked markers, exchange point/mark, local/global mark rings, registers, goto
commands and sentence/paragraph motion have been implemented as the foundation. These make everyday
navigation more complete and provide the position model needed by rectangles,
narrowing, bookmarks and asynchronous LSP operations. Develop LSP transport and
mock-server coverage alongside this foundation once its edit notification contract
is defined.
