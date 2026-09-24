;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; subpath outlet: the package root carries the service and its drive, and
;;;; `types.ts' carries two declaration-merge tables that a Common Lisp port has
;;;; no runtime counterpart for, so there is no second package to make.
;;;;
;;;; Two names are re-exported rather than defined here.  Every value map this
;;;; module serves is a JSON object keyed by projection key, so a caller needs
;;;; the value this port spells an empty object with and the reader for an object
;;;; whose keys are strings.  DSH.SETTINGS.SETTINGS re-exports the same two for
;;;; the same reason, and reaching through `dsh.util.json::' from a consumer
;;;; would be worse than one more exported name.

(defpackage #:dsh.session.session-projection
  (:use #:cl)
  (:import-from #:dsh.util.values
                #:snapshot-json-value)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-field)
  ;; The session log this registry projects.  Imported rather than used, as
  ;; DSH.CORE.SESSION's own package imports what it reads from its neighbours:
  ;; seven names is not a vocabulary to adopt wholesale.
  (:import-from #:dsh.core.session
                #:event-seq
                #:session-at
                #:session-events
                #:session-header
                #:session-inherited-event-count
                #:session-log-offset
                #:session-next-seq)
  (:export
   ;; the service name
   #:+session-projections-service-name+

   ;; one domain's projection unit
   #:make-projection-definition
   #:projection-definition-p
   #:projection-definition-key
   #:projection-definition-state-schema
   #:projection-definition-init
   #:projection-definition-apply
   #:projection-definition-wire-view-schema
   #:projection-definition-wire-view
   #:projection-definition-state-version

   ;; the registry and its drive
   #:session-projection-registry
   #:session-projection-registry-register
   #:session-projection-registry-on-changed
   #:session-projection-registry-state-of
   #:session-projection-registry-snapshot
   #:session-projection-registry-cached-snapshot
   #:session-projection-registry-checkpoint
   #:session-projection-registry-restore-floor
   #:session-projection-registry-view-checkpoint
   #:session-projection-registry-restore
   #:session-projection-registry-hydrate

   ;; the empty object and the reader for a string-keyed object, re-exported
   #:+empty-object+
   #:json-object-field))
