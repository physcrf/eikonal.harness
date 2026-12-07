(defsystem "eikonal.harness.util.buffer"
  :description "A growable octet buffer shared by the stream framers"
  :long-description
  "Bulk-append and prefix-drop over one adjustable octet vector, so a decoder pays one copy per
chunk instead of one call and bounds check per octet.

Components load in the order PACKAGE, BUFFER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "deque-package")
                             (:file "deque")
                             (:file "package")
                             (:file "buffer"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.buffer/tests"))))

(defsystem "eikonal.harness.util.buffer/tests"
  :description "FiveAM test suite for the octet buffer"
  :depends-on ("eikonal.harness.util.buffer" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "deque-test-package")
                             (:file "deque-test-suite")
                             (:file "deque-test-cases"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.buffer/tests '#:run-tests)))
