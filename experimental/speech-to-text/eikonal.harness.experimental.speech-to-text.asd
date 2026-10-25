(defsystem "eikonal.harness.experimental.speech-to-text"
  :description "Common Lisp port of the speech capability's audio validation"
  :long-description
  "Port of @deepseek-ai/dsh-speech-to-text's wave check and the speech controller's
encoding limits: canonical base64, the byte bound, and the canonical 16 kHz mono PCM16
WAV shape.

Not ported: the speech service, its providers, and the Remote controller.

Components load in the order PACKAGE, WAVE, BASE64."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "wave")
                             (:file "base64"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.speech-to-text/tests"))))

(defsystem "eikonal.harness.experimental.speech-to-text/tests"
  :description "FiveAM test suite for the speech audio validation"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.speech-to-text" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.speech-to-text/tests '#:run-tests)))
