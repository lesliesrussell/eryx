.PHONY: test test-scheme test-terminal test-recovery

test: test-scheme test-terminal test-recovery

test-scheme:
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
	python3 tests/terminal.py

test-recovery:
	python3 tests/resilience.py
