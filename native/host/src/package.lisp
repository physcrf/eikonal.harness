;;;; package.lisp --- the native host runtime
;;;;
;;;; This system is the native replacement for Cordis' context: a host object
;;;; that owns a service registry, a parent/root chain, scoped disposal, an
;;;; event bus, a logger, and a loader that mounts Lisp-data trees.  It depends
;;;; on the native service protocol (objects, constructor injection, lifecycle)
;;;; and on nothing else: no cordis, no cordis-loader, no schema framework.
;;;;
;;;; The vocabulary is deliberately the one native services already call, so
;;;; moving a service from the Cordis adapter to this host is a package change:
;;;
;;;;   context-service  native protocol lookup by name (walks parent scopes)
;;;;   context-get      Cordis-shaped read; a child context signals on absence,
;;;;                    the root answers NIL, :STRICT NIL answers NIL everywhere
;;;;   context-provide  register a value for dependents
;;;;   context-fiber    the disposal boundary of a scope
;;;;   context-effect   run a thunk and own the disposers it returns
;;;;   context-on       register a listener owned by the scope
;;;;   context-emit/parallel/waterfall  the three dispatch modes
;;;;   context-logger   a named facade over the host's log sink
;;;;
;;;; The lifecycle names of the native service protocol (ACTIVATE, DEACTIVATE,
;;;; MIGRATE-STATE, RELOAD-SERVICE) are re-exported rather than redefined: the
;;;; host mounts the same service objects the native protocol defines.

(defpackage #:eikonal.harness.native.host
  (:use #:cl)
  ;; `HOST' is the short spelling the migrated services read; the full name stays
  ;; the canonical package name.  No other loaded package claims it.
  (:nicknames #:host)
  (:import-from #:eikonal.harness.native.service
                ;; service objects and lifecycle
                #:service #:service-p #:service-name #:service-dependencies
                #:service-active-p #:service-owner
                #:define-service
                #:activate #:deactivate #:migrate-state #:reload-service
                ;; refusals the protocol already authors
                #:service-error #:service-error-message
                #:missing-dependency #:missing-dependency-service
                #:missing-dependency-dependency
                #:duplicate-service #:duplicate-service-name
                #:dependency-cycle #:dependency-cycle-services
                #:service-not-active
                #:service-activation-failed #:service-activation-failed-service
                #:service-activation-failed-cause
                ;; recovery restart names the protocol pins
                #:retry-service #:skip-service #:abort-start
                #:unknown-service #:unknown-service-name)
  (:export
   ;; ------------------------------------------------------------------
   ;; the native service protocol this host mounts
   ;; ------------------------------------------------------------------
   #:service #:service-p #:service-name #:service-dependencies
   #:service-active-p #:service-owner
   #:define-service
   #:activate #:deactivate #:migrate-state #:reload-service

   ;; refusals re-exported from the protocol
   #:service-error #:service-error-message
   #:missing-dependency #:missing-dependency-service
   #:missing-dependency-dependency
   #:duplicate-service #:duplicate-service-name
   #:dependency-cycle #:dependency-cycle-services
   #:service-not-active
   #:service-activation-failed #:service-activation-failed-service
   #:service-activation-failed-cause
   ;; the recovery restarts MOUNT-TREE establishes, re-exported so a handler
   ;; spells them once
   #:retry-service #:skip-service #:abort-start
   #:unknown-service #:unknown-service-name

   ;; refusals this host authors itself
   #:host-error #:host-error-message
   #:aggregate-error #:aggregate-error-errors #:aggregate-error-detail
   #:inactive-effect-error
   #:invalid-effect-error #:invalid-effect-error-value
   #:service-entry-error #:service-entry-error-name
   #:entry-mount-failed #:entry-mount-failed-name #:entry-mount-failed-failure
   #:startup-error #:startup-error-entries #:startup-error-cause

   ;; ------------------------------------------------------------------
   ;; contexts and the service registry
   ;; ------------------------------------------------------------------
   #:host-context #:host-context-p #:context-p
   #:make-host-context #:make-context
   #:context-parent #:context-root #:context-children #:context-name
   #:context-fiber #:context-events #:context-filter #:context-logger-service #:context-tree
   #:context-service #:context-get #:context-service-names
   #:context-provide #:context-set
   #:context-extend #:context-scope
   #:context-inject

   ;; ------------------------------------------------------------------
   ;; effects, events, and dispatch
   ;; ------------------------------------------------------------------
   #:context-effect #:context-on #:context-once
   #:*dispatch-context*
   #:effect-p #:effect-live-p #:effect-label #:effect-disposers #:effect-live #:run-effect
   #:context-emit #:context-parallel #:context-serial #:context-bail
   #:context-waterfall
   #:listener-capability #:emitter-capability
   #:event-bus #:event-bus-p #:make-event-bus #:event-key
   #:event-name #:event-listener
   #:events-add-hook #:events-remove-hook #:events-dispatch
   #:events-listeners

   ;; ------------------------------------------------------------------
   ;; lifecycle: mounting services and disposing scopes
   ;; ------------------------------------------------------------------
   #:context-mount-service #:context-mount-services #:context-unmount-service
   #:context-mount-bundle
   #:context-reload
   #:dispose-context
   #:service-ctx #:service-config
   #:host-fiber #:host-fiber-p #:fiber-uid
   #:fiber-state #:fiber-error #:fiber-await #:fiber-dispose
   #:fiber-ctx #:fiber-context #:fiber-parent #:fiber-assert-active
   #:fiber-cleanups #:fiber-mounts

   ;; ------------------------------------------------------------------
   ;; logger
   ;; ------------------------------------------------------------------
   #:logger #:logger-p #:logger-name #:logger-level #:logger-service
   #:logger-context
   #:logger-service #:logger-service-p
   #:make-logger #:make-logger-service
   #:logger-service-messages #:logger-service-sink #:logger-service-threshold
   #:logger-warn #:logger-info #:logger-error #:logger-debug
   #:context-logger #:context-log-error
   #:message #:message-p
   #:message-sn #:message-ts #:message-name #:message-type
   #:message-level #:message-text #:message-args #:message-fiber
   #:+log-error+ #:+log-info+ #:+log-warn+ #:+log-debug+

   ;; ------------------------------------------------------------------
   ;; the loader: mounting a Lisp-data entry tree
   ;; ------------------------------------------------------------------
   #:host-tree #:host-tree-p
   #:tree-host #:tree-rows #:tree-entries #:tree-patches
   #:mount-tree #:mount-host #:dispose-tree
   #:host-entry #:host-entry-p
   #:entry-id #:entry-name #:entry-options #:entry-parent #:entry-group-p
   #:entry-state #:entry-fiber #:entry-scope #:entry-services #:entry-service
   #:entry-children #:entry-inject #:entry-injections #:entry-missing
   #:entry-error #:entry-phase #:entry-enabled-p #:entry-tree
   #:define-hosted-service #:instantiate-hosted-service
   #:host-service #:injected
   #:apply-entry-patches

   ;; ------------------------------------------------------------------
   ;; diagnostics: why an entry is not active
   ;; ------------------------------------------------------------------
   #:inactive-entry #:inactive-entry-p
   #:inactive-entry-entry #:inactive-entry-outcome
   #:startup-outcome #:startup-outcome-p
   #:startup-outcome-kind #:startup-outcome-error
   #:startup-outcome-phase #:startup-outcome-missing
   #:startup-entry-diagnostic #:startup-entry-diagnostic-p
   #:startup-entry-diagnostic-id #:startup-entry-diagnostic-module
   #:startup-entry-diagnostic-required #:startup-entry-diagnostic-fiber-state
   #:startup-entry-diagnostic-outcome
   #:entry-outcome
   #:inactive-entries #:inactive-diagnostic #:activation-diagnostic
   #:startup-diagnostic #:failure-detail
   #:audit-startup-entries #:+required-startup-entry-ids+))
