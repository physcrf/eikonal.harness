(defsystem "eikonal.harness.native.commands"
  :description "The human-command registry as a native service"
  :long-description
  "P3 migration of interaction/commands.  The slash-command parser, the scoped
layer store, the definition and result boundaries, the command/run +
command/done lifecycle pair, and the command-attachment admission are unchanged;
the registration context, the optional attachment store, and the host's warning
sink are constructor arguments, and the plugin tail becomes a native service
whose activate keeps every disposer and whose deactivate runs them in reverse.

The legacy package stays loaded: the native class specializes its four generic
slot accessors and the framework's SERVICE-CTX so a consumer still importing the
legacy operations keeps working while the tree row is swapped, and the shared
service-name constant is imported rather than respelled.  The `commands/change'
notification still dispatches through the host's Cordis event bus, because that
is where consumers register their observers.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "eikonal.harness.native.service"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.attachment.attachment"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.interaction.commands")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.commands/tests"))))

(defsystem "eikonal.harness.native.commands/tests"
  :description "FiveAM suite for the native human-command registry"
  :depends-on ("eikonal.harness.native.commands"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.attachment.attachment"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "commands")
                             (:file "attachments"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.commands/tests '#:run-tests)))
