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
                #:context-plugin
                #:fiber-await
                #:fiber-state)
  (:import-from #:eikonal.harness.llm.llm
                #:llm-runtime
                #:message-id)
  (:import-from #:eikonal.harness.core.session
                #:session-store)
  (:import-from #:eikonal.harness.session.session-projection
                #:session-projection-registry)
  (:import-from #:eikonal.harness.core.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.core.tool-executor-native
                #:native-tool-executor)
  (:import-from #:eikonal.harness.core.tools
                #:tool-runtime)
  (:import-from #:eikonal.harness.core.agent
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
  (:import-from #:eikonal.harness.core.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-create
                #:agent-loop-service
                #:inbox-claim)
  (:export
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
