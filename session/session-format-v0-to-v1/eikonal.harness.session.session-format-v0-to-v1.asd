(defsystem "eikonal.harness.session.session-format-v0-to-v1"
  :description "Common Lisp port of the released v0 and v1 Session format codecs"
  :long-description
  "Port of @deepseek-ai/dsh-session-format-v0-to-v1 from TypeScript to Common Lisp.

The first released generation's frozen event inventory, the two physical codecs
that read it, the logical validators that decide whether a detached artifact is
one a current build may construct a Session from, and the identity migration that
promotes released v0 into the shared released-v1 layout.  A released log may
carry a packed Assistant row instead of one `assistant/chunk' per chunk, so the
two codecs decode that row into a compact run and leave its expansion to whoever
cannot handle the run itself; the migration is that reader for the v0 edge, and
it normalises the retired vocabulary, the historical `assistant/message'
provenance, and the request-header `messagePrefix' on the way through."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.session.session-format"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.home-paths")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "dispositions")
                             (:file "validation-helpers")
                             (:file "payload-validation")
                             (:file "validation")
                             (:file "codec")
                             (:file "relationships")
                             (:file "migration"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-format-v0-to-v1/tests"))))

(defsystem "eikonal.harness.session.session-format-v0-to-v1/tests"
  :description "FiveAM test suite for the released v0 and v1 format codecs"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-format-v0-to-v1"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-format-v0-to-v1/tests '#:run-tests)))
