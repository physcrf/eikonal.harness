(defsystem "eikonal.harness.session.session-projection"
  :description "Common Lisp port of the harness session-projection registry"
  :long-description
  "Port of @deepseek-ai/dsh-session-projection from TypeScript to Common Lisp.

The Service Definition and drive role of the session-projection capability seam:
the merge-extensible projection type tables, the state-driven computation unit a
domain contributes, and the `session-projections' registry that drives every
registered unit eagerly over committed session events.  Domain plugins contribute
pure folds and optional client views; the framework owns the subscription, the
per-session watermark cache, and change notification; carriers consume the
snapshot read face and the change feed.

The original is one runtime source file plus a pure-type outlet.  `types.ts'
declares two tables that exist only to be extended by declaration merging, so a
Common Lisp port has nothing to translate; `index.ts' is the whole runtime
surface and maps to one file here.  `invariant.ts' does not exist upstream for
this package either, so there is nothing to record as left behind."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-projection/tests"))))

(defsystem "eikonal.harness.session.session-projection/tests"
  :description "FiveAM test suite for the session-projection registry port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.core.session"
               "cordis"
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-projection/tests '#:run-tests)))
