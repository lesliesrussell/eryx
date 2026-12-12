# Command quick reference

[Documentation home](INDEX.md) · [First session](FIRST-SESSION.md)

Press **M-x**, type a command name, and press **RET**. Use **C-h a** to find
commands by description, **C-h k** to look up a key, and **C-g** to cancel.

| Task | Key or command |
| --- | --- |
| Visit or save a file | **C-x C-f** / **C-x C-s** |
| Switch or list buffers | **C-x b** / **C-x C-b** |
| Split below or to the right | **C-x 2** / **C-x 3** |
| Select the next window | **C-x o** |
| Keep only the selected window | **C-x 1** |
| Evaluate an expression, definition, or buffer | **C-x C-e** / **C-M-x** / **C-c C-b** |
| Open the shared REPL | **C-c C-z** |
| Go to a definition or return | **M-.** / **M-,** |
| Describe a binding or registered command at point | **C-h .** |
| Inspect an evaluation error | **M-x jump-error** or **M-x debug-last-error** |
| Preview a binding rename | **M-x rename-binding** |
| Find a project file | **C-x p f** |
| Search project text | **C-x p g** for literal text, **C-x p G** for regexp grep |
| Run a project build or test command | **C-x p b** / **C-x p t** |
| Browse themes | **M-x browse-themes** |
| Edit or reload your config | **M-x edit-init** / **M-x reload-init** |
| Inspect recovery snapshots | **M-x recovery-dashboard** |
| Quit | **C-x C-c** |

Result buffers generally use **n/p** to move, **RET** to visit, and **q** to
dismiss. For the full behavior and customization APIs, see the
[README reference](../README.md).
