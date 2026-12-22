(defsystem "eikonal.harness.util.launch-environment"
  :description "Common Lisp port of the harness launch-time environment snapshot"
  :long-description
  "Port of @deepseek-ai/dsh-launch-environment from TypeScript to Common Lisp.

The snapshot records, for every variable, which layer supplied it: the
environment this process inherited, the invoking directory's `.env`, or the
harness home's `.env`.  Consumers resolve through it instead of a flattened
environment, so a value keeps its provenance and the trust order stays
inspectable.  LAUNCH-ENVIRONMENT-OF falls back to the inherited environment as
the sole layer when the launcher filled in nothing.

LOOKUP-KEY is the identity on POSIX; the original folds names to upper case on
Windows, which this port does not target.  The original also augments the
Context interface with an optional `launchEnvironment` slot; Common Lisp has no
such declaration, so the name is carried by +DSH-LAUNCH-ENVIRONMENT-KEY+."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.host")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "launch-environment"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.launch-environment/tests"))))

(defsystem "eikonal.harness.util.launch-environment/tests"
  :description "FiveAM test suite for the launch-environment Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.launch-environment" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "launch-environment"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.launch-environment/tests '#:run-tests)))
