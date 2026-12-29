;;;; registry.lisp --- the registry's own cases
;;;;
;;;; One upstream case is expressed differently here.  Upstream loads a second
;;;; plugin whose `apply' registers a contribution through `inner.shellEnv.register',
;;;; and disposing that plugin's fiber removes the contribution — in cordis an
;;;; `effect' belongs to the fiber running at the moment it was installed.
;;;; This port's native service owns the registration it is asked for: REGISTER
;;;; appends the disposer to the registry's stack, and disposing the mount fiber
;;;; runs DEACTIVATE, which withdraws every contribution still registered.  The
;;;; case is therefore stated the way that ownership is observable: a native
;;;; service mounted through the native host, a contribution registered through
;;;; it, and the bridge fiber's disposal removing the contribution.  Nothing about
;;;; the contract is weakened; only which object owns the registration differs.
;;;;
;;;; The last case keeps the original's point — a mounted registry starts with no
;;;; contributors — expressed as the native mount rather than a plugin load.

(in-package #:eikonal.harness.native.shell-env/tests)

(in-suite shell-env-suite)

(defun always-available-contributor ()
  "A contributor that states one fact unconditionally."
  (contributor "always-available-fact"
               '(("DSH_ALWAYS_AVAILABLE" :description "Always-available test fact."))
               (lambda (execution)
                 (declare (ignore execution))
                 (list (cons "DSH_ALWAYS_AVAILABLE" "yes")))))

(test collects-unconditional-shell-facts-and-the-current-agent-session-id
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (let ((home (resolve-dsh-home "./test-dsh-home")))
      (is (equal (list (cons +eikonal.harness.home-env+ home)
                       (cons +dsh-shell-key+ "1"))
                 (shell-env-registry-collect registry (execution))))
      (is (equal (list (cons +eikonal.harness.home-env+ home)
                       (cons +dsh-session-id-key+ "session-a")
                       (cons +dsh-shell-key+ "1"))
                 (shell-env-registry-collect registry (execution "session-a")))))))

(test resolves-dsh-home-from-the-ambient-override-or-the-user-home-default
  (with-ambient-dsh-home ("./ambient-dsh-home")
    (is (string= (resolve-dsh-home "./ambient-dsh-home")
                 (bash-env-value (shell-env-registry-collect (registry) (execution))
                                 +eikonal.harness.home-env+))))
  (with-ambient-dsh-home (nil)
    (is (string= (default-dsh-home)
                 (bash-env-value (shell-env-registry-collect (registry) (execution))
                                 +eikonal.harness.home-env+)))))

(test validates-the-row-configuration-through-defconfig
  (let ((config (make-shell-env-config '(:dsh-home "./test-dsh-home"))))
    (is (typep config 'shell-env-config))
    (is (string= "./test-dsh-home" (shell-env-config-dsh-home config))))
  (is (null (shell-env-config-dsh-home (make-shell-env-config '()))))
  (is (null (shell-env-config-dsh-home
             (make-shell-env-config '(:dsh-home nil)))))
  (let ((condition (signalled-condition
                    (lambda () (make-shell-env-config '(:dsh-home 42))))))
    (is (typep condition 'config-type-error)))
  (let ((condition (signalled-condition
                    (lambda () (make-shell-env-config '(:unknown 1))))))
    (is (typep condition 'config-unknown-field))))

(test collects-declared-contributor-variables-and-omits-unavailable-values
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (shell-env-registry-register
     registry
     (contributor "optional-session-fact"
                  '(("DSH_SESSION_OPTIONAL"
                     :description "Optional session-scoped test fact."))
                  (lambda (execution)
                    (if (member :agent execution)
                        (list (cons "DSH_SESSION_OPTIONAL"
                                    (eikonal.harness.native.session:session-id
                                     (eikonal.harness.native.agent:agent-session (getf execution :agent)))))
                        '()))))
    (shell-env-registry-register registry (always-available-contributor))

    (is (not (has-key-p (shell-env-registry-collect registry (execution))
                        "DSH_SESSION_OPTIONAL")))
    (is (string= "yes"
                 (bash-env-value (shell-env-registry-collect registry (execution))
                                 "DSH_ALWAYS_AVAILABLE")))
    (is (string= "session-b"
                 (bash-env-value (shell-env-registry-collect registry (execution "session-b"))
                                 "DSH_SESSION_OPTIONAL")))
    (is (equal (list (make-bash-env-variable-info
                      "DSH_ALWAYS_AVAILABLE" "Always-available test fact."
                      "always-available-fact")
                     (make-bash-env-variable-info
                      "DSH_SESSION_OPTIONAL" "Optional session-scoped test fact."
                      "optional-session-fact"))
               (shell-env-registry-list registry)))))

(test rejects-duplicate-variable-ownership-at-registration-time
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (shell-env-registry-register
     registry
     (contributor "first"
                  '(("DSH_SHARED" :description "First owner."))
                  (lambda (execution)
                    (declare (ignore execution))
                    (list (cons "DSH_SHARED" "first")))))
    (let ((condition
            (signalled-condition
             (lambda ()
               (shell-env-registry-register
                registry
                (contributor "second"
                             '(("DSH_SHARED" :description "Second owner."))
                             (lambda (execution)
                               (declare (ignore execution))
                               (list (cons "DSH_SHARED" "second")))))))))
      (is (typep condition 'bash-env-key-conflict-error))
      (is (search "DSH_SHARED" (princ-to-string condition)))
      (is (search "first" (princ-to-string condition)))
      (is (search "second" (princ-to-string condition))))))

(test rejects-duplicate-contributor-names-and-malformed-declarations
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (shell-env-registry-register
     registry
     (contributor "declared"
                  '(("DSH_DECLARED" :description "Declared fact."))
                  (lambda (execution) (declare (ignore execution)) '())))

    (is (signalled-with
         "already registered"
         (lambda ()
           (shell-env-registry-register
            registry
            (contributor "declared"
                         '(("DSH_ANOTHER" :description "Another fact."))
                         (lambda (execution) (declare (ignore execution)) '()))))))
    (is (signalled-with
         "name must be non-empty"
         (lambda ()
           (shell-env-registry-register
            registry
            (contributor " "
                         '(("DSH_BLANK_NAME" :description "Blank owner."))
                         (lambda (execution) (declare (ignore execution)) '()))))))
    (is (signalled-with
         "invalid key"
         (lambda ()
           (shell-env-registry-register
            registry
            (contributor "invalid-key"
                         '(("dsh_invalid" :description "Invalid key."))
                         (lambda (execution) (declare (ignore execution)) '()))))))
    (is (signalled-with
         "reserved key"
         (lambda ()
           (shell-env-registry-register
            registry
            (contributor "reserved-key"
                         '(("DSH_HOME" :description "Reserved key."))
                         (lambda (execution) (declare (ignore execution)) '()))))))
    (is (signalled-with
         "must describe"
         (lambda ()
           (shell-env-registry-register
            registry
            (contributor "blank-description"
                         '(("DSH_BLANK_DESCRIPTION" :description " "))
                         (lambda (execution) (declare (ignore execution)) '()))))))))

(test rejects-undeclared-variables-returned-by-a-contributor
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (shell-env-registry-register
     registry
     (contributor "drifted-provider"
                  '(("DSH_DECLARED" :description "Declared fact."))
                  (lambda (execution)
                    (declare (ignore execution))
                    (list (cons "DSH_UNDECLARED" "bad")))))
    (let ((condition
            (signalled-condition
             (lambda () (shell-env-registry-collect registry (execution))))))
      (is (typep condition 'undeclared-bash-env-key-error))
      (is (search "drifted-provider" (princ-to-string condition)))
      (is (search "DSH_UNDECLARED" (princ-to-string condition))))))

(test rejects-non-string-values-returned-by-a-contributor
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (shell-env-registry-register
     registry
     (contributor "wrong-value-type"
                  '(("DSH_STRING" :description "String fact."))
                  (lambda (execution)
                    (declare (ignore execution))
                    (list (cons "DSH_STRING" 42)))))
    (let ((condition
            (signalled-condition
             (lambda () (shell-env-registry-collect registry (execution))))))
      (is (typep condition 'non-string-bash-env-value-error))
      (is (search "wrong-value-type" (princ-to-string condition)))
      (is (search "non-string" (princ-to-string condition)))
      (is (search "DSH_STRING" (princ-to-string condition))))))

(test removes-a-service-scoped-contributor-when-its-mount-is-disposed
  (multiple-value-bind (registry fiber)
      (mount-native-shell-env (host:make-context)
                              :config (list :dsh-home "./test-dsh-home"))
    (shell-env-registry-register
     registry
     (contributor "temporary"
                  '(("DSH_TEMPORARY" :description "Temporary fact."))
                  (lambda (execution)
                    (declare (ignore execution))
                    (list (cons "DSH_TEMPORARY" "present")))))
    (is (string= "present"
                 (bash-env-value (shell-env-registry-collect registry (execution))
                                 "DSH_TEMPORARY")))
    (host:fiber-dispose fiber)
    (is (not (has-key-p (shell-env-registry-collect registry (execution))
                        "DSH_TEMPORARY")))))

(test returns-an-explicit-contributor-disposer
  (let ((registry (registry (list :dsh-home "./test-dsh-home"))))
    (let ((dispose (shell-env-registry-register
                    registry
                    (contributor "explicit-disposal"
                                 '(("DSH_EXPLICIT_DISPOSAL"
                                    :description "Explicitly disposed fact."))
                                 (lambda (execution)
                                   (declare (ignore execution))
                                   (list (cons "DSH_EXPLICIT_DISPOSAL" "present")))))))
      (is (string= "present"
                   (bash-env-value (shell-env-registry-collect registry (execution))
                                   "DSH_EXPLICIT_DISPOSAL")))
      (funcall dispose)
      (is (not (has-key-p (shell-env-registry-collect registry (execution))
                          "DSH_EXPLICIT_DISPOSAL"))))))

(test the-mounted-service-starts-with-no-contributors
  (multiple-value-bind (registry fiber)
      (mount-native-shell-env (host:make-context))
    (declare (ignore fiber))
    (is (typep registry 'shell-env-service))
    (is (equal '() (shell-env-registry-list registry)))))
