# blood.el

An Emacs major mode for the [Blood](https://github.com/anomalyco/blood) language. It needs Emacs 27.1 or later and nothing else.

- Colors, including raw strings and `${...}` interpolation
- Indentation that matches idiomatic Blood
- Movement by definition, and Imenu
- Check, lint, test, build and run, with clickable errors
- `blood lsp` registered for Eglot and lsp-mode

## Install

```elisp
(add-to-list 'load-path "~/repos/blood.el")
(require 'blood-mode)

;; Optional: start the language server. Use `eglot-ensure' for Eglot.
(add-hook 'blood-mode-hook #'lsp-deferred)
```

The mode finds `blood` on `exec-path`, then at `~/.blood/bin/blood`. Set `blood-executable` if it is somewhere else.

## Keys

| Key | Does |
|---|---|
| `C-c C-c` | Check the project |
| `C-c C-l` | Lint the project |
| `C-c C-t` | Run the test at point |
| `C-c C-a` | Run all tests |
| `C-c C-b` | Build |
| `C-c C-r` | Run this file |

`M-x customize-group RET blood` lists the options.

## Develop

`make` byte-compiles with warnings as errors and runs the tests.

MIT licensed.
