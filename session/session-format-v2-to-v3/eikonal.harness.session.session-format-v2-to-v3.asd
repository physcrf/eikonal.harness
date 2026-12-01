(defsystem "eikonal.harness.session.session-format-v2-to-v3"
  :description "Common Lisp port of the released v2-to-v3 Session format migration"
  :long-description
  "Port of @deepseek-ai/dsh-session-format-v2-to-v3 from TypeScript to Common Lisp.

The third released generation's physical codec, the audited V2 migration
admission and V3 payload validation, the explicit local-coordinate remapper, and
the adjacent migration that promotes streaming system prompts and canonicalises
the V3 envelope and the PTC vocabulary.

The package re-exports the released-v2 codec and every name the v2-to-v3
vocabulary adds: `releasedV3SessionFormatCodec' (the seam splits the one
JavaScript object that both reads and encodes into a codec and an encoder, so
`released-v3-session-format-encoder' is this port's own second name),
`assertV3RowAdmission', `assertV3EventAdmission', `assertReleasedV3Header',
`restoreReleasedV3Artifact', and `sessionFormatV2ToV3'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.session.session-format"
               "eikonal.harness.session.session-format-v0-to-v1"
               "eikonal.harness.session.session-format-v1-to-v2"
               "eikonal.harness.util.json"
               "sb-md5")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "helpers")
                             (:file "payload")
                             (:file "references")
                             (:file "validation")
                             (:file "codec")
                             (:file "migration"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-format-v2-to-v3/tests"))))

(defsystem "eikonal.harness.session.session-format-v2-to-v3/tests"
  :description "FiveAM test suite for the released v2-to-v3 format migration"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-format-v2-to-v3"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "payload")
                             (:file "codec")
                             (:file "migration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-format-v2-to-v3/tests '#:run-tests)))
