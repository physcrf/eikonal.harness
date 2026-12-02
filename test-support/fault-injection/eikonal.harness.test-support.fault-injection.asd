(defsystem "eikonal.harness.test-support.fault-injection"
  :description "Shared fixture and doubles for the P4 fault-injection suite"
  :long-description
  "One FAULT-INJECTION record arms the four faults docs/native-roadmap.md's P4
names — provider 500, JSONL corruption, PTY disconnect, and disk-full — and every
double behind it speaks the production protocol: an LLM adapter, the JSONL
storage protocol, and a subprocess terminal handle.  A behavioral test therefore
drives the real service boundary (the LLM service, the JSONL append path, the
host loader) and asserts either a recovery (a restart was taken) or an explicit
typed degradation, never a silent NIL.

The fixture is shared: native.llm, native.session-persistence-jsonl, and
native.host are the boundaries P4 converts first, and their suites can arm the
same record instead of inventing another stub."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.terminal-bash")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.test-support.fault-injection/tests"))))

(defsystem "eikonal.harness.test-support.fault-injection/tests"
  :description "The first four P4 behavioral fault-injection cases"
  :long-description
  "One case per converted offender:

    provider 500   the LLM service reports a typed failure, and both the fallback
                   and the retry restart are available to a handler
    JSONL corruption
                   a corrupt artifact is refused as corruption (header) or
                   repaired as an explicit degradation (committed row), never a
                   silent NIL
    disk-full      the JSONL append path classifies ENOSPC as a disk-full
                   condition and RETRY-APPEND lets the same batch land
    PTY disconnect the host loader reports a typed activation failure, and
                   RETRY-SERVICE recovers once the terminal reconnects

Docs: docs/condition-protocol.md, docs/native-roadmap.md (P4)."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.test-support.fault-injection"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.terminal-bash"
               "eikonal.harness.test-support.llm-testkit"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "offenders"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.test-support.fault-injection/tests
                          '#:run-tests)))
