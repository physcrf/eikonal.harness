;;;; package.lisp --- package definition
;;;;
;;;; This module sits on two seams and names both by name: the live selection
;;;; the agent reads is built by EIKONAL.HARNESS.CORE.AGENT's constructor, and the settings
;;;; section is installed through EIKONAL.HARNESS.SETTINGS.SETTINGS' own entry points.  The
;;;; selection constructor and the settings service are imported rather than
;;;; qualified, because what this file reaches for is a handful of entry points
;;;; rather than the whole of either package.

(defpackage #:eikonal.harness.core.agent-default-model
  (:use #:cl)
  (:import-from #:eikonal.harness.core.agent
                #:make-model-selection)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.settings.settings
                #:defconfig
                #:settings
                #:settings-install-section
                #:settings-replace)
  (:export
   ;; the service name
   #:+default-model-service-name+
   ;; the settings namespace and the two schemas
   #:+settings-ns+
   #:+settings-schema+
   #:+config-schema+
   ;; the service and its two operations
   #:agent-default-model-config
   #:selection-config
   #:selection-config-p
   #:selection-config-provider
   #:selection-config-model
   #:selection-config-reasoning-effort
   #:make-selection-config
   #:agent-default-model-current-selection
   #:agent-default-model-save-selection))
