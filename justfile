# Canonical Eryx tasks. The Makefile delegates here to keep both interfaces in parity.
set shell := ["sh", "-eu", "-c"]
prefix := env("PREFIX", home_directory() / ".local")

# List available tasks.
default:
    @just --list

test: test-scheme test-terminal test-recovery test-install test-protocol

test-scheme:
    chez --script tests/checkpoint.ss
    chez --script tests/process_work.ss
    chez --script tests/everyday_init.ss
    chez --script tests/directory_operations.ss
    chez --script tests/regexp.ss
    chez --script tests/lsp.ss
    chez --script tests/parity.ss
    chez --script tests/bindings.ss
    chez --script tests/core.ss
    chez --script tests/editor.ss
    chez --script tests/development.ss
    chez --script tests/eryx.ss
    chez --script tests/workbench.ss
    chez --script tests/advanced.ss
    chez --script tests/daily.ss
    chez --script tests/customization.ss
    chez --script tests/workflows.ss
    chez --script tests/live-development.ss
    chez --script tests/reshape.ss
    chez --script tests/evolution.ss

test-terminal:
    python3 tests/process_terminal.py
    python3 tests/terminal.py
    python3 tests/rename_terminal.py
    python3 tests/parity_terminal.py
    python3 tests/directory_terminal.py
    python3 tests/everyday_init_terminal.py

test-recovery:
    python3 tests/resilience.py

install destination=prefix:
    python3 scripts/install.py --prefix {{ quote(destination) }}

uninstall destination=prefix:
    python3 scripts/install.py --prefix {{ quote(destination) }} --uninstall

test-install:
    python3 tests/install.py

test-protocol:
    python3 tests/checkpoint.py
    python3 tests/process_work.py
    python3 tests/lsp_transport.py
    python3 tests/text_regexp.py
    python3 tests/file_operations.py

test-lsp-real:
    chez --script tests/lsp_real.ss

test-lsp-scheme-real:
    chez --script tests/lsp_scheme_real.ss

build:
    python3 scripts/build.py

test-compiled: build
    python3 tests/compiled.py

test-compiled-terminal: build
    python3 tests/compiled_terminal.py
