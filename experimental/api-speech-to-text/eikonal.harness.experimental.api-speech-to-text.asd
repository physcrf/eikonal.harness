(defsystem "eikonal.harness.experimental.api-speech-to-text"
  :description "Common Lisp port of the speech request's admission checks"
  :long-description
  "Port of @deepseek-ai/dsh-api-speech-to-text from TypeScript to Common Lisp.

CONTROLLER.LISP is ported: the config limits, the canonical-base64 and byte-limit
admission, the recording check, the `speech/invalid-audio' refusal, and the
catalog shape that pairs a readiness snapshot with the limits.

Not ported yet: the Remote service decorators, the follow() stream, and the
provider submission.  See log.md.

Components load in the order PACKAGE, CONTROLLER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.crypto" "eikonal.harness.experimental.speech-to-text")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "controller"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.api-speech-to-text/tests"))))

(defsystem "eikonal.harness.experimental.api-speech-to-text/tests"
  :description "FiveAM test suite for the speech request checks"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.api-speech-to-text" "eikonal.harness.util.crypto"
               "eikonal.harness.experimental.speech-to-text" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.api-speech-to-text/tests '#:run-tests)))
