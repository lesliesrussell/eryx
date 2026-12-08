# Everyday Eryx configuration

Use [init.ss](init.ss) as a practical starting point. Try it from the repository
without changing your installed configuration:

```sh
ERYX_INIT=examples/init.ss ./eryx
```

To keep it, copy the file to `~/.config/eryx/init.ss`, or to
`$XDG_CONFIG_HOME/eryx/init.ss` when that variable is set. If you already have an
init, merge the sections you want instead of overwriting it. The installed
`eryx` launcher reads the same locations. `ERYX_INIT` selects an alternative file.

Inside Eryx, `C-c i` opens the actual init path; save your changes, then run
`M-x reload-init`. Named hooks, commands, providers and bindings are replaced
rather than duplicated. Reloading reapplies the example's buffer defaults to
existing buffers. Start with `eryx --no-init` to bypass a broken configuration;
`C-g` cancels work, while emergency recovery restores built-in UI defaults.

The defaults enable the midnight theme, relative numbers and a gutter, with
soft wrapping for prose files. Scheme uses two-cell tabs; other buffers use
four. TODO and FIXME lines get a gutter cue while existing diagnostic/change
markers keep priority. Soft wrapping leaves file contents untouched.

The personal keys are:

| Key | Action |
| --- | --- |
| `C-c h` | Open the everyday key guide |
| `C-c i` | Edit the active init file |
| `C-c w` | Trim trailing whitespace as one undoable edit |
| `C-c l` | Start the configured local language server on request |

Standard motion/editing keys remain available, including `C-l` to cycle
middle/top/bottom and `C-x Space` for rectangle mark mode. `C-w`/`M-w` kill/copy
its selected columns; `C-y` preserves their rectangle shape. `C-g` cancels the
selection. `M-x describe-bindings` shows the bindings currently in effect.

Edit `everyday-lsp-commands` to match executables already installed on your
machine. Paths containing spaces work as individual argv strings. A server
starts only when requested; the configuration performs no downloads. Scheme
uses Eryx's built-in live Chez tools. `M-x lsp-stop`, `lsp-restart` and
`list-language-servers` manage the servers you explicitly started.

Whitespace cleanup runs only on `C-c w`. The init includes a commented
before-save hook if you prefer automatic cleanup. It also shows a commented
face override. Existing recovery, session, bookmark and minibuffer history
features keep their built-in behavior; the example does not save source files,
run project commands, or add a permanent output pane when loaded.
