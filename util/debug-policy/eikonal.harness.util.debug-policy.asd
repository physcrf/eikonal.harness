(defsystem "eikonal.harness.util.debug-policy"
  :description "The dev image's :debug policy: unhandled conditions reach the debugger"
  :long-description
  "P4's dev-image hook.  `DSH_DEBUG` (or `*DEBUG-POLICY*`) decides whether an
unhandled condition invokes the debugger; the default `:auto` reads the
environment and stays inert in production.  INSTALL-DEBUG-POLICY is one call a
boot path makes: it installs the hook and, when the policy is enabled, starts
Slynk if the host has it.  The hook itself delegates to the previous
`*DEBUGGER-HOOK*` when disabled, so a shipped image keeps the exact
`--disable-debugger` or REPL behaviour it had.

The decision function is pure around the policy value, which is what the test
exercises without entering a real debugger session."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.debug-policy/tests"))))

(defsystem "eikonal.harness.util.debug-policy/tests"
  :description "FiveAM test suite for the dev-image debug policy"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.debug-policy" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.debug-policy/tests '#:run-tests)))
