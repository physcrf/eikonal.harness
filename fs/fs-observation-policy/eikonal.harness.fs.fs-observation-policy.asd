(defsystem "eikonal.harness.fs.fs-observation-policy"
  :description "Common Lisp port of the harness filesystem observation policy"
  :long-description
  "Port of @deepseek-ai/dsh-fs-observation-policy from TypeScript to Common Lisp.

Event-only filesystem observation policy; it registers no service.  A weak
owner/target map records every authoritative presence or absence observation,
single-slot intent listeners derive guards from that state, and the provider
performs the atomic freshness or no-clobber check.  Without this plugin, tools
retain the bare provider's unconditional mutation behavior.

The observed-state owner is derived from an opaque event actor.  The original
narrows that actor structurally; here it is a generic function whose default
method reads the port's structural view of a tool execution — see
FS-OBSERVATION-OWNER.  The weak map is an SBCL hash table with `:weakness :key`,
and the single decision slot is a listener that simply does not call the
waterfall's continuation, which is how first-wins is spelled without promises."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis" "eikonal.harness.fs.fs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.fs.fs-observation-policy/tests"))))

(defsystem "eikonal.harness.fs.fs-observation-policy/tests"
  :description "FiveAM test suite for the filesystem observation policy port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.fs.fs-observation-policy" "eikonal.harness.fs.fs" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "policy"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.fs-observation-policy/tests '#:run-tests)))
