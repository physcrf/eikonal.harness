(defsystem "eikonal.harness.context.time-context"
  :description "Common Lisp port of the time-context request clock"
  :long-description
  "Port of @deepseek-ai/dsh-time-context from TypeScript to Common Lisp.

TIMESTAMP.LISP formats the durable timestamp a reading carries, RENDER.LISP the text
one eligible step appends, and FOLD.LISP the projector state and one step's
eligibility decision.

Not ported yet: registering the projector and the pre-step listener with a live
composition — both are compositions over these functions.  Zones are UTC or fixed offsets: this port has no IANA database, and an
IANA name is refused rather than silently treated as the process zone.  See log.md.

Components load in the order PACKAGE, TIMESTAMP, RENDER, FOLD."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.json" "eikonal.harness.native.session" "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection" "eikonal.harness.native.host" "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "timestamp")
                             (:file "render")
                             (:file "fold"))))
  :in-order-to ((test-op (test-op "eikonal.harness.context.time-context/tests"))))

(defsystem "eikonal.harness.context.time-context/tests"
  :description "FiveAM test suite for the time-context port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.host"
               "eikonal.harness.util.test-support"
               "eikonal.harness.context.time-context" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.context.time-context/tests '#:run-tests)))
