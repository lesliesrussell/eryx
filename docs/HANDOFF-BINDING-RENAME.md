> Historical handoff, archived December 8, 2026. Its original scope, commands,
> counts and tracker notes describe an earlier checkpoint. Start with
> [the current handoff](../HANDOFF.md) for continuation.

# Eryx handoff: binding-aware rename and working inside Eryx

Prepared December 7, 2026; implementation authorized subsequently. The original
plan below is preserved as acceptance context. The implementation and verification
update is in [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md); remaining limits are
recorded there and in [docs/RUNTIME.md](docs/RUNTIME.md).

## Objective and product constraints

Eryx is a terminal editor written in Chez Scheme that can change its own commands,
keymaps, modes and UI while running. Keep that shared live image central. Keep the
Eryx name, familiar buffer/window/key conventions, and the one-line message area
below the mode line. Do not add a permanent output panel.

Next, implement binding-aware Scheme rename while using Eryx to develop and
exercise the feature. Improve completion, window focus or responsiveness when
actual work exposes a concrete problem. Do not expand this into an unrelated
feature list.

## What must be delivered

1. Distinguish a declaration and its references from identically spelled names
   in other scopes, including nested shadowing and capture by a proposed new name.
2. Distinguish local, top-level and imported bindings. Handle library import/export
   relationships only where identity can be established; report ambiguity.
3. Preserve comments, strings and literal quoted data. Quasiquote needs explicit
   nesting/unquote handling; do not treat all quoted-looking forms alike.
4. Preview exact affected ranges in unsaved buffers and project files before any
   application. Explain unsupported or ambiguous cases instead of guessing.
5. Recheck all source snapshots before editing. Apply as one undo group per
   buffer, with a safe batch undo and no implicit source-file saves.
6. Run the associated tests after applying the edit. Keep text undo distinct from
   live binding restoration: editing source does not automatically evaluate it.
7. Demonstrate a real edit → preview → apply → test → inspect diff → undo cycle
   through Eryx, and a separate explicit evaluate/test cycle when changing its
   running implementation.

## Existing code to examine first

| Area | Files | Use and limitation |
| --- | --- | --- |
| Annotated reading and locations | `src/language.ss`, `src/scheme.ss` | Reader spans and retained snapshots; spelling is not binding identity. |
| Lexical completion | `src/completion.ss` | Walks common local binding forms; useful examples, not a complete resolver. |
| Project index | `src/project-index.ss` | Cached definitions and token positions, bounded background work; references are explicitly lexical. |
| Previewed batch edits | `src/project-replace.ss` | Selection, stale checks, grouped undo and partial-failure recovery. Literal replacement must not become the semantic rename engine. |
| Text and undo | `src/text.ss`, `src/core.ss`, `src/model.ss` | Persistent piece tables and buffer-local undo. |
| Diff views | `src/buffer-diff.ss` | Captured buffer/buffer and file/buffer comparisons with source navigation. |
| Live development | `src/live-change.ss`, `src/change-impact.ss`, `src/live-versions.ss` | Explicit evaluate/test workflow and guarded version restoration; impact analysis remains conservative and lexical. |
| Tests | `src/live-tests.ss`, `tests/reshape.ss`, `tests/evolution.ss` | Live test definitions, test associations and workflow checks. |
| UI integration | `src/components.ss`, `src/modes.ss`, `src/workbench.ss` | Named views, modes and providers. Prefer a clear integration point over another replacement of an existing global procedure. |

`src/bootstrap.ss` determines load order. Its conservative reload dependency chain
is not a semantic Scheme dependency graph. All code shares the interaction
environment. `filter-map` is a repository helper accepting one input list.

## Suggested implementation slices

### 1. Binding identity and local rename

Create one reusable analysis layer that returns binding identities, declaration
spans, reference spans, scope relationships and unresolved forms. Preserve source
locations rather than rewriting code through a pretty-printer.

Start with an explicitly supported subset: procedure formals, dotted/rest formals,
`case-lambda`, `let`, `let*`, `letrec`, `letrec*`, named `let`, and value-binding
variants. Specify initializer visibility, internal definitions and `set!` targets.
Detect both renaming into an existing binding and capture of an existing free
reference. Respect syntactic keyword shadowing, or refuse cases where it makes
the form's meaning uncertain.

Use table-driven examples with identical spellings in different scopes. Do not
claim hygiene or macro semantics from a raw symbol walk. Avoid evaluating source
or executing user macros to perform the default analysis.

### 2. Preview, apply and undo

Build immutable edit plans over reviewed snapshots. Reuse or extract the batch
replacement guards instead of duplicating another multi-buffer mutation protocol.
Validate all ranges and all targets before changing any buffer. Handle read-only,
closed, externally changed and newly modified targets as a whole-plan refusal.
Exercise failure after an intermediate edit and verify that earlier edits revert.

### 3. Libraries and project-wide identity

Add library names, exports, imports, `only`, `except`, `prefix` and `rename` import
sets with a declared phase model. Distinguish exported aliases from internal names.
Preserve unchanged importing names where the export alias remains stable. Show
ambiguous or unavailable libraries explicitly. Unsupported macros, generated
bindings, syntax scopes and runtime `eval` need honest boundaries.

Keep indexing cancellable and incremental. A cache of token spellings must not
be silently relabelled as a binding-aware reference index.

### 4. Develop and assess through Eryx

Use isolated state and the internal clipboard. Open the implementation and tests
in Eryx, make a small real change, evaluate explicitly, run associated tests,
inspect failures and diffs, and restore/undo it. Record which steps actually ran
inside Eryx versus through external tools. Scripted terminal integration checks
are evidence of exercised workflows, not evidence of full-day interactive use.

Record concrete friction: candidate selection, unwanted window changes, cursor
placement, message clarity, cancellation, large buffers, indexing and repeated
preview/apply/undo. Fix reproduced problems and add focused regression coverage.

## Acceptance cases

- Nested same-name bindings; outer references; a proposed name that captures a
  reference; procedure shorthand and rest arguments.
- Differences between parallel `let`, sequential `let*`, recursive bindings,
  named-let initializers/body and multiple-value bindings.
- Internal definitions, assignments, Unicode and reader-escaped identifiers.
- Comments, strings, datum comments, quote, nested quasiquote and unquote.
- Libraries with duplicate exported spellings, import aliases and prefixes;
  unavailable or unsupported macro-generated bindings.
- Unsaved visiting files, unopened files, source changes after preview, disk
  conflicts, read-only targets, cancellation and failures partway through apply.
- Correct single-buffer undo, safe cross-buffer undo, and refusal after later edits.
- Relevant tests selected without treating associations as proof of correctness.
- A real pseudo-terminal cycle, including window/focus behavior and restart of
  persisted state. No source files saved implicitly.

## Validation and continuation notes

Run `make test-scheme`, `python3 tests/terminal.py`, and `python3 tests/resilience.py`.
PTY tests require real terminal access and may require sandbox escalation.
The previous completed implementation reported 1,348 Scheme checks plus terminal
and crash/concurrency suites passing; see `ASSESSMENT.md` for this turn's fresh
verification and measurement limits.

Use `chez --script benchmarks/editor.ss 1000 10000` and
`chez --script benchmarks/storage.ss` for comparisons. These exclude terminal I/O
and do not establish end-to-end latency or peak resident memory.

At the original handoff there were no tracked files or commits in this repository.
The subsequently authorized baseline is commit `f57c06f`.
Do not bulk-add the workspace: `.DS_Store`, `.omc/` and `manuscript.json*` are
unrelated material. The existing beads tracker returned no ready or in-progress
issues during this handoff. No issues were opened or tracker initialized. This
explicitly requested file is the continuation record for the proposed work.

Do not describe live-change rollback as heap rollback. New identifiers, syntax,
mutations inside shared objects and external effects can remain. Package locks
pin local source bytes; they do not reconstruct an arbitrary live image.
