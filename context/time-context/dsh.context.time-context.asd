(defsystem "dsh.context.time-context"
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
  :depends-on ("uiop" "dsh.util.json" "dsh.core.session" "dsh.core.agent"
               "dsh.session.session-projection" "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "timestamp")
                             (:file "render")
                             (:file "fold"))))
  :in-order-to ((test-op (test-op "dsh.context.time-context/tests"))))

(defsystem "dsh.context.time-context/tests"
  :description "FiveAM test suite for the time-context port"
  :depends-on ("dsh.context.time-context" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.context.time-context/tests '#:run-tests)))
