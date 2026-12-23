<h1 align="center">blood.el</h1>

<p align="center">
  <strong>Write Blood in Emacs.</strong><br>
  Colors, indentation, tests and compiler errors, in one file with no dependencies.
</p>

<p align="center">
  <a href="#getting-started">Install</a> ·
  <a href="#commands">Commands</a> ·
  <a href="#language-server">Language server</a> ·
  <a href="https://github.com/anomalyco/blood">Blood</a>
</p>

---

**blood.el** adds a major mode for [Blood] to Emacs. It colors and indents your
code, runs the test under your cursor and takes you to each compiler error. It
also sets up Blood's language server for Eglot and lsp-mode.

[Blood]: https://github.com/anomalyco/blood

Here's a file to try it on. Put the cursor in the test and press `C-c C-t`.

```text
namespace hello

/// Greet someone by name.
pub fn greet(name: str) -> str {
    "Hello, ${name}!"
}

test "greets by name" {
    assert greet("Emacs") == "Hello, Emacs!"
}
```

> **Blood is in early development.** This mode was written against Blood 0.0.19,
> and a later release may change the syntax.

| Feature     | What it does                                                                  |
| ----------- | ----------------------------------------------------------------------------- |
| Colors      | Handles raw strings, and quotes nested inside `${...}`                        |
| Indentation | Follows the layout of Blood's own source                                      |
| Navigation  | Moves by definition, and lists functions, types, services and tests in Imenu  |
| Errors      | Makes locations from `check`, `lint` and `test` clickable in `M-x compile`    |

## Getting started

You need Emacs 27.1 or later. The mode is tested on Emacs 31.1. To run the
commands, install [Blood] too.

On Emacs 29 or later, install the package from Git:

```elisp
(package-vc-install "https://github.com/paralin/blood.el")
```

On any version, you can clone it instead:

```sh
git clone https://github.com/paralin/blood.el ~/.emacs.d/lisp/blood.el
```

Then add this to your init file. In Spacemacs, put it in
`dotspacemacs/user-config`.

```elisp
(add-to-list 'load-path "~/.emacs.d/lisp/blood.el")
(require 'blood-mode)
```

Files ending in `.blood` now open in `blood-mode`.

## Commands

Project commands run from the outermost `workspace.blood`, or from the nearest
`package.blood` if there is no workspace.

| Key       | Command               | What it does              |
| --------- | --------------------- | ------------------------- |
| `C-c C-c` | `blood-check`         | Check types and ownership |
| `C-c C-l` | `blood-lint`          | Lint the project          |
| `C-c C-t` | `blood-test-at-point` | Run the test at point     |
| `C-c C-a` | `blood-test`          | Run every test            |
| `C-c C-b` | `blood-build`         | Build the package `entry` |
| `C-c C-r` | `blood-run-file`      | Build and run this file   |

Press `M-g n` to go to the next error.

## Language server

`blood lsp` reports errors as you type, shows documentation and finds
definitions. To start it with each Blood file, add one of these lines:

```elisp
(add-hook 'blood-mode-hook #'eglot-ensure)  ; Eglot, built into Emacs 29
(add-hook 'blood-mode-hook #'lsp-deferred)  ; lsp-mode
```

Blood 0.0.19 has no completion or formatting. The `lsp` branch of
[paralin/blood](https://github.com/paralin/blood/tree/lsp) adds both, along with
find references and inlay hints. Build it with your installed compiler and point
the mode at the result:

```sh
git clone -b lsp https://github.com/paralin/blood && cd blood
mkdir -p ~/.blood/toolchains/lsp-fork
blood build blood.drive.main -o ~/.blood/toolchains/lsp-fork/blood
~/.blood/toolchains/lsp-fork/blood build --std-store ~/.blood/toolchains/lsp-fork/std-store
```

```elisp
(setq blood-executable "~/.blood/toolchains/lsp-fork/blood")
```

## Options

| Option                | Default | What it sets                                                       |
| --------------------- | ------- | ------------------------------------------------------------------ |
| `blood-indent-offset` | `4`     | Columns per indentation step                                       |
| `blood-executable`    | `nil`   | Path to `blood`. `nil` looks on your path, then in `~/.blood/bin`. |

## Development

`make` compiles the mode, treating warnings as errors, and runs the tests.

## License

MIT. See [LICENSE](LICENSE).
