(defsystem "eikonal.harness.util.atomic-write"
  :description "Common Lisp port of the harness atomic file replacement and writer lock"
  :long-description
  "Port of @deepseek-ai/dsh-atomic-write from TypeScript to Common Lisp.

WRITE-FILE-ATOMIC writes a random-suffix sibling with exclusive create and the
caller's permission bits, then renames it over the target, so a reader observes
either the old or the new complete content and a replaced file ends up with
exactly the stated mode.  WITH-FILE-LOCK serializes writers of one file through
an exclusively created `<file>.lock` sibling, so a read-modify-commit cycle
cannot resurrect a state another writer just replaced.  Readers stay lock-free,
because the rename commit is atomic.

Two parts of the original are gone.  Its Windows rename retry and its Windows
lock-contention probe exist for EACCES, EBUSY, and EPERM behaviour this port's
platform does not have; a failed rename or lock create is reported as the kernel
reported it.  The kernel calls themselves go through SBCL's POSIX layer, because
the standard cannot create a file exclusively and state its permission bits in
the same call.  See src/atomic-write.lisp."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "atomic-write"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.atomic-write/tests"))))

(defsystem "eikonal.harness.util.atomic-write/tests"
  :description "FiveAM test suite for the harness atomic-write Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.atomic-write" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "atomic-write"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.atomic-write/tests '#:run-tests)))
