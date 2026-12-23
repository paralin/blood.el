EMACS ?= emacs

.PHONY: all build test clean
all: build test

build:
	$(EMACS) -Q --batch -L . --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile blood-mode.el

test:
	$(EMACS) -Q --batch -L . -l blood-mode-tests.el -f ert-run-tests-batch-and-exit

clean:
	rm -f *.elc
