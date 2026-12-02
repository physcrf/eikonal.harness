(defsystem "eikonal.harness.session.session-format-v1-to-v2"
  :description "Common Lisp port of the released v1-to-v2 Session format migration"
  :long-description
  "Port of @deepseek-ai/dsh-session-format-v1-to-v2 from TypeScript to Common Lisp.

The second released generation's frozen event inventory, the physical codec that
reads and writes it, the logical validators that decide whether a detached v2
artifact is one a current build may construct a Session from, and the adjacent
migration that embeds the released-v1 top-level `assistant/chunk' events into v2
`assistant/attempt' events.

The package re-exports the released-v1 codec and every name the frozen v1-to-v2
vocabulary adds: `released-v2-session-format-codec',
`released-v2-session-format-encoder' (the seam splits the one JavaScript object
that both reads and encodes into a codec and an encoder), the two disposition
constants, the migration, and the two logical validators."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.session.session-format"
               "eikonal.harness.session.session-format-v0-to-v1"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "helpers")
                             (:file "dispositions")
                             (:file "validation")
                             (:file "codec")
                             (:file "migration"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-format-v1-to-v2/tests"))))

(defsystem "eikonal.harness.session.session-format-v1-to-v2/tests"
  :description "FiveAM test suite for the released v1-to-v2 format migration"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-format-v1-to-v2"
               "eikonal.harness.native.session"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "codec")
                             (:file "validation")
                             (:file "migration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-format-v1-to-v2/tests '#:run-tests)))
