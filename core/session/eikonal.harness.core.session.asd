(defsystem "eikonal.harness.core.session"
  :description "Common Lisp port of the harness event-sourced session log"
  :long-description
  "Port of @deepseek-ai/dsh-session from TypeScript to Common Lisp.

An event-sourced session: an append-only log of typed events, an in-memory
store that owns the live ones, and the LLM message history derived from the log.
Persistence is deliberately absent — it belongs to a plugin that subscribes to
`session/event` and drains on `session/flush`.

The original is eight source files.  Seven map one to one; the eighth,
`index.ts`, is split in two, because it holds both the session object and the
store that owns it and 1317 lines is more than one Common Lisp file should
carry.  `invariant.ts` is not ported, for the reason section six of `log.md`
records.

Three JavaScript mechanisms have no counterpart and each is replaced rather than
imitated.  A `WeakMap` keyed by the session object becomes an `EQ` hash table
with an explicit delete.  `Object.freeze`/`deepFreeze` becomes the identity
function `EIKONAL.HARNESS.UTIL.VALUES:DEEP-FREEZE`, which states the contract and cannot
enforce it.  The generator effect that `create()` uses to roll a throwing
`session/created` listener back is written out by hand, because a Common Lisp
`FIBER-EFFECT` only drains disposers a normally-returning body produced."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "cosmokit"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.native.llm"
               "eikonal.harness.core.scope")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "event")
                             (:file "known-event-types")
                             (:file "seq-ranges")
                             (:file "request-header")
                             (:file "tool-history")
                             (:file "surface")
                             (:file "envelope")
                             (:file "repair")
                             (:file "index")
                             (:file "preparation")
                             (:file "store"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.session/tests"))))

(defsystem "eikonal.harness.core.session/tests"
  :description "FiveAM test suite for the event-sourced session port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.core.session" "cordis" "eikonal.harness.core.scope" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "seq-ranges")
                             (:file "request-header")
                             (:file "tool-history")
                             (:file "surface")
                             (:file "repair")
                             (:file "types")
                             (:file "event")
                             (:file "session")
                             (:file "store")
                             (:file "fork")
                             (:file "scoped")
                             (:file "projections")
                             (:file "envelopes"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.session/tests '#:run-tests)))
