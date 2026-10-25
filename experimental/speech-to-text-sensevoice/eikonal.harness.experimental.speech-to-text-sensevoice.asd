(defsystem "eikonal.harness.experimental.speech-to-text-sensevoice"
  :description "Common Lisp port of SenseVoice's input checks and download diagnostics"
  :long-description
  "Port of @deepseek-ai/dsh-speech-to-text-sensevoice from TypeScript to Common Lisp.

INPUT.LISP is the language support and the recording checks that run before the
native recognizer is touched.  DOWNLOAD-ERROR.LISP classifies native network and
filesystem causes without publishing their messages, and words the preparation
failure a client sees.

Not ported yet: the runtime resolution, the recognizer worker, and the inference
binding, which need the native runtime.  See log.md.

Components load in the order PACKAGE, INPUT, DOWNLOAD-ERROR."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.experimental.speech-to-text" "eikonal.harness.util.json" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "input")
                             (:file "download-error"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.speech-to-text-sensevoice/tests"))))

(defsystem "eikonal.harness.experimental.speech-to-text-sensevoice/tests"
  :description "FiveAM test suite for the SenseVoice input and download port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.speech-to-text-sensevoice" "eikonal.harness.experimental.speech-to-text"
               "eikonal.harness.util.json" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.speech-to-text-sensevoice/tests '#:run-tests)))
