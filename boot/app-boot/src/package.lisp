;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port.

(defpackage #:dsh.boot.app-boot
  (:use #:cl)
  (:export
   ;; conditions and startup diagnostics
   #:boot-error #:boot-error-cause #:boot-error-message
   #:startup-error #:startup-error-entries #:startup-error-startup
   #:startup-entry-diagnostic
   #:startup-entry-diagnostic-id #:startup-entry-diagnostic-module
   #:startup-entry-diagnostic-required #:startup-entry-diagnostic-fiber-state
   #:startup-entry-diagnostic-outcome
   #:startup-outcome #:startup-outcome-kind #:startup-outcome-error
   #:startup-outcome-phase #:startup-outcome-missing
   #:inactive-entry #:inactive-entry-entry #:inactive-entry-outcome
   #:format-activation-error #:inactive-entries #:audit-startup-entries
   #:inactive-diagnostic #:activation-diagnostic #:failure-detail
   ;; reading configuration data
   #:read-data-file #:read-data-text
   ;; the environment layers
   #:parse-env #:load-env #:load-layered-env #:is-bootstrap-only
   #:+bootstrap-names+ #:+bootstrap-prefixes+ #:+home-layer-proxy-names+
   ;; the configuration path
   #:resolve-config-path
   ;; patch layers
   #:load-optional-patches #:load-overlay-patches
   #:parse-patch-list #:anchor-inserted-plugin-names
   #:reconcile-profile-patches
   ;; the configuration dump
   #:config-dump-layer #:make-config-dump-layer
   #:config-dump-layer-label #:config-dump-layer-patches
   #:render-config-dump
   ;; booting
   #:mount-root-include #:boot
   #:+required-startup-entry-ids+))
