(defsystem "eikonal.harness.spill.spill-policy"
  :description "Common Lisp port of the harness spill notice format"
  :long-description
  "Port of @deepseek-ai/dsh-spill-policy from TypeScript to Common Lisp.

FORMAT-SPILL-NOTICE renders the notice appended to a retained preview once its
overflow has been spilled, and HAS-SPILL-NOTICE recognizes that notice at the end
of persisted text.  The notice is a persisted convention, not a claim about where
the text came from, so the reader is a scanner over the trailing characters
rather than anything authenticated.

NOTICE.TS and RETENTION.TS are ported.  RETENTION is the pure head/tail budget
fold: text may be cut to fit, an image is never cut, and the omitted quantities
are exact UTF-8 bytes and whole images.  The original's INDEX.TS is the cordis
plugin that registers the tool waterfall; its spill notice path and pricing are
still unported and recorded in log.md.  The original's type-only imports of
SpillRef and Omitted become real dependencies here, because the notice reads the
locator and the retrieval hint through this port's accessors and formats the
omission through this port's DESCRIBE-OMITTED."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.output-retention"
               "eikonal.harness.spill.spill"
               "eikonal.harness.llm.llm"
               "eikonal.harness.llm.token-meter"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "cordis"
               "schemastery")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "notice")
                             (:file "retention")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.spill.spill-policy/tests"))))

(defsystem "eikonal.harness.spill.spill-policy/tests"
  :description "FiveAM test suite for the harness spill notice Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.spill.spill-policy" "eikonal.harness.core.session" "eikonal.harness.core.agent" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "notice")
                             (:file "retention")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.spill.spill-policy/tests '#:run-tests)))
