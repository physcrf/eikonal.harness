(defsystem "eikonal.harness.native.session"
  :description "The event-sourced session log and its store as a native service"
  :long-description
  "Native port of core/session.  An event-sourced session: an append-only log of
typed events, an in-memory store that owns the live ones, and the LLM message
history derived from the log.  Persistence is deliberately absent — it belongs to
a plugin that subscribes to `session/event' and drains on `session/flush'.

The package is the native port's own.  The condition family
(SESSION-ERROR and its subclasses), the event structures and their readers, the
keys (+SESSIONS-SERVICE-NAME+), and the format constants
(+SESSION-FORMAT-VERSION+ and the known event vocabulary) are authored here; no
legacy package is imported and no name is re-exported from one.

The upstream's `defservice' tail becomes SESSION-STORE, a plain DEFINE-SERVICE class
that is not a framework service: the compat adapter provides the instance under the
consumer-visible key, and a framework service would be activated a second time by
that provide.  The store resolves no service through a context lookup — the
context that owns a session, a fork, or a projection registration arrives as an
explicit argument — so its constructor takes only the DEFINE-SERVICE default.
ACTIVATE resets the disposer list, DEACTIVATE runs it reversed, and a projection
registration remains an effect on the caller's own context.

The components load in the order PACKAGE, ERRORS, TYPES, EVENT,
KNOWN-EVENT-TYPES, SEQ-RANGES, REQUEST-HEADER, TOOL-HISTORY, SURFACE, ENVELOPE,
REPAIR, INDEX, PREPARATION, STORE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.session/tests"))))

(defsystem "eikonal.harness.native.session/tests"
  :description "FiveAM test suite for the native event-sourced session service"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.session"

               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.host"
               "fiveam")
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
             (symbol-call '#:eikonal.harness.native.session/tests '#:run-tests)))
