# Implementation after the assessment

The user authorized the assessment/handoff work and selected MIT. A reviewed
source baseline was committed as `f57c06f`, excluding unrelated local material.
The historical assessment is preserved, with this update recording what changed.

## Delivered

- One annotated scope/binding model, shared by local completion and definition
  navigation, semantic references and capture-checked rename.
- Library identity and run-phase import/export linking, including transformations,
  aliases, reexports and collision checks. Unsupported macro/phase cases refuse
  edits rather than executing transformers or guessing.
- Reviewed rename buffers with diff/source navigation, stale-input preflight,
  unsaved application, associated existing-image tests and safe multi-buffer undo.
- One extracted batch mutation/rollback implementation shared with literal project
  replacement. Fault-injection checks cover intermediate failure and later edits.
- Cancellable project binding analysis with a finite Scheme slice budget, disposal
  on analysis errors, and cancellation when switching workspaces.
- Canonical runtime API/reload/recovery documentation and a concrete blocking-I/O
  audit in [RUNTIME.md](RUNTIME.md).
- MIT license, ignore rules, Ubuntu CI configuration and isolated install/uninstall
  targets, including collision refusal and paths containing spaces.

## Development inside Eryx

`tests/rename_terminal.py` performs a real controlling-terminal cycle: opens a
Scheme definition and live test, evaluates them explicitly, changes the function
through editing keys, evaluates again, observes the expected test failure,
previews a local parameter rename, inspects its diff, applies it, runs associated
live-image tests and batch-undoes it. It verifies the source file stayed unchanged.
The broader terminal suite separately exercises accepted-version restoration,
module reload and restart behavior.

This exercise exposed selection moving to the automatic test report after rename
application. The adapter now returns focus to the rename review while the test
report updates. The focused terminal regression verifies this behavior. Test
harness mistakes in command names, expected evaluation messages and cursor movement
were corrected; those were not editor defects.

These are scripted development workflows inside Eryx, not a claim that a full day
of development was performed manually in it. Most implementation editing in this
change used external coding tools. Sustained manual use and input-latency
percentiles remain unmeasured.

## Verification and limits

Fresh checks on macOS arm64 / Chez 10.4.1:

- All **1,400 Scheme checks** pass: 1,348 existing checks and 52 new binding
  checks. The additional suite exercises
  scope, aliases, capture, malformed imports, navigation/completion, source
  snapshots, intermediate rollback and batch undo.
- The full existing terminal suite passes after the shared harness extraction.
  The new rename terminal workflow also passes.
- Crash-before/after-atomic-rename, concurrent-session/recovery and conflicting
  source-save suites pass.
- Installed runtime loading, existing-destination refusal and uninstall pass in a
  disposable prefix containing spaces. The installed symlink launcher also starts
  Eryx in a real terminal and restores terminal settings on exit.

The configured Ubuntu CI job has not been run remotely. No general hygienic macro
analysis, arbitrary heap restoration, foreign-call preemption, terminal support
matrix or full-day manual-use evidence is claimed. Synchronous local Git/diff,
filesystem, clipboard and arbitrary evaluated foreign calls remain blocking
boundaries; the asynchronous supervised job path is available for external work.

The existing benchmarks were refreshed while verification also ran. For 10,000
lines, incremental first-frame construction took 29.520 ms, and ten edits plus
frames took 2.231 ms versus 789.249 ms for the reference path. Storage retained
100 snapshots over 100,000 characters in 0.034 ms / 460,992 allocated bytes versus
7.191 ms / 80,050,992 bytes for string snapshots. These are single local observations,
exclude terminal I/O and do not establish peak RSS or keystroke percentiles.
