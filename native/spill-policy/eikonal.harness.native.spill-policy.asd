(defsystem "eikonal.harness.native.spill-policy"
  :description "Token-budgeted tool results with recoverable spill addresses as a native service"
  :long-description
  "P3 migration of spill/spill-policy.  The notice spelling and scan, the exact
omission forms, and the pure head/tail retention fold are unchanged; the plugin
tail becomes a plain native service whose tool registry, optional spill store, llm
runtime, attachment store, filesystem, listener capabilities, and warning sink are
constructor arguments, whose activate resolves the budget and keeps every disposer,
and whose deactivate runs them in reverse.

The ported source files are NOTICE.LISP and RETENTION.LISP, whose only change is
the package name; INDEX.LISP keeps the post-execute policy and replaces the
DEFPLUGIN-CLASS tail with SPILL-POLICY-SERVICE.  The source system stays in place
until the row is switched; this port registers and provides nothing to the
surrounding tree.

One service resolution is replaced by a documented divergence: the source read
`ctx.spillStore', `ctx.llm', `ctx.attachments', and `ctx.fs' from the root context
per call, while this port takes the instances once as constructor arguments, so a
deployment that mounts no spill store keeps its inline result exactly as before.

The components load in the order PACKAGE, NOTICE, RETENTION, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.output-retention"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.token-meter"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "notice")
                             (:file "retention")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.spill-policy/tests"))))

(defsystem "eikonal.harness.native.spill-policy/tests"
  :description "FiveAM test suite for the native spill policy service"
  :depends-on ("eikonal.harness.native.spill-policy"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.spill"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "notice")
                             (:file "retention")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.spill-policy/tests '#:run-tests)))
