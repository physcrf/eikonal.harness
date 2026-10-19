;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.fs.fs/tests)

(def-suite fs-suite
  :description "The filesystem seam: registration, disposal, and the provider contract.")

(in-suite fs-suite)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun mount-fake ()
  "Mount a fresh fake backend and answer (VALUES CTX FIBER)."
  (let ((ctx (cordis:make-context)))
    (values ctx (cordis:context-plugin ctx 'fake-file-system))))

(defun fake-of (ctx)
  "The `fs` service CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx "fs"))

(defun octets (string)
  "STRING as the octet vector a raw read answers with."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun joined-text (chunks)
  "The text CHUNKS carry, which is what a consumer of a chunk stream reads."
  (apply #'concatenate 'string (coerce chunks 'list)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'fs-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness filesystem seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness filesystem seam test suite failed."))
    passed))
