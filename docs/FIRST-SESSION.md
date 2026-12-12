# Your first Eryx session

[Documentation home](INDEX.md)

## Start the editor

Follow the [quick start](../README.md#quick-start) to install Chez Scheme,
Python 3, and ripgrep. From the checkout, run:

```sh
./eryx --no-init --no-session examples/development.ss
```

This opens a Scheme file in an isolated editor session. No language server is
needed for the example. **C-** means Control, **M-** means Meta, and **RET**
means Return. If Alt shortcuts go to your terminal instead of Eryx, press
Escape and then the letter.

A *buffer* holds text. A *window* displays a buffer. The mode line identifies
the buffer and its editing mode. The last line is the echo area, which also
holds prompts such as **M-x**.

## Evaluate, run, then change a command

1. Press **M-x**, enter `eval-buffer`, and press **RET**. The example registers
   the command `greet` and defines the Scheme procedure `greeting`.
2. Run **M-x greet**. The echo area shows `Hello, Scheme!`.
3. In the source, change the string `"Hello, "` to `"Welcome, "`. Put point
   just after the closing parenthesis of the `greeting` definition and press
   **C-x C-e**. Run **M-x greet** again. The command now uses the new greeting.
4. Press **C-c C-z** to open the shared REPL, enter `(greeting "Eryx")`, and
   press **RET**. The REPL uses the same definition you just evaluated.

Changing text, evaluating it, and saving it are separate actions. **C-x C-s**
writes the buffer to disk. **C-x C-b** lists your buffers, and **C-x b** switches
to one by name. To leave the example file untouched, exit with **C-x C-c** and
decline to save it.

## Take the next step

- Open **M-x eryx-tutorial** for in-editor exercises.
- Use **C-h k** to look up a key or **C-h a** to search for a capability.
- Set your theme or keys with [the example init](../examples/README.md).
- Follow the [Scheme IDE workflows](SCHEME-IDE.md) for testing, diagnostics,
  completion, and binding-aware rename.
