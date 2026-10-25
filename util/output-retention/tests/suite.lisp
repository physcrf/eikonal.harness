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

(eikonal.harness.util.test-support:define-test-runner
    run-tests output-retention-suite "Harness output retention Common Lisp port")
