# Eryx: assessment of the current implementation

Historical assessment, December 7, 2026, before the authorized implementation.
See [the implementation update](docs/IMPLEMENTATION.md) for resolved gaps and fresh
verification. Findings below describe the assessed baseline.

This review reads the current code, reruns its suites,
refreshes existing benchmarks and probes specific semantic boundaries. No editor
features or fixes were implemented during this assessment. The next-feature plan
is in [HANDOFF.md](HANDOFF.md).

## Overall judgment

Eryx is a working, substantially tested, self-extensible terminal Scheme editor.
The original goal is visibly implemented: user code and editor code share Chez's
interaction environment, and commands, keymaps, modes, UI providers and tested
live definitions can change during a running session. Persistent text storage,
recovery and real terminal integration provide a meaningful foundation.

Its main unfinished areas are semantic Scheme tooling, a clearer runtime/module
contract, demonstrated sustained interactive use, and repository/release hygiene.
Feature breadth has grown faster than evidence about their combined daily use.
The next phase should deepen and simplify the existing editor.

## What is actually present

The current bootstrap loads **55 modules**, registers **348 commands**, and has
**28 major/report modes**. These are inventory counts, not measures of quality.
The implementation is Chez Scheme with a shell launcher, Python subprocess/hash
helpers and native OS calls through Chez's FFI.

| Area | Implementation and evidence | Boundary |
| --- | --- | --- |
| Core editing | Persistent piece tables; shared undo storage; named buffers; split windows; independent point/scroll; Unicode cell handling; structural operations; indentation | Full structural operations require parsable source. Piece lookup and some metadata updates remain linear. |
| Live customization | Shared REPL/image; evaluated commands and keymaps; modes/minor modes; named hooks; UI components; source inspection; init persistence | Some input/recovery callbacks are deliberately captured lexically. Updating a global binding does not necessarily replace every running callback. |
| Scheme assistance | Annotated reading; retained live source; signatures/arity; lexical completion; project definitions/references | No general binding-identity model, hygienic rename, import/export resolver or phase-aware reference graph. |
| Development workflow | Bounded evaluation; native inspector/frame tools; live test buffers; associations; impact review; evaluate/test rollback; accepted-version comparisons/restoration | Rollback covers existing bindings and owned registrations. New identifiers, syntax, object mutation, source edits and external effects can remain. |
| Project work | Ignore-aware search/grep; asynchronous compiler/test jobs; incremental symbol index; literal replacement previews; per-project workspaces | Reference and impact analysis are lexical/conservative. Workspaces share the live Chez image and package environment. |
| Comparisons and Git | Snapshot-safe buffer/buffer and disk/buffer diffs; navigable hunks; Git status/diffs; staging and unstaging text hunks | Comparisons do not apply patches or save files. Git uses disk/index content; special file changes use whole-file staging. |
| Durability | Atomic writes; disk conflict checks; sessions/autosaves; recovery comparisons; state locks/forks; workspace snapshots | Session/workspace files do not recreate arbitrary live procedures or an entire heap. Restarted job reports are historical output. |
| Packages and themes | Local version constraints; dependency queues; source hash locks; owned registrations; live palettes/face editing; theme browser | Packages are local. Locks pin source files, not the complete OS/toolchain/runtime state or arbitrary package effects. |

Representative implementation: `src/model.ss`, `src/text.ss`, `src/language.ss`,
`src/live-change.ss`, `src/components.ss`, `src/project-index.ss`,
`src/live-versions.ss`, `src/workspaces.ss`, and `src/package-lock.ss`.

## Fresh verification

All of these completed successfully during this assessment:

- `make test-scheme`: **1,348 checks passed** across twelve Scheme suites.
- `python3 tests/terminal.py`: complete actual-terminal suite passed, including
  live changes, source navigation, completion, themes, buffer diffs, inactive
  workspace jobs, package locks and process restarts.
- `python3 tests/resilience.py`: crash-before/after-rename, concurrent sessions,
  recovery text and conflicting source-save checks passed.

The tests include randomized editing/storage checks and real subprocess/PTY
behavior. The check count is not a coverage percentage, a count of distinct
features, or proof that arbitrary combinations are safe. The terminal harness
uses a small scripted terminal geometry. A sustained manual development session,
terminal compatibility matrix and broad long-running stress run were not part of
this assessment.

## Confirmed gaps and risks, in priority order

### 1. There is no Git baseline

`git ls-files` returns no tracked files. `git log -1` reports that `master` has no
commits. The implementation and tests exist in the working tree, but there is no
versioned repository baseline to review, reproduce or revert.

Review the file inventory and establish a deliberate initial commit before
another large feature batch. Do not bulk-add `.DS_Store`, `.omc/` or
`manuscript.json*`. No commit was made as part of this assessment.

### 2. Binding-aware Scheme tooling is genuinely missing

Controlled probes, run against the current bootstrap, confirmed:

- With a global `assessment-shadow` defined and point in a local
  `(let ([assessment-shadow 2]) assessment-shadow)`, `find-definition!` visits
  the retained global definition rather than the local declaration.
- At the reference prefix in
  `(lambda () (define internal-only 1) internal-o)`,
  `lexical-completion-entries` does not offer `internal-only`.
- Indexing `(define value 'target) target ; target` plus a string containing
  `target` records **two** lexical target occurrences: quoted data and the code
  occurrence. Comments and strings are excluded. This matches the current
  lexical contract, but cannot support a semantic rename by itself.

`src/completion.ss` recognizes several local-binding forms; `src/language.ss`
resolves definition entries by symbol; `src/project-index.ss` indexes atom
spellings. None supplies a reusable identity for a declaration, its scope and
its references. The rename handoff addresses this gap directly.

### 3. The runtime is layered and sensitive to bootstrap order

The interaction environment is intentionally shared, but it also carries most
internal state. There are **54 wrapped bindings** in `runtime-hook-layers`.
Several procedures have more than one source implementation or a later
replacement: prompt completion, reference lookup, highlighting, line clustering
and rendering helpers are examples.

Registered hook layers are explicit and support live replacement; they are a
useful mechanism. The combination of wrappers, replacement definitions and
implicit global dependencies makes it harder to identify the authoritative
implementation or predict a reload's scope. The reload dependency graph is a
conservative bootstrap chain, not a semantic dependency graph.

Before adding another language-analysis subsystem, identify its canonical entry
points and data contracts. Consolidate duplicate paths incrementally under the
existing tests; avoid another layer that silently redefines an earlier function.
Document the small protected input/recovery kernel and the supported live APIs.

### 4. Execution budgets do not bound all blocking time

`call-with-hook-budget` uses a Chez engine budget. A controlled callback invoking
`system "sleep 0.2"` took approximately **207 ms** and returned normally inside
that budget. This demonstrates that Scheme execution fuel is not a wall-clock
deadline for blocking OS/subprocess work.

Project jobs already have a supervised asynchronous path. Audit interactive
evaluation and callbacks for blocking I/O and foreign calls before describing
the whole editor as interruptible. Live tests isolate selected editing state;
they share the runtime and are not a security sandbox.

### 5. Integration evidence exceeds manual-use evidence

The test suites exercise real editing and restart workflows. They do not show
that development of the editor has been performed primarily through Eryx or
that a full day of ordinary work is smooth. The rename exercise should record
actual friction in candidate selection, focus, messages, cancellation and
repeated edit/test/undo, rather than adding more unmeasured UI options.

### 6. Release discipline is still lightweight

The checkout has a direct source launcher and Makefile test targets. No
repository-local `.github` CI setup, `.gitignore`, `LICENSE`, or installation
target was found. Supported Chez/OS/terminal versions, packaging and a license
are decisions to make before distribution. These are separate from the fact
that the current local suites pass.

## Current performance evidence

The existing benchmark scripts were rerun, with other verification work also
running. Values are single local observations, not latency guarantees.

| Workload | Whole-buffer reference | Current incremental path |
| --- | ---: | ---: |
| 1,000 lines, first frame | 6.831 ms | 2.238 ms |
| 1,000 lines, ten edits + frames | 60.178 ms | 1.723 ms |
| 10,000 lines, first frame | 74.921 ms | 47.433 ms |
| 10,000 lines, ten edits + frames | 790.793 ms | 2.287 ms |

For the 10,000-line ten-edit workload, cumulative allocation was approximately
866.7 MB for the reference and 7.84 MB for the current path. These are total
allocations, not peak resident memory. The 2.287 ms figure is the entire batch of
ten edits and frame constructions, not a measured keystroke percentile.

The storage benchmark retained 100 undo snapshots over a 100,000-character
buffer. String snapshots took 8.448 ms and allocated 80,050,992 bytes; piece
snapshots took 0.035 ms and allocated 460,992 bytes. The final table had three
pieces. That benchmark excludes rendering, parsing, saving and compatibility
string materialization.

These measurements support the storage/rendering work already done. Cold scans,
long lines, parsing, project index refresh, impact review, workspace/session
serialization, terminal I/O and sustained memory usage need their own workloads.
There is no established end-to-end p95/p99 input latency or peak-RSS target yet.

## Recommended sequence

1. Establish a reviewed source-control baseline and preserve the passing suites.
2. Perform the bounded local-binding analysis and rename slice from `HANDOFF.md`.
3. Use Eryx for the real development cycle and record reproduced friction.
4. Address canonical module boundaries where this work encounters them.
5. Extend semantic analysis to libraries and imports only with explicit,
   well-tested identity rules and conservative unsupported-case handling.

The strongest next investment is depth: dependable semantic editing and a
clearer implementation contract, supported by the working live-editing core.
