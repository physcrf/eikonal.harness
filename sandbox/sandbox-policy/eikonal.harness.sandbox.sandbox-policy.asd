(defsystem "eikonal.harness.sandbox.sandbox-policy"
  :description "Common Lisp port of the harness sandbox policy home"
  :long-description
  "Port of @deepseek-ai/dsh-sandbox-policy from TypeScript to Common Lisp.

The single owner of the deployment's sandbox fallbacks plus per-session
resolution: the file-effect mode, the `workspace-write' root, and the override kit
(the `sandbox/mode' event, its fold, and its write path).  Before each agent
request the owner also contributes the resolved policy to the cache-safe
runtime-context snapshot.

`invariant.ts' is not ported: it belongs to `dsh-invariants', which this port
records as not ported, so there is nothing for it to declare.  See src/index.lisp
for the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.json"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "session-mode")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.sandbox.sandbox-policy/tests"))))

(defsystem "eikonal.harness.sandbox.sandbox-policy/tests"
  :description "FiveAM test suite for the sandbox policy port"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "cordis"
               "uiop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "policy"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.sandbox.sandbox-policy/tests '#:run-tests)))
