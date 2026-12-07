;;;; check-reference.lisp --- regenerate the reference tables and diff them.
;;;;
;;;;   sbcl --non-interactive --load tools/check-reference.lisp
;;;;
;;;; Exits non-zero when a generated `docs/reference/*.md` differs from what the
;;;; loaded image answers.  The work lives in reference.lisp's `--check' mode;
;;;; this file is the obvious entry point a reviewer or hook calls.

(cl:in-package #:cl-user)

(push :eikonal-reference-loaded *features*)
(load (merge-pathnames "reference.lisp"
                       (directory-namestring *load-truename*)))
(uiop:quit (if (zerop (check-reference)) 0 1))
