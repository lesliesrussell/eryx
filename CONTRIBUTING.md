# Contributing to Eryx

Start with the [quick start](README.md#quick-start). To reproduce a problem with
a clean configuration, launch Eryx with `--no-init --no-session`.

For a bug report, include the OS, terminal, Chez Scheme version, Eryx commit,
and the commands or keystrokes that reproduce the issue. For Scheme LSP issues,
include the server version and a small example file or project. Review logs and
source snippets for private information before sharing them.

Run checks from the repository root with [Just](https://just.systems/).
The test recipes use the name `chez`. If your distribution provides only
`chezscheme`, put an executable wrapper named `chez` in a user-owned directory on PATH:

```sh
#!/bin/sh
exec /usr/bin/chezscheme "$@"
```

Use the actual binary name in the wrapper so Chez can find its boot file.

| Change | Check |
| --- | --- |
| Scheme code | `just test-scheme` |
| Python workers and protocols | `just test-protocol` |
| Terminal UI | `just test-terminal` from a real terminal |
| Recovery or installation | `just test-recovery test-install` |
| Compiled runtime | `just test-compiled test-compiled-terminal` |
| Website | [Local preview and Pages build](docs/GITHUB-PAGES.md) |

`just test` runs the source, terminal, recovery, installation, and worker
suites. Real language server checks are opt-in. See the
[runtime contract](docs/RUNTIME.md) for editor and extension boundaries.
