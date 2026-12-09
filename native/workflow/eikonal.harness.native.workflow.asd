(defsystem "eikonal.harness.native.workflow"
  :description "The workflow engine's event and run lifecycle as a native seam"
  :long-description
  "Port of workflow/workflow. the seam's vocabulary and lifecycle — the
`workflow/*' events, a listener whose failure is contained, a run that settles
once with a status and text instead of a rejection, and disposal that stops
further events — plus the identity block, the typed failure every engine shares,
and the abstract engine class an implementation subclasses.

The upstream abstract service becomes WORKFLOW-ENGINE-BASE, a plain DEFINE-SERVICE
class that is not a framework service.  Event delivery is an injected EMITTER
capability rather than `ctx.emit', and a contained listener failure reports
through an injected WARN sink, so the native seam uses no container symbol at all.
The service key +WORKFLOW-ENGINE-SERVICE-NAME+ is authored here, and the class
keeps the disposer list ACTIVATE resets and DEACTIVATE runs in reverse.

The engine implementation lives in NATIVE/WORKFLOW-PTC (the plan interpreter) and
the model-facing surface in NATIVE/TOOL-WORKFLOW.

The components load in the order PACKAGE, TYPES, ENGINE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               ;; merged from native/workflow-ptc (RH3.4): the PTC execution
               ;; engine is the workflow's execution form.
               "eikonal.harness.native.config"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.subagent"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.closed-set")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "engine")
                             ;; merged from native/workflow-ptc: its package
                             ;; imports from this system's package.
                             (:file "ptc-package")
                             (:file "ptc-runtime")
                             (:file "ptc-combinators")
                             (:file "ptc-plan")
                             (:file "ptc-engine"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.workflow/tests"))))

(defsystem "eikonal.harness.native.workflow/tests"
  :description "FiveAM test suite for the native workflow engine lifecycle"
  :depends-on ("eikonal.harness.native.workflow"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.workflow/tests '#:run-tests)))

(defsystem "eikonal.harness.native.workflow/ptc.tests"
  :description "FiveAM suite for the PTC workflow engine merged into workflow"
  :depends-on ("eikonal.harness.native.workflow"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.config"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.subagent"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "ptc-package")
                             (:file "ptc-suite")
                             (:file "ptc-combinators")
                             (:file "ptc-engine"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.workflow-ptc/tests '#:run-tests)))
