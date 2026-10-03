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

(defpackage #:dsh.session.session-checkpoint-policy
  (:use #:cl)
  (:import-from #:dsh.core.session
                #:+sessions-service-name+
                #:session-store-flush
                #:session-store-get)
  (:import-from #:dsh.session.session-persistence
                #:+session-persistence-service-name+)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:tool-aborted-before-dispatch-result)
  (:import-from #:dsh.core.agent
                #:agent-session)
  (:import-from #:dsh.llm.llm
                #:llm)
  (:import-from #:dsh.util.timeout
                #:abort-signal-aborted-p)
  (:export
   ;; the module's own names
   #:+session-checkpoint-policy-name+
   #:+session-checkpoint-policy-inject+

   ;; the plugin and its installer
   #:apply-session-checkpoint-policy
   #:session-checkpoint-policy))
