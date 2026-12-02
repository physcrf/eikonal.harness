;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; subpath outlets: `/inbox' and the root, which `index.ts' re-exports from
;;;; `inbox.ts'.  A Common Lisp package has no subpath exports, so everything the
;;;; module publishes is exported from here.
;;;;
;;;; The seven plugin classes the harness mounts and the two service-name
;;;; constants it reads are imported by name rather than used: this module is a
;;;; consumer that names each service once, and `use' would adopt a whole
;;;; vocabulary — the message model, the session log, the loop — for the handful
;;;; of entry points it actually calls.

(defpackage #:eikonal.harness.test-support.agent-loop-testkit
  (:use #:cl)
  (:import-from #:cordis
                #:context-get
                #:context-inject
                #:context-plugin
                #:fiber-await
                #:fiber-state)
  (:import-from #:eikonal.harness.native.llm
                #:llm-runtime
                #:message-id)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-inbox
                #:inbox
                #:inbox-append
                #:inbox-clear
                #:inbox-next-step
                #:inbox-next-turn
                #:inbox-prepend
                #:inbox-remove
                #:inbox-replace
                #:inbox-splice
                #:agent-registry)
  (:import-from #:eikonal.harness.native.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-create
                #:inbox-claim
                #:make-agent-loop-service)
  (:export
   #:mount-native-executor
   ;; errors.lisp --- the refusal the fail-fast Inbox stub signals
   #:agent-loop-testkit-error
   #:agent-loop-testkit-error-code
   #:unsupported-inbox-mutation-error

   ;; inbox.lisp --- the two structural Inbox placeholders
   #:create-inbox-stub
   #:unsupported-inbox

   ;; index.lisp --- the prerequisite mounting and the production harness
   #:mount-agent-loop-test-dependencies
   #:mount-agent-loop-test-harness
   #:agent-loop-test-harness
   #:harness.create
   #:harness.claim))
