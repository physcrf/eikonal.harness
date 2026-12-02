;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the plugin, the tool, the catalog
;;;; vocabulary, and the whole condition family are resolved by the names a
;;;; consumer would read.
;;;;
;;;; EIKONAL.HARNESS.CORE.TOOLS is almost a dependency rather than a vocabulary: the cases
;;;; mount the tool registry and execute through it, and its exported names are
;;;; imported one by one rather than adopted.  CORDIS is used, as the sibling
;;;; plugin suites use it, because the fixtures mount plugins and drive the
;;;; agent boundary through it.

(defpackage #:eikonal.harness.native.tool-skill/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.tool-skill)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime
                #:tool-runtime-execute
                #:tool-runtime-get
                #:tool-runtime-register
                #:tool-runtime-schemas)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-registry
                #:agent
                #:agent-dispatch-waterfall
                #:agent-events
                #:agent-inject
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-append
                #:session-create
                #:session-id
                #:+session-format-version+
                #:session-events
                #:session-at
                #:session-seq
                #:session-next-seq
                #:session-surface
                #:surface-manager-nodes
                #:event-type
                #:event-seq
                #:event-data)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-content
                #:message-id
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.native.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.native.skill
                #:+skills-service-name+
                #:skill-registry
                #:make-skill-candidate
                #:make-skill-definition
                #:make-skill-invocation-policy
                #:make-skill-opaque-base
                #:make-skill-directory-base
                #:skill-candidate-locator
                #:skill-summary-description
                #:skill-summary-invocation
                #:skill-summary-path
                #:skill-summary-provider
                #:skill-summary-resource-base
                #:skill-summary-source
                #:skill-summary-when-to-use
                #:skill-provider
                #:skill-provider-control-invalidate
                #:skill-provider-get
                #:skill-provider-list
                #:make-skill-provider-observation
                #:skill-registry-register
                #:skill-registry-register-provider
                #:skill-summary-name)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p)
  (:export #:run-tests))
