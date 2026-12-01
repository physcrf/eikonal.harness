;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a single
;;;; source file: `index.ts' carries the failure mapping, the executor, and the
;;;; plugin.  A Common Lisp package has no subpath exports, so everything the
;;;; module publishes is exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the command registry's service name, identity constructor, and
;;;; registration call; the compaction seam's service name, its one manual entry
;;;; point, and the result readers the accounting needs; and the two utilities —
;;;; the abort-signal predicate and the closed-union backstop.

(defpackage #:eikonal.harness.native.command-compact
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.interaction.commands
                #:+commands-service-name+
                #:command-definition-id
                #:command-runtime-register)
  (:import-from #:eikonal.harness.compaction.compaction
                #:+compaction-service-name+
                #:compaction-engine-compact-now
                #:compaction-result-shadowed-seqs
                #:compaction-result-shadowed-token-count
                #:compaction-result-summary-seq
                #:manual-compaction-error
                #:manual-compaction-error-code)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.util.values
                #:assert-never)
  (:export
   ;; the module's own names
   #:+command-compact-name+
   #:+command-compact-inject+
   #:+compact-usage+
   #:+manual-failure-texts+

   ;; the executor and its failure mapping
   #:expected-failure
   #:execute-compact

   ;; the plugin entry point and the plugin symbol
   #:register-command-compact
   #:command-compact-service #:make-command-compact-service
   #:command-compact-service-context #:command-compact-service-runtime
   #:command-compact-service-compaction #:command-compact-service-disposers
   #:command-compact))
