(defsystem "eikonal.harness.native.command-feedback"
  :description "The /feedback command and Host Remote as native services"
  :long-description
  "Port of feedback/command-feedback.  The log-only `feedback/record'
event, its command-independent producer RECORD-FEEDBACK, the `/feedback' command
definition, and the `sessionFeedback' Host Remote's recording rules are unchanged;
the command registry, the registration context, and the live session store become
constructor arguments, and the plugin tail becomes two native services: the
command service registers the definition and keeps its disposer, while the Host
Remote's store is injected directly.  No body resolves a service through
a context lookup.

The Host Remote's consumer key is defined here rather than imported from the
legacy package, so the source system can be retired without leaving a dependency
on the plugin class this port replaces; the row's `:provide' alist maps the native
class key to that exact symbol.

The components load in the order PACKAGE, INDEX, which is upstream's own: the
package is one module of two source files, and `types.ts' has no runtime content.
The original's `loader-composition.spec.ts' drives the whole cordis Loader over a
written YAML config and an injected module map; that machinery belongs to the
native host's loader, which this checkout tests at its own level, and the same
assembled command plane is exercised here by mounting the native services
in-context."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.commands"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.anonymous-user-id"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.command-feedback/tests"))))

(defsystem "eikonal.harness.native.command-feedback/tests"
  :description "FiveAM test suite for the native session-feedback services"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.commands-testkit"
               "eikonal.harness.native.command-feedback"

               "eikonal.harness.native.service"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.commands"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.command-feedback/tests '#:run-tests)))
