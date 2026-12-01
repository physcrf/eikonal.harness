(defsystem "eikonal.harness.session.session-format"
  :description "Common Lisp port of the harness session-format migration machinery"
  :long-description
  "Port of @deepseek-ai/dsh-session-format from TypeScript to Common Lisp.

The pure adjacent Session format planner and its streaming migration compiler,
the lossless JSON checks that guard the durable boundary, and the canonical
`session[.vN].jsonl' basename every generation-addressed artifact shares.
Persistence code either restores a current Session directly or composes the
unique sequence of adjacent migrations while consuming physical rows once.

The original's `cordis' is a peer dependency that no source file imports, so this
system does not depend on it either.  `dsh-util-values' supplies the lossless
JSON snapshot and the freeze; `eikonal.harness.util.json' is added for the one value the
plist model cannot spell, the empty object, and for the object test that goes
with it — a dependency the original does not have because JavaScript needs
neither."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.values"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "error")
                             (:file "json")
                             (:file "filename")
                             (:file "types")
                             (:file "context")
                             (:file "chain")
                             (:file "catalog"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-format/tests"))))

(defsystem "eikonal.harness.session.session-format/tests"
  :description "FiveAM test suite for the session-format migration port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-format"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "filename")
                             (:file "json")
                             (:file "chain")
                             (:file "catalog"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-format/tests '#:run-tests)))
