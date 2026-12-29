(defsystem "eikonal.harness.api"
  :description "The single embedding API for hosts (RH1.2 + HN1.1)"
  :long-description
  "The narrow surface an in-image host (the editor's chat panel, a notebook cell)
uses instead of reaching into native.* systems. It exports the original ten
entries:
open-session, run-turn, register-tool, on-event, set-approval-policy,
flush-session-store, define-context-provider, context-sections, context-prompt
and define-tool, plus HN1.1's resolve-config, configuration-option, boot-tree,
dispose-tree, resume-agent, turn-transcript and default-recovery-policy. The package imports
only the define-tool macro for callers to expand; the implementations call their
native owners by fully qualified name. Value accessors, service-name constants,
error classes and driver/service operations live in
eikonal.harness.api.values. The old approve/checkpoint aliases were removed
after eikonal migrated."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.boot.turn"
               "eikonal.harness.boot.minimal"
               "eikonal.harness.boot.standard-driver"
               "eikonal.harness.api.values"
               "eikonal.harness.native.config"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.user-approval")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "context-package")
                             (:file "context-index")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.api/tests"))))

(defsystem "eikonal.harness.api/tests"
  :description "FiveAM tests for the embedding API surface"
  :depends-on ("eikonal.harness.api"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "context-package")
                             (:file "context-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.api/tests '#:run-tests)))
