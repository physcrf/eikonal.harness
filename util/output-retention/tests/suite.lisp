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

;;; ---------------------------------------------------------------------------
;;; Closed retainer kinds (P8.2)
;;;

(test the-text-retainer-kinds-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-retainer
          (strategy kind) eikonal.harness.util.output-retention::+text-retention-kinds+
        (:head nil)))))

(test the-debug-policy-actions-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-action
          (action condition previous-hook invoke)
          eikonal.harness.util.output-retention::+debug-policy-actions+
        (:invoke-debugger nil)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests output-retention-suite "Harness output retention Common Lisp port")
