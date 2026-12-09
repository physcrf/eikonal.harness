(defsystem "eikonal.harness.native.sandbox"
  :description "The process-sandbox seam, owned by the native package"
  :long-description
  "Port of @deepseek-ai/dsh-sandbox from TypeScript to Common Lisp, with the seam
definitions now owned by the native package instead of the retired
`eikonal.harness.sandbox.sandbox' anchor.

The same-world process-confinement seam: the abstract SANDBOX-PROVIDER service that
wraps exact subprocess argv under a host-path file policy, the closed mode
vocabulary, the fail-closed SandboxUnavailableError, plus the three shared helpers
every enforcing consumer imports rather than re-declares — the escalation ladder
and choreography, the writable-root derivation, and the runner-failure and denial
diagnostics.

The components load in the order PACKAGE, ERRORS, INDEX, ESCALATION, ROOTS,
DIAGNOSTICS rather than upstream's declaration order.  INDEX owns the mode
vocabulary the other three name — `SandboxMode' is declared in index.ts upstream —
and the shared spelling helpers (the lowercase mode name and the whitespace set)
that ESCALATION and DIAGNOSTICS both use, so it loads first; ERRORS is the
condition family the rest signal, so it loads before all of them and renders every
mode name at the call site rather than through INDEX's helper.

`dsh-session' is a dependency upstream for its `SessionId' type alone; a session id
is a string here, so nothing is imported from EIKONAL.HARNESS.CORE.SESSION.  See
src/index.lisp for the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.host" "eikonal.harness.native.service" "eikonal.harness.native.llm" "eikonal.harness.util.json" "uiop"
               ;; merged from native/sandbox-policy (RH3.4): the policy is the
               ;; decision half of the same sandbox seam.
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index")
                             (:file "escalation")
                             (:file "roots")
                             (:file "diagnostics")
                             ;; merged from native/sandbox-policy.
                             (:file "sandbox-policy-package")
                             (:file "sandbox-policy-errors")
                             (:file "sandbox-policy-session-mode")
                             (:file "sandbox-policy-index")
                             (:file "sandbox-policy-local-package")
                             (:file "sandbox-policy-local-errors")
                             (:file "sandbox-policy-local-profiles")
                             (:file "sandbox-policy-local-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.sandbox/tests"))))

(defsystem "eikonal.harness.native.sandbox/tests"
  :description "FiveAM test suite for the native process-sandbox seam"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "uiop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "vocabulary")
                             (:file "escalation")
                             (:file "roots")
                             (:file "diagnostics")
                             ;; merged from native/sandbox-policy/tests.
                             (:file "sandbox-policy-package")
                             (:file "sandbox-policy-suite")
                             (:file "sandbox-policy-policy")
                             (:file "sandbox-policy-local-test-package")
                             (:file "sandbox-policy-local-test-suite")
                             (:file "sandbox-policy-local-test-profiles")
                             (:file "sandbox-policy-local-test-local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.sandbox/tests '#:run-tests)))
