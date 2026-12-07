(defsystem "eikonal.harness.native.skill-filesystem"
  :description "The local filesystem skill provider as a native service"
  :long-description
  "Port of skill/skill-filesystem.  The provider's root precedence,
frontmatter subset, host and filesystem reads, symbolic-link handling, and
first-party `fs/observed' invalidation are unchanged; the skill registry, the
optional filesystem, the listener capability, and the warning sink are
constructor arguments instead of context lookups, and the plugin tail becomes a
native service whose activate keeps every disposer and whose deactivate withdraws
them in reverse.

The components load in the order PACKAGE, ERRORS, YAML, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "sb-posix"
               "eikonal.harness.native.service"
               "eikonal.harness.native.skill"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.workspace-path")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "yaml")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.skill-filesystem/tests"))))

(defsystem "eikonal.harness.native.skill-filesystem/tests"
  :description "FiveAM test suite for the native local filesystem skill provider"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.skill-filesystem"

               "eikonal.harness.native.skill"
               "eikonal.harness.test-support.skill-testkit"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "yaml")
                             (:file "discovery"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.skill-filesystem/tests '#:run-tests)))
