# Rendering measurements

Run from the repository root:

```sh
chez --script benchmarks/editor.ss
chez --script benchmarks/editor.ss 1000 10000 50000
```

The benchmark generates Scheme source, renders one frame, then performs ten
single-character insertions and frames near the middle of the buffer. It uses
monotonic elapsed time and Chez allocation statistics, collecting before each
measurement. Terminal I/O is excluded. Both strategies use the same current
editing backend. `reference.ss` reproduces the prior whole-buffer layout,
clustering, style, and delimiter work; it is benchmark-only code.

One local run on December 7, 2026:

| Lines | Operation | Reference | Incremental | Reference allocations | Incremental allocations |
| --- | --- | ---: | ---: | ---: | ---: |
| 1,000 | First frame | 3.584 ms | 2.014 ms | 8.33 MB | 3.11 MB |
| 1,000 | Ten edits + frames | 54.433 ms | 1.425 ms | 87.13 MB | 7.16 MB |
| 10,000 | First frame | 72.499 ms | 28.500 ms | 80.77 MB | 27.23 MB |
| 10,000 | Ten edits + frames | 628.922 ms | 25.128 ms | 845.37 MB | 44.60 MB |

For the 10,000-line edit workload, this run is about 25 times faster with
about 95% fewer allocated bytes. Allocations are cumulative, not peak resident
memory. Timings vary with machine load and garbage collection; these results
are a reproducible comparison, not a latency guarantee.

The incremental renderer caches line fragments and lazily builds visible glyph
and style data. Edits relex through a neutral lexical boundary, including across
multiline strings, nested comments, quoted identifiers, and datum comments.
Unaffected lines reuse their caches. Cursor rows use indexed line offsets;
other views use known edit ranges to move their markers. Structural span
analysis traverses reader annotations once instead of repeatedly reading
suffixes for every token.

The first scan is still proportional to the buffer. Text storage now uses
persistent piece tables, and the renderer now reads piece ranges directly.
Parsing, saving, and user string access still require materialization. Line
metadata requires suffix rebasing,
and very long lines can be costly. Full structural analysis is cached rather
than incrementally parsed. Piece lookup remains linear in the number of pieces.

## Persistent storage and undo snapshots

```sh
chez --script benchmarks/storage.ss
```

This separate storage benchmark retains 100 undo versions while inserting
100 characters in a 100,000-character document. Both strategies perform the
same edits and verify identical final text. The reference retains immutable
string snapshots; the piece-table strategy shares original and append-only
chunks and coalesces adjacent pieces.

One local run on December 7, 2026:

| Storage and snapshots | Elapsed | Allocated bytes |
| --- | ---: | ---: |
| Immutable strings | 7.043 ms | 80,050,928 |
| Persistent piece tables | 0.030 ms | 460,992 |

The final table has three pieces and 100 retained versions. These measurements
exclude rendering, parsing, session encoding, and compatibility-string
materialization. They measure storage costs, not end-to-end keystroke latency.
The renderer now consumes piece ranges directly; its existing benchmark
remains the appropriate end-to-end comparison without terminal I/O. Full snapshots are encoded as plain strings only when saving a
session, preserving the existing session format.


## Direct rendering from pieces

The current renderer builds line data from piece ranges and relexes affected
ranges directly after an edit. Cursor columns, delimiter highlighting, gutter
marks, and dirty-state checks no longer request the whole compatibility string.
The tests assert that rendering after an edit leaves `raw-document-text` unset.

A subsequent local run with gutters enabled measured:

| Lines | Operation | Reference | Direct piece renderer | Reference allocations | Direct allocations |
| --- | --- | ---: | ---: | ---: | ---: |
| 1,000 | First frame | 5.451 ms | 2.188 ms | 8.63 MB | 4.60 MB |
| 1,000 | Ten edits + frames | 46.398 ms | 1.433 ms | 87.77 MB | 4.04 MB |
| 10,000 | First frame | 65.143 ms | 41.163 ms | 83.16 MB | 41.94 MB |
| 10,000 | Ten edits + frames | 647.642 ms | 2.000 ms | 846.03 MB | 7.67 MB |

This is a fresh comparison on the current edit and window backend. Cold frames
still scan all source lines; very long lexical tokens can require large ranges.
Warm edits avoid full compatibility-string copies. Results include frame
construction and gutters, exclude terminal I/O, and vary with machine load.
The earlier incremental measurements above describe the previous renderer.
