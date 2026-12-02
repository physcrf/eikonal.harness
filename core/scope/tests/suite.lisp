;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.core.scope/tests)

(def-suite scope-suite
  :description "The scoped-context primitive: scope identity, event routing, and layer storage.")

(in-suite scope-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun mint-scope (ctx key)
  "Mint a scope under CTX, the way a composition's registration owner does.

A host scope is a context with its own fiber, so there is no plugin body to mount
first: the scope is usable as soon as CREATE-SCOPE returns."
  (create-scope ctx key))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The original matches its two scope-chain failures by message, because neither
carries a distinct error class; the same report is what this port can match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun fresh-key (&rest parts)
  "A fresh opaque scope key tagged with PARTS.

The original spells its keys as `{ name: 'outer' }' object literals; a list is
the same identity-compared value here, and the parts make a failure report
readable."
  (list* :scope-key parts))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests scope-suite "Harness scoped-context primitive Common Lisp port")
