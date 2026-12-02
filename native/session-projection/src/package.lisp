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
;;;; whose keys are strings.  EIKONAL.HARNESS.SETTINGS.SETTINGS re-exports the same two for
;;;; the same reason, and reaching through `eikonal.harness.util.json::' from a consumer
;;;; would be worse than one more exported name.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  CORDIS is imported for
;;;; CONTEXT-EFFECT alone: a registration belongs to the fiber of the context the
;;;; caller hands REGISTER, and that is the one Cordis facility this seam still
;;;; needs.  No service is ever resolved through `cordis:context-get'.

(defpackage #:eikonal.harness.native.session-projection
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:cordis
                #:context-effect)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  ;; The session log this registry projects.  Imported rather than used, as
  ;; EIKONAL.HARNESS.CORE.SESSION's own package imports what it reads from its neighbours:
  ;; seven names is not a vocabulary to adopt wholesale.
  (:import-from #:eikonal.harness.native.session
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

   ;; the native service, its host capability, and its disposers
   #:session-projection-registry
   #:make-session-projection-registry
   #:session-projection-registry-on
   #:session-projection-registry-disposers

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

   ;; one registration's retained reader
   #:projection-handle
   #:projection-handle-p
   #:projection-handle-definition
   #:projection-handle-released-p
   #:projection-handle-state-of
   #:projection-handle-dispose

   ;; the registry and its drive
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
   #:json-object-field

   ;; the refusals the registry authors itself
   #:session-projection-error
   #:session-projection-error-code
   #:projection-key-shape-error
   #:projection-key-shape-error-key
   #:projection-state-version-shape-error
   #:projection-state-version-shape-error-key
   #:projection-state-version-shape-error-state-version
   #:projection-view-pairing-error
   #:projection-view-pairing-error-key
   #:projection-key-version-conflict-error
   #:projection-key-version-conflict-error-key
   #:projection-key-version-conflict-error-existing-state-version
   #:projection-key-version-conflict-error-state-version
   #:projection-state-not-json-error
   #:projection-state-not-json-error-key
   #:projection-restore-row-unusable-error
   #:projection-restore-row-unusable-error-key
   #:projection-restore-row-unusable-error-base-seq
   #:projection-restore-gap-error
   #:projection-restore-gap-error-key
   #:projection-restore-gap-error-seq
   #:projection-advance-gap-error
   #:projection-advance-gap-error-key
   #:projection-advance-gap-error-seq))
