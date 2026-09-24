;;;; package.lisp --- package definition
;;;;
;;;; This module sits on two seams and names both by name: the live selection
;;;; the agent reads is built by DSH.CORE.AGENT's constructor, and the settings
;;;; section is installed through DSH.SETTINGS.SETTINGS' own entry points.  The
;;;; selection constructor and the settings service are imported rather than
;;;; qualified, because what this file reaches for is a handful of entry points
;;;; rather than the whole of either package.

(defpackage #:dsh.core.agent-default-model
  (:use #:cl)
  (:import-from #:dsh.core.agent
                #:make-model-selection)
  (:import-from #:dsh.settings.settings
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
   #:agent-default-model-current-selection
   #:agent-default-model-save-selection))