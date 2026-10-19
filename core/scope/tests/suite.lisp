;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.core.scope/tests)

(def-suite scope-suite
  :description "The scoped-context primitive: scope identity, event routing, and layer storage.")

(in-suite scope-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun mint-scope (ctx key)
  "Mint a scope inside a host plugin, the way the original's helper mounts one.

The scope is built from the host plugin's own context, so it inherits that
plugin's dependency API rather than the root's."
  (let ((scope nil))
    (context-plugin ctx (lambda (inner config)
                          (declare (ignore config))
                          (setf scope (create-scope inner key))))
    scope))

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

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'scope-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness scoped-context primitive Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness scoped-context primitive test suite failed."))
    passed))
