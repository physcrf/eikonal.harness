;;;; package.lisp --- package definition for the test suite

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.shell.shell-env/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.shell.shell-env
                #:+shell-env-service-name+
                #:shell-env
                #:shell-env-registry
                #:shell-env-registry-register
                #:shell-env-registry-collect
                #:shell-env-registry-list
                #:+dsh-shell-key+
                #:+dsh-session-id-key+
                #:+reserved-bash-env-keys+
                #:+config-schema+
                #:validate-config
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
  (:import-from #:eikonal.harness.util.home-paths
                #:+eikonal.harness.home-env+
                #:resolve-dsh-home
                #:default-dsh-home)
  (:import-from #:eikonal.harness.native.agent
                #:agent)
  (:import-from #:eikonal.harness.core.session
                #:session-create)
  (:export #:run-tests))
