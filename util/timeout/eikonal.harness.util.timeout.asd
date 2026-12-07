(defsystem "eikonal.harness.util.timeout"
  :description "Common Lisp port of the harness timeout arithmetic and deadline fusion"
  :long-description
  "Port of @deepseek-ai/dsh-timeout from TypeScript to Common Lisp.

CLAMP-TIMEOUT fills a caller's missing hint from a backend default and caps it.
MAKE-DEADLINE fuses an upstream cancellation with a timeout into one ABORT-SIGNAL.
IDLE-WATCHDOG counts only the time a blocking read is outstanding.  TIMEOUT-OF
recovers the timeout reason, and only when this deadline's own timer fired first,
so a nested outer deadline reads as an ordinary cancellation.

The original notifies through the platform's AbortSignal and leaves the hard kill
to each capability.  There is no such global here, so src/signal.lisp supplies one;
see its header for what the port keeps and what it drops.  Durations are seconds,
as they are throughout this port."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "time-package")
                             (:file "time-instant")
                             (:file "package")
                             (:file "errors")
                             (:file "signal")
                             (:file "timeout"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.timeout/tests"))))

(defsystem "eikonal.harness.util.timeout/tests"
  :description "FiveAM test suite for the harness timeout Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "signal")
                             (:file "timeout")
                             (:file "time-test-package")
                             (:file "time-test-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.timeout/tests '#:run-tests)))
