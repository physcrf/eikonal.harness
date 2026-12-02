;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  Everything this module consumes from another seam is imported
;;;; rather than reached through a package prefix — the reading the rest of this
;;;; checkout settled on: this is a consumer of those vocabularies and not an
;;;; extension of them.
;;;;
;;;; The shell seam lends the managed-environment prefix and the service name
;;;; convention, the home-paths utility the harness-home resolution, the agent and
;;;; session vocabularies the calling session whose id becomes `DSH_SESSION_ID',
;;;; and schemastery the configuration schema.

(defpackage #:eikonal.harness.shell.shell-env
  (:use #:cl)
  (:import-from #:eikonal.harness.native.shell
                #:+dsh-env-prefix+)
  (:import-from #:eikonal.harness.util.home-paths
                #:+eikonal.harness.home-env+
                #:resolve-dsh-home)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-id)
  (:export
   ;; the plugin and the service
   #:+shell-env-service-name+
   #:shell-env
   #:shell-env-registry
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
