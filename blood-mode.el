;;; blood-mode.el --- Major mode for the Blood language  -*- lexical-binding: t; -*-

;; Copyright (c) 2026 Christian Stewart <christian@cjs.zip>

;; Author: Christian Stewart <christian@cjs.zip>
;; URL: https://github.com/paralin/blood.el
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: languages
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; Colors, indentation, navigation and compiler commands for Blood.
;; Registers `blood lsp' with Eglot and lsp-mode when either is loaded.

;;; Code:

(require 'compile)
(require 'prog-mode)
(require 'subr-x)

(defgroup blood nil
  "Editing Blood source."
  :group 'languages
  :prefix "blood-")

(defcustom blood-indent-offset 4
  "Columns per indentation step."
  :type 'integer
  :safe #'natnump)

(defcustom blood-executable nil
  "Path to the blood compiler.
When nil, use the one on the variable `exec-path', then the installer's
default location, ~/.blood/bin/blood."
  :type '(choice (const :tag "Find it" nil) file))

;;;; Words

(defconst blood--reserved-words
  '("const" "else" "ensures" "for" "move" "mut" "namespace" "priv" "provide"
    "recur" "region" "requires" "fn" "let" "if" "match" "while" "loop" "break"
    "continue" "return" "struct" "enum" "test" "try")
  "Words the compiler refuses as names.")

(defconst blood--contextual-words
  '("as" "assert" "bundle" "catch" "comptime" "defer" "dyn" "errdefer" "extern"
    "fail" "fails" "fork" "from" "impl" "in" "intrinsic" "is" "layer" "linear"
    "needs" "pub" "scope" "service" "static" "trait" "type" "union" "unsafe"
    "view" "where" "yield")
  "Words that are keywords only in some positions and names elsewhere.")

(defconst blood--primitive-types
  '("u8" "u16" "u32" "u64" "i8" "i16" "i32" "i64" "f16" "f32" "f64"
    "bool" "str" "buf" "simd")
  "Types built into the language.")

(defconst blood--name-re "\\(?:r#\\)?[[:alpha:]_][[:alnum:]_]*"
  "Regexp matching one name, including the raw form r#name.")

;;;; Strings

(defvar blood-mode-syntax-table
  (let ((table (make-syntax-table)))
    (modify-syntax-entry ?_ "_" table)
    (modify-syntax-entry ?\" "\"" table)
    (modify-syntax-entry ?\\ "\\" table)
    (modify-syntax-entry ?/ ". 12" table)
    (modify-syntax-entry ?\n ">" table)
    (dolist (char (string-to-list "'@$#%&*+-<=>|!?^~.,:;"))
      (modify-syntax-entry char "." table))
    table)
  "Syntax table for `blood-mode'.
`blood--syntax-propertize' marks what a table cannot express.")

(defconst blood--char-re
  "'\\(?:\\\\\\(?:u{[[:xdigit:]]*}\\|x[[:xdigit:]]*\\|.\\)\\|[^\\'\n]\\)'"
  "Regexp matching a character literal.")

(defun blood--mark (pos syntax)
  "Give the character at POS the syntax described by SYNTAX."
  (put-text-property pos (1+ pos) 'syntax-table (string-to-syntax syntax)))

(defun blood--scan-interpolation ()
  "Move from just after \"${\" to just after its closing brace.
Return a cons of t and the positions of nested quotes, or nil when the
brace never closes."
  (let ((depth 1) quotes failed)
    (while (and (> depth 0) (not failed))
      (if (not (re-search-forward "[{}\"']" nil t))
          (setq failed t)
        (pcase (char-before)
          (?{ (setq depth (1+ depth)))
          (?} (setq depth (1- depth)))
          (?' (backward-char)
              (if (looking-at blood--char-re)
                  (goto-char (match-end 0))
                (forward-char)))
          (?\" (push (1- (point)) quotes)
               (let ((inner (blood--scan-string)))
                 (if (not inner)
                     (setq failed t)
                   (push (1- (point)) quotes)
                   (setq quotes (append (cdr inner) quotes))))))))
    (unless failed (cons t quotes))))

(defconst blood--block-open-re "\"\"\"[ \t]*$"
  "Regexp matching the opening quotes of a block string.")

(defun blood--scan-string (&optional block)
  "Move from just after an opening quote to just after its closing quote.
With BLOCK, the string is fenced by three quotes on each side.
Return a cons of t and the positions of quotes nested in
interpolations, or nil when the string never closes."
  (let (quotes closed)
    (while (and (not closed)
                (re-search-forward "\\\\\\|\\$[${]\\|\"" nil t))
      (pcase (match-string 0)
        ("\\" (unless (eobp) (forward-char)))
        ("\"" (cond ((not block) (setq closed t))
                    ((looking-at-p "\"\"") (forward-char 2) (setq closed t))))
        ("${" (let* ((start (point))
                     (inner (blood--scan-interpolation)))
                (if inner
                    (setq quotes (append (cdr inner) quotes))
                  ;; Half-typed interpolation: read it as plain text.
                  (goto-char start))))))
    (and closed (cons t quotes))))

(defun blood--propertize-raw (open hashes)
  "Mark the raw string whose quote is at OPEN and is fenced by HASHES.
Leave point after the string."
  (blood--mark open "|")
  (goto-char (1+ open))
  (if (not (search-forward (concat "\"" hashes) nil t))
      (goto-char (point-max))
    (let* ((end (point))
           (close (- end (length hashes) 1)))
      (blood--mark close "|")
      ;; A backslash is ordinary text here, so it must not escape the quote.
      (goto-char (1+ open))
      (while (search-forward "\\" close t)
        (blood--mark (1- (point)) "."))
      (goto-char end))))

(defun blood--syntax-propertize (start end)
  "Mark string and character boundaries between START and END.
A string may continue past END.  When START is inside a string, scan
again from where that string opens."
  (goto-char start)
  (let ((state (syntax-ppss start)))
    (cond
     ((nth 3 state)
      (goto-char (nth 8 state))
      (when (and (eq (nth 3 state) t) (eq (char-after) ?\"))
        (skip-chars-backward "#")
        (when (eq (char-before) ?r) (backward-char))))
     ((nth 4 state) (end-of-line))))
  (while (and (< (point) end)
              (re-search-forward "//\\|\\_<r\\(#*\\)\"\\|[\"']" end t))
    (let ((open (1- (point))))
      (cond
       ((match-beginning 1)
        (blood--propertize-raw open (match-string 1)))
       ((eq (char-before) ?/) (end-of-line))
       ((progn (goto-char open) (looking-at-p blood--block-open-re))
        ;; Quotes inside a fence are plain text.
        (blood--mark open "|")
        (forward-char 3)
        (if (blood--scan-string t)
            (blood--mark (1- (point)) "|")
          (goto-char end)))
       ((progn (goto-char (1+ open)) (eq (char-before) ?\"))
        (let ((string (blood--scan-string)))
          (if (not string)
              (goto-char end)
            (dolist (quote-pos (cdr string))
              (blood--mark quote-pos ".")))))
       ((progn (goto-char open) (looking-at blood--char-re))
        (blood--mark open "|")
        (blood--mark (1- (match-end 0)) "|")
        (goto-char (match-end 0)))
       (t (forward-char))))))

;;;; Colors

(defun blood--match-interpolation (limit)
  "Find the next $name or ${expression} in a string before LIMIT."
  (let (found)
    (while (and (not found)
                (re-search-forward
                 "\\$\\(?:\\$\\|{[^}\n]*}\\|[[:alpha:]_][[:alnum:]_]*\\)"
                 limit t))
      ;; Raw strings report t here instead of a quote, and do not interpolate.
      (setq found (and (not (equal (match-string 0) "$$"))
                       ;; `syntax-ppss' moves point.
                       (save-match-data
                         (save-excursion
                           (eq (nth 3 (syntax-ppss (match-beginning 0)))
                               ?\"))))))
    found))

(defconst blood--font-lock-keywords
  `((blood--match-interpolation 0 'font-lock-variable-name-face prepend)
    ("@[[:alpha:]_][[:alnum:]_.]*" 0 'font-lock-preprocessor-face)
    ;; r#name is always a name, even when the word is reserved.
    ("\\_<r#[[:alpha:]_][[:alnum:]_]*" 0 'default)
    (,(concat "\\_<fn[ \t]+\\(?:" blood--name-re "\\.\\)*\\(" blood--name-re "\\)")
     1 'font-lock-function-name-face)
    (,(concat "\\_<namespace[ \t]+\\(\\(?:" blood--name-re "\\.\\)*"
              blood--name-re "\\)")
     1 'font-lock-constant-face)
    (,(concat "\\_<let[ \t]+\\(" blood--name-re "\\)")
     1 'font-lock-variable-name-face)
    (,(concat "\\(?:^\\|[^.[:alnum:]_]\\)"
              (regexp-opt blood--reserved-words "\\(") "\\_>")
     1 'font-lock-keyword-face)
    ;; A contextual word is a keyword when an operand or block follows it.
    (,(concat "\\(?:^\\|[^.[:alnum:]_]\\)"
              (regexp-opt blood--contextual-words "\\(")
              "\\(?:[ \t]+[[:alnum:]_@({.\"'!<[-]\\|<\\|[ \t]*$\\)")
     1 'font-lock-keyword-face)
    (,(regexp-opt blood--primitive-types 'symbols) 0 'font-lock-type-face)
    (,(regexp-opt '("true" "false") 'symbols) 0 'font-lock-constant-face)
    (,(regexp-opt '("self" "Self") 'symbols) 0 'font-lock-builtin-face)
    ("\\_<[A-Z][A-Z0-9_]+\\_>" 0 'font-lock-constant-face)
    ("\\_<[A-Z][[:alnum:]_]*\\_>" 0 'font-lock-type-face))
  "Font lock rules for `blood-mode'.")

(defun blood--syntactic-face (state)
  "Return the face for the string or comment described by STATE."
  (cond
   ((nth 3 state) 'font-lock-string-face)
   ((save-excursion (goto-char (nth 8 state)) (looking-at-p "///"))
    'font-lock-doc-face)
   (t 'font-lock-comment-face)))

;;;; Indentation

(defconst blood--clause-re
  "\\(?:needs\\|fails\\|from\\)[ \t]*{\\|\\(?:requires\\|ensures\\|where\\)\\_>"
  "Regexp matching a signature clause at the start of a line.")

(defconst blood--leading-operator-re
  "\\(?:is\\|as\\)\\_>\\|\\.[[:lower:]_]\\|&&\\|||\\|\\?\\?\\|[=!<>]=\\|[-=]>\\|[-+*/%|&^=][ \t]"
  "Regexp matching the start of a line that continues an expression.
A dot before a capital starts a value such as .None instead.")

(defconst blood--trailing-operator-re
  "\\(?:&&\\|||\\|\\?\\?\\|=>\\|->\\|[-+*/%&|^=]\\)\\="
  "Regexp matching backward from the end of a line that needs another.")

(defun blood--previous-code-end ()
  "Move to the end of the code before this line, or return nil.
Skip blank lines and comments."
  (let (found)
    (beginning-of-line)
    (while (and (not found) (not (bobp)))
      (end-of-line 0)
      (let ((state (syntax-ppss)))
        (when (nth 4 state) (goto-char (nth 8 state))))
      (skip-chars-backward " \t")
      (if (bolp)
          (beginning-of-line)
        (setq found t)))
    found))

(defun blood--continuation (open)
  "Say how this line continues the one before it, inside bracket OPEN.
Return `clause' for a signature clause, `operator' for the rest of an
expression, or nil.  The first line inside a bracket continues nothing."
  (save-excursion
    (back-to-indentation)
    (let* ((case-fold-search nil)
           (branch (looking-at-p "\\(?:else\\|catch\\)\\_>"))
           (pipe (looking-at-p "|[^|]"))
           (kind (cond ((looking-at-p blood--clause-re) 'clause)
                       ((or branch pipe (looking-at-p "//")) nil)
                       ((looking-at-p blood--leading-operator-re) 'operator))))
      (when (and (blood--previous-code-end)
                 (or (null open) (> (line-beginning-position) open)))
        (or kind
            (and branch (blood--branch-steps-in-p open) 'operator)
            (and pipe (blood--bound-p open) 'operator)
            (and (not branch)
                 (re-search-backward blood--trailing-operator-re
                                     (line-beginning-position) t)
                 'operator))))))

(defun blood--statement-start (open)
  "Move to the first code on the line that starts this statement.
OPEN is the bracket the statement is in."
  (while (and (blood--continuation open) (blood--previous-code-end)))
  (back-to-indentation))

(defun blood--branch-steps-in-p (open)
  "Non-nil if an else or catch starting the next line is indented.
It lines up with an if or try that starts the statement in OPEN, and
with a closing bracket, but steps in from a binding."
  (save-excursion
    (back-to-indentation)
    (unless (looking-at-p "[])}]")
      (blood--statement-start open)
      (not (looking-at-p "\\(?:if\\|try\\|else\\|catch\\)\\_>")))))

(defun blood--bound-p (open)
  "Non-nil if this statement in OPEN has an = or => before point.
After one a leading | is arithmetic; before, it separates patterns."
  (save-excursion
    (let ((end (point)) found)
      (blood--statement-start open)
      (while (and (not found)
                  (re-search-forward "[^=!<>]=\\(?:>\\|[^=]\\)" end t))
        (let ((state (syntax-ppss)))
          (setq found (and (not (nth 8 state)) (eql (nth 1 state) open)))))
      found)))

(defun blood--block-indentation (open)
  "Return the indentation that the block opened at OPEN is relative to."
  (save-excursion
    (let ((enclosing (nth 9 (syntax-ppss open)))
          done)
      (goto-char open)
      (while (not done)
        (let* ((state (syntax-ppss (line-beginning-position)))
               (inner (nth 1 state))
               (kind (and (not (nth 3 state)) (blood--continuation inner))))
          (cond
           ((nth 3 state) (goto-char (nth 8 state)))
           ;; This line starts inside a bracket that closes before OPEN, as in
           ;; the last line of a long parameter list.
           ((and inner (not (memq inner enclosing))) (goto-char inner))
           ((or (eq kind 'clause)
                (and (eq kind 'operator) (blood--condition-p inner)))
            (blood--previous-code-end))
           (t (setq done t)))))
      (current-indentation))))

(defun blood--condition-p (open)
  "Non-nil if this line continues the condition of an if, while or for.
OPEN is the bracket the line starts in."
  (save-excursion
    (blood--statement-start open)
    (looking-at-p "\\(?:}[ \t]*else[ \t]+\\)?\\(?:if\\|while\\|for\\|match\\)\\_>")))

(defun blood--indentation ()
  "Return the column for this line, or nil inside a string."
  (save-excursion
    (back-to-indentation)
    (let* ((closing (looking-at-p "[])}]"))
           (state (syntax-ppss (line-beginning-position)))
           (open (nth 1 state)))
      (cond
       ((nth 3 state) nil)
       ((and closing open) (blood--block-indentation open))
       (t (+ (if open
                 (+ (blood--block-indentation open) blood-indent-offset)
               0)
             (if (blood--continuation open) blood-indent-offset 0)))))))

(defun blood-indent-line ()
  "Indent the current line, leaving text inside strings alone."
  (interactive)
  (let ((column (blood--indentation)))
    (if (null column)
        'noindent
      (if (<= (current-column) (current-indentation))
          (indent-line-to column)
        (save-excursion (indent-line-to column))))))

;;;; Navigation

(defconst blood--modifiers-re
  (concat "^[ \t]*\\(?:@[[:alpha:]_][[:alnum:]_.]*\\(?:([^)\n]*)\\)?[ \t]+\\)*"
          "\\(?:\\(?:pub\\|priv\\|extern\\|linear\\|intrinsic\\|comptime\\)[ \t]+\\)*")
  "Regexp matching what may come before a definition's keyword.")

(defconst blood--definition-re
  (concat blood--modifiers-re
          "\\(?:\\(?:fn\\|struct\\|enum\\|union\\|trait\\|service\\|layer\\|bundle"
          "\\|type\\|const\\)[ \t]+\\(" blood--name-re
          "\\(?:\\." blood--name-re "\\)*\\)"
          "\\|impl\\_>[^\n{]*\\|test[ \t]+\"\\([^\"\n]*\\)\"\\)")
  "Regexp matching the start of a definition.
Group 1 is its name and group 2 a test's title.")

(defun blood--find-definition (search)
  "Call SEARCH until it matches a definition outside strings and comments."
  (let ((case-fold-search nil)
        found)
    (while (and (not found) (funcall search blood--definition-re nil t))
      (setq found (save-match-data
                    (save-excursion
                      (not (nth 8 (syntax-ppss (match-beginning 0))))))))
    found))

(defun blood-beginning-of-defun (&optional arg)
  "Move to the start of the ARGth definition before point.
With negative ARG, move forward."
  (interactive "p")
  (setq arg (or arg 1))
  (let ((found t))
    (if (> arg 0)
        (while (and found (> arg 0))
          (setq found (blood--find-definition #'re-search-backward)
                arg (1- arg)))
      (while (and found (< arg 0))
        (end-of-line)
        (setq found (blood--find-definition #'re-search-forward)
              arg (1+ arg)))
      (unless found (goto-char (point-max))))
    (when found
      (goto-char (match-beginning 0))
      (beginning-of-line))
    (and found t)))

(defun blood-end-of-defun ()
  "Move from the start of a definition to the line after it."
  (interactive)
  (let ((open (nth 1 (syntax-ppss (line-beginning-position))))
        (more t))
    (while more
      (end-of-line)
      (let ((state (syntax-ppss)))
        (setq more
              (and (not (eobp))
                   (or (nth 3 state)
                       (not (eql (nth 1 state) open))
                       (save-excursion
                         (forward-line)
                         (blood--continuation open)))))
        (forward-line)))))

(defun blood--definition-at-point ()
  "Return (NAME . TEST-TITLE) for the definition around point, or nil.
One of the two is nil."
  (save-excursion
    (let ((origin (point)))
      (end-of-line)
      (when (blood--find-definition #'re-search-backward)
        (let ((name (match-string-no-properties 1))
              (title (match-string-no-properties 2)))
          (goto-char (match-beginning 0))
          (blood-end-of-defun)
          (when (or (< origin (point)) (eobp))
            (cons name title)))))))

(defun blood-current-defun-name ()
  "Return the name of the definition around point."
  (let ((definition (blood--definition-at-point)))
    (or (car definition) (cdr definition))))

(defconst blood--imenu-generic-expression
  (let ((name (concat "\\(" blood--name-re "\\(?:\\." blood--name-re "\\)*\\)")))
    `(("Test" "^[ \t]*test[ \t]+\"\\([^\"\n]*\\)\"" 1)
      ("Constant" ,(concat blood--modifiers-re "const[ \t]+" name) 1)
      ("Service" ,(concat blood--modifiers-re
                          "\\(?:service\\|layer\\|bundle\\)[ \t]+" name)
       1)
      ("Type" ,(concat blood--modifiers-re
                       "\\(?:struct\\|enum\\|union\\|trait\\|type\\)[ \t]+" name)
       1)
      (nil ,(concat blood--modifiers-re "fn[ \t]+" name) 1)))
  "Imenu rules for `blood-mode'.")

;;;; Compiler

(defconst blood--compilation-errors
  '((blood-check
     "^\\(?:refused .*: \\)?\\[[[:alpha:]-]+\\] \\(?:\\(warning\\)\\|\\(advice\\|note\\)\\|[[:alpha:]]+\\)\\_>.* at \\([^:\n]+?\\.blood\\):\\([0-9]+\\):\\([0-9]+\\)"
     3 4 5 (1 . 2))
    (blood-excerpt
     "^ *--> \\([^:\n]+?\\.blood\\):\\([0-9]+\\):\\([0-9]+\\)" 1 2 3 0)
    ;; To a terminal, which a compilation buffer is, lint puts the severity
    ;; first.  Through a pipe it puts the location first.
    (blood-lint
     "^\\(?:\\(warning\\)\\|\\(advice\\|note\\)\\|error\\)\\[[^]\n]+\\] .*? at \\([^:\n]+?\\.blood\\):\\([0-9]+\\):\\([0-9]+\\):"
     3 4 5 (1 . 2))
    (blood-lint-piped
     "^\\([^:\n]+?\\.blood\\):\\([0-9]+\\):\\([0-9]+\\): \\(?:\\(warning\\)\\|\\(advice\\|note\\)\\|error\\)\\_>"
     1 2 3 (4 . 5))
    (blood-test
     "blood failure: .*(\\([^:\n]+?\\.blood\\):\\([0-9]+\\))" 1 2))
  "Patterns for the locations that the blood command prints.")

(dolist (entry blood--compilation-errors)
  (setf (alist-get (car entry) compilation-error-regexp-alist-alist) (cdr entry))
  (add-to-list 'compilation-error-regexp-alist (car entry)))

(defun blood--executable ()
  "Return the blood command to run."
  (let ((installed (expand-file-name "~/.blood/bin/blood")))
    (cond
     (blood-executable (expand-file-name blood-executable))
     ((file-remote-p default-directory) "blood")
     ((executable-find "blood"))
     ((file-executable-p installed) installed)
     (t "blood"))))

(defun blood--root ()
  "Return the directory that the compiler prints paths relative to.
That is the outermost workspace, or else the nearest package."
  (let ((dir default-directory) workspace)
    (while (setq dir (locate-dominating-file dir "workspace.blood"))
      (setq workspace dir
            dir (file-name-directory (directory-file-name dir)))
      (when (equal dir workspace) (setq dir "/nonexistent/")))
    (or workspace
        (locate-dominating-file default-directory "package.blood")
        default-directory)))

(defun blood--run (&rest args)
  "Run the blood command with ARGS from the project root."
  (let ((default-directory (blood--root)))
    (compile (mapconcat #'shell-quote-argument
                        (cons (blood--executable) (cons "--no-color" args)) " "))))

(defun blood-check ()
  "Check types and ownership across the project."
  (interactive)
  (blood--run "check"))

(defun blood-lint ()
  "Report lint findings across the project."
  (interactive)
  (blood--run "lint"))

(defun blood-build ()
  "Build the project."
  (interactive)
  (blood--run "build"))

(defun blood-run-file ()
  "Build and run the current file."
  (interactive)
  (unless buffer-file-name (user-error "This buffer has no file"))
  (blood--run "run" (file-relative-name buffer-file-name (blood--root))))

(defun blood-test ()
  "Run every test in the project."
  (interactive)
  (blood--run "test"))

(defun blood-test-at-point ()
  "Run the test around point."
  (interactive)
  (let ((title (cdr (blood--definition-at-point))))
    (unless title (user-error "Point is not in a test"))
    (blood--run "test" "-k" title)))

;;;; Language server

(defvar eglot-server-programs)
(defvar lsp-language-id-configuration)
(declare-function lsp-register-client "lsp-mode")
(declare-function lsp-stdio-connection "lsp-mode")
(declare-function make-lsp-client "lsp-mode")

(defun blood--server-command (&rest _)
  "Return the command line that starts the language server."
  (list (blood--executable) "lsp"))

(with-eval-after-load 'eglot
  (add-to-list 'eglot-server-programs '(blood-mode . blood--server-command)))

(with-eval-after-load 'lsp-mode
  (add-to-list 'lsp-language-id-configuration '(blood-mode . "blood"))
  (lsp-register-client
   (make-lsp-client :new-connection (lsp-stdio-connection #'blood--server-command)
                    :major-modes '(blood-mode)
                    :server-id 'blood)))

;;;; Mode

(defvar blood-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'blood-check)
    (define-key map (kbd "C-c C-l") #'blood-lint)
    (define-key map (kbd "C-c C-b") #'blood-build)
    (define-key map (kbd "C-c C-r") #'blood-run-file)
    (define-key map (kbd "C-c C-t") #'blood-test-at-point)
    (define-key map (kbd "C-c C-a") #'blood-test)
    map)
  "Keymap for `blood-mode'.")

;;;###autoload
(define-derived-mode blood-mode prog-mode "Blood"
  "Major mode for editing Blood source.

\\{blood-mode-map}"
  (setq-local comment-start "// ")
  (setq-local comment-end "")
  (setq-local comment-start-skip "///?[ \t]*")
  (setq-local parse-sexp-ignore-comments t)
  (setq-local parse-sexp-lookup-properties t)
  (setq-local syntax-propertize-function #'blood--syntax-propertize)
  (setq-local font-lock-defaults
              '(blood--font-lock-keywords
                nil nil nil
                (font-lock-syntactic-face-function . blood--syntactic-face)))
  (setq-local indent-tabs-mode nil)
  (setq-local indent-line-function #'blood-indent-line)
  (setq-local electric-indent-chars
              (append "{}()[]" electric-indent-chars))
  (setq-local beginning-of-defun-function #'blood-beginning-of-defun)
  (setq-local end-of-defun-function #'blood-end-of-defun)
  (setq-local add-log-current-defun-function #'blood-current-defun-name)
  (setq-local imenu-generic-expression blood--imenu-generic-expression)
  (setq-local imenu-case-fold-search nil))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.blood\\'" . blood-mode))

(provide 'blood-mode)
;;; blood-mode.el ends here
