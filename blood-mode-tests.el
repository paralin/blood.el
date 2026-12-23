;;; blood-mode-tests.el --- Tests for blood-mode  -*- lexical-binding: t; -*-

;; Copyright (c) 2026 Christian Stewart <christian@cjs.zip>
;; SPDX-License-Identifier: MIT

;;; Code:

(require 'ert)
(require 'imenu)
(require 'blood-mode)

(defmacro blood-tests--with (text &rest body)
  "Run BODY in a `blood-mode' buffer holding TEXT, with point at the start."
  (declare (indent 1))
  `(with-temp-buffer
     (insert ,text)
     (blood-mode)
     (goto-char (point-min))
     ,@body))

(defun blood-tests--state (text needle)
  "Return the parser state just before NEEDLE in TEXT."
  (blood-tests--with text
    (search-forward needle)
    (syntax-ppss (match-beginning 0))))

(defun blood-tests--face (text needle)
  "Return the faces on the first character of NEEDLE in TEXT, as a list."
  (blood-tests--with text
    (font-lock-ensure)
    (search-forward needle)
    (let ((face (get-text-property (match-beginning 0) (quote face))))
      (if (listp face) face (list face)))))

(defun blood-tests--stable (text)
  "Check that indenting TEXT from scratch gives TEXT back."
  (blood-tests--with (replace-regexp-in-string "^ +" "" text)
    (let ((inhibit-message t)) (indent-region (point-min) (point-max)))
    (should (equal (buffer-string) text))))

;;;; Strings

(ert-deftest blood-strings-end-where-the-compiler-ends-them ()
  (dolist (string '("\"plain\"" "\"esc \\\" quote\"" "\"two\nlines\""
                    "\"a ${g(\"x\")} b\"" "\"a ${g(\"x}\")} b\""
                    "\"a ${g(\"in ${h(\"deep\")}\")} b\"" "\"a ${\n g(\"x\")\n} b\""
                    "\"$$ {\"" "r\"back\\\"" "r#\"a \"quoted\" \\ // no \"#"
                    "r##\"x \"# y\"##" "r#\"a\n\"b\" \\\n\"#" "b\"hi\\x00\\n\""
                    "'\"'" "'\\''" "'\\\\'" "'{'" "'\\x41'"))
    (ert-info (string :prefix "String: ")
      (let ((state (blood-tests--state (concat "fn f() { g(" string ") END }") "END")))
        (should-not (nth 8 state))
        (should (= 1 (car state)))))))

(ert-deftest blood-block-strings-hold-quotes ()
  (dolist (body '("it's \"quoted\" // no" "${f(\"x\")} \"" "{\"a\": \"b\"}" ""))
    (let ((text (format "let a = \"\"\"\n  %s\n  \"\"\"\nlet end = 1\n" body)))
      (should-not (nth 3 (blood-tests--state text "let end")))
      (should (nth 3 (blood-tests--state text "\n  \"\"\"")))))
  ;; Without the line break it is an empty string and then another.
  (should-not (nth 3 (blood-tests--state "f(\"\", \"\") + end" "end"))))

(ert-deftest blood-strings-survive-edits-inside-them ()
  (blood-tests--with "let a = r#\"one\ntwo \" three\nfour\"#\nEND"
    (save-excursion (syntax-ppss (point-max)))
    (search-forward "three")
    (insert " \"more\\")
    (should-not (nth 8 (syntax-ppss (point-max)))))
  (blood-tests--with "let a = \"x ${\n g(\"y\")\n} z\"\nEND"
    (save-excursion (syntax-ppss (point-max)))
    (search-forward "\"y")
    (insert "y")
    (should-not (nth 8 (syntax-ppss (point-max))))))

(ert-deftest blood-half-typed-interpolation-stays-in-its-string ()
  (should-not (nth 8 (blood-tests--state "f(\"a ${b\")\nEND" "END"))))

(ert-deftest blood-comments-are-line-comments ()
  (should-not (nth 8 (blood-tests--state "// it's \"open\nEND" "END")))
  (should-not (nth 8 (blood-tests--state "a /* b\nEND" "END")))
  (should (nth 3 (blood-tests--state "\"http://END\"" "END"))))

;;;; Colors

(ert-deftest blood-colors ()
  (pcase-dolist
      (`(,text ,needle ,face)
       '(("pub fn Line.total(l: Line) -> u64 { }" "total" font-lock-function-name-face)
         ("pub fn Line.total(l: Line) -> u64 { }" "Line" font-lock-type-face)
         ("pub fn Line.total(l: Line) -> u64 { }" "u64" font-lock-type-face)
         ("priv fn f() { }" "priv" font-lock-keyword-face)
         ("fn f() fails { E } { }" "fails" font-lock-keyword-face)
         ("/// Doc\n" "Doc" font-lock-doc-face)
         ("// Note\n" "Note" font-lock-comment-face)
         ("@derive(Copy)" "@derive" font-lock-preprocessor-face)
         ("const MAX_LINES: u64 = 1" "MAX_LINES" font-lock-constant-face)
         ("f(\"a $name\")" "$name" font-lock-variable-name-face)
         ("f(\"a ${x.y}\")" "x.y" font-lock-variable-name-face)))
    (ert-info (text :prefix "Source: ")
      (should (memq face (blood-tests--face text needle))))))

(ert-deftest blood-names-are-not-colored-as-keywords ()
  (dolist (case '(("x.view()" "view") ("let a = r#region" "r#region")
                  ("type = 3" "type") ("f(service, 1)" "service")))
    (ert-info ((car case) :prefix "Source: ")
      (should-not (memq 'font-lock-keyword-face
                        (blood-tests--face (car case) (cadr case)))))))

(ert-deftest blood-raw-strings-and-double-dollars-do-not-interpolate ()
  (should (equal (blood-tests--face "f(r\"$name\")" "$name") '(font-lock-string-face)))
  (should (equal (blood-tests--face "f(\"$$name\")" "$$name") '(font-lock-string-face))))

;;;; Indentation

(ert-deftest blood-indents-a-dot-by-what-follows-it ()
  (blood-tests--stable "fn f(s: str) -> Option<u64> {
    s
        .trim()
        .len()
    g(s)
    .None
}
"))

(ert-deftest blood-indents-signatures ()
  (blood-tests--stable "pub fn f(a: u64,
    b: u64) -> u64
    needs { std.sys.Fs }
    fails { E } {
    a + b
}
"))

(ert-deftest blood-indents-expressions ()
  (blood-tests--stable "fn f(a: bool, b: bool) -> bool {
    if a
        && b {
        g()
    } else {
        h()
    }
    let x =
        a ||
        b
    match x {
        // Both ways.
        true =>
            a,
        false => {
            b
        },
    }
}
"))

(ert-deftest blood-indents-like-blood-fmt ()
  (blood-tests--stable "fn f(x: u64) -> u64 {
    if x > 1 { return 1 }
    else if x > 2 { return 2 }
    let y = if x > 1 { 1 }
        else if x > 2 { 2 }
        else { 3 }
    let z = if x > 1 {
        1
    }
    else {
        2
    }
    match e {
        .A
        | .B => 1
        .C => y
            | z
    }
    assert e
        is .A
}
"))

(ert-deftest blood-indents-closures ()
  (blood-tests--stable "fn f(xs: Vec<u64>) {
    xs.filter { x =>
        x > 1
    }
    xs
        .map { x =>
            x + 1
        }
    g(1, {
        a: 2,
    })
}
"))

(ert-deftest blood-never-moves-text-inside-a-string ()
  (blood-tests--with "fn f() {\n    g(\"one\n  two\n      three\")\n}\n"
    (let ((text (buffer-string)) (inhibit-message t))
      (indent-region (point-min) (point-max))
      (should (equal (buffer-string) text)))))

;;;; Navigation

(defconst blood-tests--file "namespace shop

@derive(Copy) pub struct Line { n: u64 }

pub fn Line.total(l: Line) -> u64
    fails { E } {
    \"fn no() {\"
    l.n
}

priv const MAX: u64 = 1

test \"adds up\" {
    assert true
}
")

(ert-deftest blood-moves-by-definition ()
  (blood-tests--with blood-tests--file
    (search-forward "l.n")
    (beginning-of-defun)
    (should (looking-at-p "pub fn Line.total"))
    (end-of-defun)
    (should (looking-back "l\\.n\n}\n" (point-min)))
    (search-forward "assert")
    (should (equal (blood--definition-at-point) '(nil . "adds up")))
    (goto-char (point-min))
    (should-not (blood--definition-at-point))
    ;; Forward past the look-alike inside a string.
    (search-forward "fails")
    (blood-beginning-of-defun -1)
    (should (looking-at-p "priv const MAX"))))

(ert-deftest blood-lists-definitions ()
  (blood-tests--with blood-tests--file
    (let ((index (imenu--make-index-alist t)))
      (should (assoc "Line.total" index))
      (should (assoc "Line" (cdr (assoc "Type" index))))
      (should (assoc "MAX" (cdr (assoc "Constant" index))))
      (should (assoc "adds up" (cdr (assoc "Test" index)))))))

;;;; Compiler

(defun blood-tests--messages (output)
  "Return (TYPE FILE LINE COLUMN) for each location in compiler OUTPUT."
  (with-temp-buffer
    (compilation-mode)
    (let ((inhibit-read-only t)) (insert output))
    (compilation--ensure-parse (point-max))
    (goto-char (point-min))
    (let (found match)
      (while (setq match (text-property-search-forward 'compilation-message))
        (let* ((message (prop-match-value match))
               (loc (compilation--message->loc message)))
          (cl-pushnew (list (compilation--message->type message)
                            (caar (compilation--loc->file-struct loc))
                            (compilation--loc->line loc)
                            (compilation--loc->col loc))
                      found :test #'equal)))
      (nreverse found))))

(ert-deftest blood-finds-locations-in-real-output ()
  (should (equal (blood-tests--messages "\
[check] rejected type_mismatch: expected `i64`, found `str` (p.g) at p/src/a.blood:2:27 (expr 0)
 --> p/src/a.blood:2:27
  |
2 | pub fn g(x: i64) -> i64 { x + \"a\" }
")
                 '((2 "p/src/a.blood" 2 27) (0 "p/src/a.blood" 2 27))))
  (should (equal (blood-tests--messages "\
refused q.bad one: [check] rejected untyped_literal: the literal has no type (q.bad one) at a_tests.blood:6:12 (expr 2)
")
                 '((2 "a_tests.blood" 6 12))))
  (should (equal (blood-tests--messages "\
advice[unmarked_copy] p.E (whole): `struct` holds only values that copy
warning[silent_catch] p.f at src/lint.blood:4:47: catch-all arm drops the failure
")
                 '((1 "src/lint.blood" 4 47))))
  (should (equal (blood-tests--messages "\
a.blood:4:47: warning lint[silent_catch] (n.f): catch-all arm drops the failure
")
                 '((1 "a.blood" 4 47))))
  (should (equal (blood-tests--messages "\
  fail cases=1: blood failure: assert failed in bt:bt.ok.fails#b8996dc6411e (src/ok.blood:4)
")
                 '((2 "src/ok.blood" 4 nil)))))

(ert-deftest blood-runs-from-the-outermost-workspace ()
  (let* ((root (file-name-as-directory (make-temp-file "blood" t)))
         (source (expand-file-name "p/src/" root)))
    (unwind-protect
        (progn
          (make-directory source t)
          (write-region "" nil (expand-file-name "p/package.blood" root) nil 'quiet)
          (let ((default-directory source))
            (should (file-equal-p (blood--root) (expand-file-name "p" root)))
            (write-region "" nil (expand-file-name "workspace.blood" root) nil 'quiet)
            (should (file-equal-p (blood--root) root))))
      (delete-directory root t))))

(provide 'blood-mode-tests)
;;; blood-mode-tests.el ends here
