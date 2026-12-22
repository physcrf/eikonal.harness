(defsystem "eikonal.harness.util.threads"
  :description "Portable thread and lock vocabulary for the harness"
  :long-description
  "One thin layer over BORDEAUX-THREADS for the harness subsystems.

The source used to spell SB-THREAD directly in 22 files.  Most of that is a
straight rename: MAKE-MUTEX, WITH-MUTEX, MAKE-THREAD, MAKE-WAITQUEUE and the
semaphore operations all have a BORDEAUX-THREADS equivalent.  Three things do
not, and live here so the SBCL-specific part is one file instead of twenty-two:

  * CONDITION-BROADCAST (BORDEAUX-THREADS only signals one waiter),
  * JOIN-THREAD with :TIMEOUT/:DEFAULT (BORDEAUX-THREADS only joins),
  * the old names, kept so call sites do not have to learn a second vocabulary.

The layer is deliberately not a general threading library: it exists so a port
can replace one file's implementation, not so every subsystem invents its own."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("bordeaux-threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "threads"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.threads/tests"))))

(defsystem "eikonal.harness.util.threads/tests"
  :description "FiveAM test suite for the harness thread vocabulary"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.threads" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.threads/tests '#:run-tests)))
