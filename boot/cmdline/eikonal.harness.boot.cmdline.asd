(defsystem "eikonal.harness.boot.cmdline"
  :description "Common Lisp port of the harness command-line handoff"
  :long-description
  "Port of @deepseek-ai/dsh-cmdline from TypeScript to Common Lisp: the immutable
command line a launcher hands to the app it boots.

Two parts of the original have no counterpart here:

  parseCmdline and its three helpers
    All four exist to drive `commander`: the parser itself, the structural read
    of its private `_actionHandler`, its exit and output routing, and a test for
    its control-flow error.  This port has no argument parser to drive.

  exitOnStdinEnd
    Subscribes to the `end` event of the process's standard input.  A Common Lisp
    stream reports end of file by returning it from a read rather than by
    signalling it to a listener, and a synchronous port has no event loop to
    deliver one on, so there is no event to subscribe to.

A service value is a function here, which is also how the boot glue publishes its
path resolver; the three accessors stand in for the property access the original
gets from the language."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "cmdline"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.cmdline/tests"))))

(defsystem "eikonal.harness.boot.cmdline/tests"
  :description "FiveAM test suite for the cmdline Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.boot.cmdline" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "cmdline"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.cmdline/tests '#:run-tests)))
