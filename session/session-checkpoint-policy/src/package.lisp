;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; single source file.
;;;;
;;;; Every name the policy reaches across a seam is imported rather than written
;;;; with a package prefix, because each is the symbol a context matches a
;;;; service by and two packages writing the same spelling intern two different
;;;; symbols: the session store whose flush is the durability checkpoint, the
;;;; persistence seam the policy co-locates with, the tool registry whose
;;;; dispatch it gates, the cancellation predicate an aborted call is detected
;;;; through, and the canonical result a call cancelled before its body dispatch
;;;; answers.
;;;;
;;;; CORDIS stays qualified in index.lisp, as the sibling service packages keep
;;;; it, so the framework's shadowed names never reach this namespace.

(defpackage #:eikonal.harness.session.session-checkpoint-policy
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+
                #:session-store-flush
                #:session-store-get)
  (:import-from #:eikonal.harness.session.session-persistence
                #:+session-persistence-service-name+)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-aborted-before-dispatch-result)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.llm.llm
                #:llm)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:export
   ;; the module's own names
   #:+session-checkpoint-policy-name+
   #:+session-checkpoint-policy-inject+

   ;; the plugin and its installer
   #:apply-session-checkpoint-policy
   #:session-checkpoint-policy)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-parent
                #:execution-signal))
