(defsystem "eikonal.harness.goal.goal"
  :description "Common Lisp port of the harness durable goal service"
  :long-description
  "Port of @deepseek-ai/dsh-goal from TypeScript to Common Lisp.

A goal is a same-session objective whose whole lifecycle is written to the
owning session log as `goal/change' events, so resume and fork restore it.  The
`goal' session projection folds that stream strictly: every change is validated
against the goal the preceding events established, and the first invalid owned
event is retained as a replay failure rather than folded into a plausible
state.  Reads and mutations are compare-and-set on an exact revision, and
automatic continuation is process-local activation, never durable.

Two parts of the upstream package are not ported.  `invariant.ts' is the
durable-goal-stream diagnostic companion, which belongs to `dsh-invariants' and
is recorded as not ported throughout this checkout; `client.ts' declares only
wire shapes.  The components load in the order PACKAGE, ERRORS, FOLD, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "cosmokit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "fold")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.goal.goal/tests"))))

(defsystem "eikonal.harness.goal.goal/tests"
  :description "FiveAM test suite for the durable goal port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.goal.goal"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "cosmokit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "projection")
                             (:file "service")
                             (:file "replay"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.goal.goal/tests '#:run-tests)))
