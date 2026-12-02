(defsystem "eikonal.harness.native.workflow"
  :description "The workflow engine's event and run lifecycle as a native seam"
  :long-description
  "P3 migration of workflow/workflow: the seam's vocabulary and lifecycle — the
`workflow/*' events, a listener whose failure is contained, a run that settles
once with a status and text instead of a rejection, and disposal that stops
further events — plus the identity block, the typed failure every engine shares,
and the abstract engine class an implementation subclasses.

The Cordis abstract service becomes WORKFLOW-ENGINE-BASE, a plain DEFINE-SERVICE
class that is not a `cordis:service'.  Event delivery is an injected EMITTER
capability rather than `ctx.emit', and a contained listener failure reports
through an injected WARN sink, so the native seam names no Cordis symbol at all.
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
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "engine"))))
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
