# Compatibility interface: justfile owns all task commands and dependencies.
.DEFAULT_GOAL := default
ifeq ($(origin PREFIX), undefined)
PREFIX := $(HOME)/.local
else
override PREFIX := $(value PREFIX)
endif
export PREFIX

TASKS := default test test-scheme test-terminal test-recovery install uninstall test-install test-protocol test-lsp-real test-lsp-scheme-real build test-compiled test-compiled-terminal
.PHONY: $(TASKS)

$(TASKS):
	@just $@
