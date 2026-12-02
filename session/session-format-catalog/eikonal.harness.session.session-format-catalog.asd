(defsystem "eikonal.harness.session.session-format-catalog"
  :description "Common Lisp port of the first-party Session format migration catalog"
  :long-description
  "Port of @deepseek-ai/dsh-session-format-catalog from TypeScript to Common Lisp.

The build-static first-party migration catalog: it composes the five released
physical codecs and the four adjacent migrations into one catalog value and
supplies the two current-restore callbacks and the current-header restorer a
JSONL persistence backend holds.  A restore classifies a stored header without
reading a row, then consumes a body once through one decoder and the unique
chain of adjacent stages.

The catalog composes four adjacent migrations, and upstream imports the v0-to-v1
edge from @deepseek-ai/dsh-session-format-v0-to-v1; this package takes it from
that sibling port, exactly as it takes the two codecs and the v3 validators.

`dsh-compaction-image-offload' supplies the one `image/offload' message
projection a detached current replay must register; `eikonal.harness.native.session' owns the
installed vocabulary, the projection list, and the Session constructor the
current-artifact validators pass through."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.session.session-format"
               "eikonal.harness.session.session-format-v0-to-v1"
               "eikonal.harness.session.session-format-v1-to-v2"
               "eikonal.harness.session.session-format-v2-to-v3"
               "eikonal.harness.session.session-format-v3-to-v4"
               "eikonal.harness.native.session"
               "eikonal.harness.native.compaction-image-offload")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "message-projections")
                             (:file "current")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-format-catalog/tests"))))

(defsystem "eikonal.harness.session.session-format-catalog/tests"
  :description "FiveAM test suite for the first-party Session format catalog port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-format-catalog"
               "eikonal.harness.session.session-format"
               "eikonal.harness.native.session"
               "eikonal.harness.native.compaction-image-offload"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "current")
                             (:file "preset-migration")
                             (:file "catalog"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-format-catalog/tests '#:run-tests)))
