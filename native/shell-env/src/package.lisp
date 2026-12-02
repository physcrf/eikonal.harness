;;;; package.lisp --- the native shell environment registry
;;;;
;;;; Port of EIKONAL.HARNESS.SHELL.SHELL-ENV.  The package is the native port's
;;;; own, and the native service protocol is USEd because this module defines one
;;;; service whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; Every name the registry owns is authored here: the service key a consumer
;;;; resolves under, the registry's slot accessors, the contributor vocabulary,
;;;; the configuration schema, and the condition family.  The retired
;;;; EIKONAL.HARNESS.SHELL.SHELL-ENV package is no longer a dependency, so there is
;;;; one spelling of the key, the condition family, and the accessors.
;;;;
;;;; The shell seam lends the managed-environment prefix, the home-paths utility
;;;; the harness-home resolution, the agent and session vocabularies the calling
;;;; session whose id becomes `DSH_SESSION_ID', and the native config system the configuration
;;;; schema.  Every one of those is imported rather than used, the reading the
;;;; rest of this checkout settled on: this is a consumer of those vocabularies,
;;;; not an extension of them.

(defpackage #:eikonal.harness.native.shell-env
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-object
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.shell
                #:+dsh-env-prefix+)
  (:import-from #:eikonal.harness.util.home-paths
                #:+eikonal.harness.home-env+
                #:resolve-dsh-home)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-header
                #:session-header-id)
  (:export
   ;; the native service and its constructor arguments
   #:+shell-env-service-name+
   #:shell-env-service
   #:make-shell-env-service
   #:shell-env-service-configuration
   #:shell-env-service-contributors
   #:shell-env-service-key-owners
   #:shell-env-service-dsh-home
   #:shell-env-service-disposers
   #:shell-env-registry-register
   #:shell-env-registry-collect
   #:shell-env-registry-list

   ;; the configuration
   #:+config-schema+
   #:validate-config

   ;; the contributor vocabulary
   #:+dsh-shell-key+
   #:+dsh-session-id-key+
   #:+reserved-bash-env-keys+
   #:bash-env-contributor-name
   #:bash-env-contributor-variables
   #:bash-env-contributor-resolve
   #:bash-env-variable-description
   #:valid-bash-env-key-p
   #:make-bash-env-variable-info
   #:bash-env-variable-info-contributor
   #:bash-env-variable-info-key
   #:bash-env-variable-info-description
   #:bash-env-value

   ;; failures
   #:shell-env-error
   #:shell-env-error-code
   #:empty-contributor-name-error
   #:duplicate-contributor-error
   #:duplicate-contributor-error-name
   #:invalid-bash-env-key-error
   #:invalid-bash-env-key-error-contributor
   #:invalid-bash-env-key-error-key
   #:reserved-bash-env-key-error
   #:reserved-bash-env-key-error-contributor
   #:reserved-bash-env-key-error-key
   #:blank-variable-description-error
   #:blank-variable-description-error-contributor
   #:blank-variable-description-error-key
   #:bash-env-key-conflict-error
   #:bash-env-key-conflict-error-key
   #:bash-env-key-conflict-error-owner
   #:bash-env-key-conflict-error-contributor
   #:undeclared-bash-env-key-error
   #:undeclared-bash-env-key-error-contributor
   #:undeclared-bash-env-key-error-key
   #:non-string-bash-env-value-error
   #:non-string-bash-env-value-error-contributor
   #:non-string-bash-env-value-error-key))
