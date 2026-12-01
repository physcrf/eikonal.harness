(defsystem "eikonal.harness.native.jobs-local"
  :description "The process-local background-job registry as a native service"
  :long-description
  "P3 migration of jobs/jobs-local.  LOCAL-JOB-REGISTRY is still the in-memory
provider of the `jobs' capability: every record lives in a hash table beside its
insertion order, snapshots are fresh copies, controllers and listeners are filed
into the registering scope so admission and completion delivery are owner-
relative, and disposing an owner or the service cancels live work and awaits
compliant producers.

The provider is a plain native service: it subclasses the native seam's
JOB-REGISTRY (itself a DEFINE-SERVICE class, not a `cordis:service'), so it
inherits the seam's lifecycle protocol and the seam's legacy-protocol bridge while
the compat adapter provides the instance under
EIKONAL.HARNESS.NATIVE.JOBS:+JOBS-SERVICE-NAME+.  The row's configuration is a
constructor argument (`:CONFIGURATION', with `:CONFIG' accepted so the tree's
existing hosted rule needs only the class and package renamed) and
INITIALIZE-INSTANCE runs VALIDATE-CONFIG once, so an unusable admission limit
fails the composition before the service is mounted.  The agent registry an owned
registration is validated against and the host warning sink are constructor
arguments too; no body resolves a service through `cordis:context-get' and no
body reads `cordis:service-config'.  The source's `jobs teardown' effect becomes
DEACTIVATE, which drains the registry and then lets the seam run its disposers.

The components load in the order PACKAGE, ERRORS, CONFIG, RING, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.native.jobs"
               "eikonal.harness.settings.config"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "ring")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.jobs-local/tests"))))

(defsystem "eikonal.harness.native.jobs-local/tests"
  :description "FiveAM suite for the native process-local job registry"
  :depends-on ("eikonal.harness.test-support.jobs-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.jobs-local"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.compat"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "jobs"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.jobs-local/tests '#:run-tests)))
