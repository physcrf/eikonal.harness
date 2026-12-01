(defsystem "eikonal.harness.sandbox.sandbox"
  :description "Common Lisp port of the harness process-sandbox seam"
  :long-description
  "Port of @deepseek-ai/dsh-sandbox from TypeScript to Common Lisp.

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
is a string here, so nothing is imported from EIKONAL.HARNESS.CORE.SESSION.  See src/index.lisp
for the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "eikonal.harness.native.llm" "eikonal.harness.util.values" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index")
                             (:file "escalation")
                             (:file "roots")
                             (:file "diagnostics"))))
  :in-order-to ((test-op (test-op "eikonal.harness.sandbox.sandbox/tests"))))

(defsystem "eikonal.harness.sandbox.sandbox/tests"
  :description "FiveAM test suite for the process-sandbox seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.native.llm"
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
                             (:file "diagnostics"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.sandbox.sandbox/tests '#:run-tests)))
