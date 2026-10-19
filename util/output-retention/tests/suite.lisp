;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.output-retention/tests)

(def-suite output-retention-suite
  :description "Bounded output: item and text retention, omission metadata, wording.")

(in-suite output-retention-suite)

(defun utf8 (string)
  "STRING's UTF-8 octets, for pushing a raw chunk."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun octets (&rest values)
  "An octet vector holding VALUES."
  (make-array (length values) :element-type '(unsigned-byte 8)
                              :initial-contents values))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'output-retention-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness output retention Common Lisp port~%" passed)
    (unless passed
      (error "The harness output retention test suite failed."))
    passed))
