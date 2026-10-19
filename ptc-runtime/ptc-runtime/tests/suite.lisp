;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime/tests)

(def-suite ptc-runtime-suite
  :description "The PTC execution seam: its exclusion tables, its registration, and its contract.")

(in-suite ptc-runtime-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun boot ()
  "Mount a fresh stub runtime and answer (VALUES CTX FIBER)."
  (let ((ctx (cordis:make-context)))
    (values ctx (cordis:context-plugin ctx 'stub-runtime))))

(defun runtime-of (ctx)
  "The PTC runtime CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +ptc-runtime-service-name+))

(defun %without (plist &rest keys)
  "PLIST without the entries KEYS name, in order."
  (loop for (key value) on plist by #'cddr
        unless (member key keys) collect key and collect value))

(defun callables (&rest pairs)
  "A namespace's callable members, as the EQUAL table the seam takes.

PAIRS alternates a callable name and the function it names.  A table rather than a
plist because the keys are arbitrary strings the program spells, which is why the
seam's own contract says `__proto__' and `constructor' are ordinary entries."
  (let ((table (make-hash-table :test #'equal)))
    (loop for (name function) on pairs by #'cddr
          do (setf (gethash name table) function))
    table))

(defun namespace (global functions &optional error-class)
  "One binding namespace over GLOBAL, exposing FUNCTIONS.

ERROR-CLASS is stated only when the caller declares one, the way the original's
optional member is absent rather than undefined."
  (list* :global global :functions functions
         (when error-class (list :error-class error-class))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'ptc-runtime-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness PTC execution seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness PTC execution seam test suite failed."))
    passed))
