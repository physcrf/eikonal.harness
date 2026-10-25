(defsystem "eikonal.harness.util.deque"
  :description "Common Lisp port of the harness circular deque"
  :long-description
  "Port of @deepseek-ai/dsh-deque from TypeScript to Common Lisp.

DEQUE is a circular vector with a head index and a live count, giving amortized
constant-time PUSH-BACK, PUSH-FRONT and POP-FRONT.  A removed entry's slot is
cleared before the storage is compacted, so the storage cannot keep a dead entry
alive, and the storage halves once the live count falls to a quarter of it, so a
queue that drains and refills does not hold a peak-size vector forever.

The original's `undefined` is NIL here, so a deque holding NIL and an empty deque
both answer NIL to DEQUE-POP-FRONT; DEQUE-SIZE tells them apart.  Its backing
array is private, and so is this port's, which is why the tests that pin
retention read it through the package's own accessor."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "deque"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.deque/tests"))))

(defsystem "eikonal.harness.util.deque/tests"
  :description "FiveAM test suite for the harness deque Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.deque" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "deque"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.deque/tests '#:run-tests)))
