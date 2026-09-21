(defsystem "dsh.spill.spill-policy"
  :description "Common Lisp port of the harness spill notice format"
  :long-description
  "Port of @deepseek-ai/dsh-spill-policy from TypeScript to Common Lisp.

FORMAT-SPILL-NOTICE renders the notice appended to a retained preview once its
overflow has been spilled, and HAS-SPILL-NOTICE recognizes that notice at the end
of persisted text.  The notice is a persisted convention, not a claim about where
the text came from, so the reader is a scanner over the trailing characters
rather than anything authenticated.

Only NOTICE.TS is ported.  The original's INDEX.TS is a cordis plugin that
registers two tool waterfalls, and the tool layer it hooks does not exist in this
port; the reason is recorded in log.md.  The original's type-only imports of
SpillRef and Omitted become real dependencies here, because the notice reads the
locator and the retrieval hint through this port's accessors and formats the
omission through this port's DESCRIBE-OMITTED."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.util.output-retention" "dsh.spill.spill")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "notice"))))
  :in-order-to ((test-op (test-op "dsh.spill.spill-policy/tests"))))

(defsystem "dsh.spill.spill-policy/tests"
  :description "FiveAM test suite for the harness spill notice Common Lisp port"
  :depends-on ("dsh.spill.spill-policy" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "notice"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.spill.spill-policy/tests '#:run-tests)))
