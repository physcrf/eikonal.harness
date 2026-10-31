(defsystem "eikonal.harness.boot.plugin-manager"
  :description "Common Lisp port of the profile plugin manager"
  :long-description
  "Port of @deepseek-ai/dsh-plugin-manager from TypeScript to Common Lisp, keeping
the parts that decide things rather than the parts that run a package manager:
what an install spec names, how a failed run failed, how a plugin's enablement is
persisted, and how a relative package argument is anchored.

Not ported, with the reason:

  index.ts's PluginManager
    A remote service extending the typert protocol, listing plugins through the
    host plugin inventory, driving pnpm, reloading through HMR, and cancelling a
    run by request id.  Every one of those is a subsystem this port does not have.

  tools.ts
    The agent-facing management tool, which needs the tools, sandbox-policy and
    user-approval services to register and to escalate.

  build-approval.ts
    Reads and writes pnpm 11's `allowBuilds` decisions in the profile's
    pnpm-workspace.yaml.  There is no pnpm here to have left a decision pending.

  operations.ts's execution half
    runProfilePnpm, runPluginCommand and viewProfilePackage spawn a package
    manager, bound its output, stream it, cancel it, and reconcile bundles when it
    succeeded.  bundleManifest and saveManifest are the manifest read and write the
    boot glue already has.

WRITE-PLUGIN-ENABLED loses one property of its original.  That file is titled
\"Comment-preserving profile plugin enablement edits\" and edits a YAML document so
a person's comments survive; a patch layer here is Lisp data read with `read`, so
rewriting it cannot keep a comment."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.boot.app-boot" "eikonal.harness.util.official-bundles" "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths"
               "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "failure")
                             (:file "install-spec")
                             (:file "install-failure")
                             (:file "registry")
                             (:file "installed")
                             (:file "github-connection")
                             (:file "official-install")
                             (:file "install-registry")
                             (:file "removal")
                             (:file "operations")
                             (:file "commands"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.plugin-manager/tests"))))

(defsystem "eikonal.harness.boot.plugin-manager/tests"
  :description "FiveAM test suite for the plugin manager Common Lisp port"
  :depends-on ("eikonal.harness.boot.plugin-manager" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "install-spec")
                             (:file "registry")
                             (:file "installed")
                             (:file "github-connection")
                             (:file "official-install")
                             (:file "install-registry")
                             (:file "removal")
                             (:file "operations")
                             (:file "commands"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.plugin-manager/tests '#:run-tests)))
