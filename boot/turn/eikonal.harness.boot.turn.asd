(defsystem "eikonal.harness.boot.turn"
  :description "The one-turn embedding surface: preset, agent, turn, transcript"
  :long-description
  "The operations a host in the same image uses to drive one agent turn, split
out of the profile drivers so neither a tree nor a process entry is required to
run a turn.

NORMALIZE-AGENT-PRESET validates the main agent's preset; CREATE-AGENT and
RESUME-AGENT answer an agent, its durable id, and the function that disposes it;
RUN-TURN drives one synchronous turn; TURN-TRANSCRIPT and SESSION-ANSWER read
the settled history back.  BOOT/STANDARD-DRIVER and the embedding caller all use
these same functions, so a surface and the wire cannot disagree about what one
turn means.

A caller needs a booted tree to pass as CTX; this system neither builds one nor
knows which profile built it."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.closed-set"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.threads"
               "eikonal.harness.native.config")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "turn"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.turn/tests"))))

(defsystem "eikonal.harness.boot.turn/tests"
  :description "FiveAM test suite for the shared turn API"
  :depends-on ("eikonal.harness.boot.turn"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.turn/tests '#:run-tests)))
