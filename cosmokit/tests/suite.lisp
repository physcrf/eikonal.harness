;;;; suite.lisp --- the test suite and its entry point

(in-package #:cosmokit/tests)

(def-suite cosmokit-suite
  :description "Common Lisp port of the Cosmokit utilities Schemastery reads.")

(in-suite cosmokit-suite)

(defun octets (&rest bytes)
  "Build an octet vector from BYTES, for comparison with what the helpers yield."
  (make-array (length bytes) :element-type '(unsigned-byte 8)
                             :initial-contents bytes))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'cosmokit-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Cosmokit Common Lisp port~%" passed)
    (unless passed
      (error "cosmokit test suite failed"))
    t))
