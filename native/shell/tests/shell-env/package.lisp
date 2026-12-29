;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The fixture mounts the native shell-env service through the native host
;;;; with `:provide nil', because the service publishes nothing back to the tree:
;;;; its registrations are contributor disposers it owns, and the tree row maps
;;;; the instance onto +SHELL-ENV-SERVICE-NAME+ through the adapter's `:provide'
;;;; alist.  The service takes no other service as a constructor argument, so
;;;; there is no dependency for HOST-SERVICE to resolve; the import documents the
;;;; read a fixture would use if one appears.
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.shell-env/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.shell-env
                #:+shell-env-service-name+
                #:shell-env-service
                #:make-shell-env-service
                #:shell-env-registry-register
                #:shell-env-registry-collect
                #:shell-env-registry-list
                #:+dsh-shell-key+
                #:+dsh-session-id-key+
                #:+reserved-bash-env-keys+
                #:shell-env-config
                #:make-shell-env-config
                #:shell-env-config-dsh-home
                #:bash-env-value
                #:valid-bash-env-key-p
                #:make-bash-env-variable-info
                #:bash-env-variable-info-contributor
                #:bash-env-variable-info-description
                #:bash-env-variable-info-key
                #:shell-env-error
                #:shell-env-error-code
                #:empty-contributor-name-error
                #:duplicate-contributor-error
                #:invalid-bash-env-key-error
                #:reserved-bash-env-key-error
                #:blank-variable-description-error
                #:bash-env-key-conflict-error
                #:undeclared-bash-env-key-error
                #:non-string-bash-env-value-error)
  (:import-from #:eikonal.harness.native.config
                #:config-type-error
                #:config-unknown-field)
  (:import-from #:eikonal.harness.native.host
                #:host-service)
  (:import-from #:eikonal.harness.util.home-paths
                #:+eikonal.harness.home-env+
                #:resolve-dsh-home
                #:default-dsh-home)
  (:import-from #:eikonal.harness.native.agent
                #:agent)
  (:import-from #:eikonal.harness.native.session
                #:session-create)
  (:export #:run-tests))
