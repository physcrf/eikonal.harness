(defsystem "eikonal.harness.boot.app-boot"
  :description "Common Lisp port of the harness boot glue"
  :long-description
  "Port of @deepseek-ai/dsh-app-boot from TypeScript to Common Lisp.

This is the glue between a host's command line and the Cordis Loader: read the
gitignored `.env` layers, resolve the configuration path, apply the optional user
patch layers, mount the root include, and audit the settled tree so a required
plugin that failed to activate fails the boot.

Five parts of the original have no counterpart here:

  profile-resolution/ (1178 lines)
    Resolves Node ESM and CJS module specifiers, projects a symlink tree, and
    bootstraps a Worker.  This port resolves a plugin name against the plugin
    table, so there is no module graph to resolve and no package manager to drive.

  profile.ts's module fallback and profile-plugins.ts's dependency inventory
    Materialize a node_modules tree of symlinks or ESM proxies, and list what a
    package manager installed.  Both read the module graph this port does not
    have.  The profile's own discovery, initialization, layer composition,
    recovery and launch context are ported.

  installFailLoud and its checkpoint bookkeeping
    Turns a late unhandled rejection into one labelled diagnostic and exit(1),
    awaiting a terminal release first.  Node's process-level rejection checkpoint
    has no counterpart: a Common Lisp boot is synchronous, and an error in a
    plugin body is recorded on the fiber that raised it, which is what
    AUDIT-STARTUP-ENTRIES already reads.

  StartupError's non-enumerable entries and startup fields
    A CLOS condition has no enumerability, so the two fields are ordinary readers.

  addHarnessSourceSection and HARNESS_SOURCE_SECTION
    Adds a global prompt section naming the harness checkout.  It augments the
    `systemPrompt` service, which this port does not have, so the original's own
    no-op branch is the only one reachable.

BOOT takes no `bareModuleBaseUrl`: the original uses it as the base for bare
package names an installed host owns, and a port loader has no module pipeline to
resolve a bare name against.  A profile manifest is Lisp data rather than
`package.json`, for the same reason the boot configuration is: the port reads
data, never JSON, and never `load`."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "cordis-loader" "cordis-include" "cosmokit" "schemastery"
               "eikonal.harness.util.home-paths" "eikonal.harness.util.launch-environment" "eikonal.harness.util.json"
               ;; The profile tables and the on-demand catalog moved here.
               "eikonal.harness.util.official-bundles")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "data")
                             (:file "env")
                             (:file "config")
                             (:file "audit")
                             (:file "patches")
                             (:file "compatibility-preflight")
                             (:file "profile-compatibility")
                             (:file "config-schema")
                             (:file "dump")
                             (:file "profile")
                             (:file "profile-plugins")
                             (:file "profile-context")
                             (:file "profile-sanitize")
                             (:file "boot"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.app-boot/tests"))))

(defsystem "eikonal.harness.boot.app-boot/tests"
  :description "FiveAM test suite for the app-boot Common Lisp port"
  :depends-on ("schemastery" "eikonal.harness.boot.app-boot" "fiveam" "eikonal.harness.util.json")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "env")
                             (:file "config")
                             (:file "config-schema")
                             (:file "patches")
                             (:file "compatibility-preflight")
                             (:file "profile-compatibility")
                             (:file "dump")
                             (:file "profile")
                             (:file "profile-context")
                             (:file "profile-sanitize")
                             (:file "audit")
                             (:file "dump-layers")
                             (:file "schema-vocabulary")
                             (:file "boot"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.app-boot/tests '#:run-tests)))
