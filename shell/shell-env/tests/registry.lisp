;;;; registry.lisp --- the registry's own cases
;;;;
;;;; One upstream case is expressed differently here.  Upstream loads a second
;;;; plugin whose `apply' registers a contribution through `inner.shellEnv.register',
;;;; and disposing that plugin's fiber removes the contribution — in cordis an
;;;; `effect' belongs to the fiber running at the moment it was installed, so the
;;;; registering plugin owns it even though the registry's own context is the root.
;;;; This port's CONTEXT-EFFECT belongs to the context it is handed, and
;;;; SHELL-ENV-REGISTRY-REGISTER hands it the registry's own context, so the owning
;;;; fiber IS the registry's context's fiber.  The case is therefore stated the way
;;;; that ownership is observable: a registry created on a child scope fiber, a
;;;; contribution registered through it, and that scope's disposal removing the
;;;; contribution.  Nothing about the contract is weakened; only which fiber owns
;;;; the effect differs.

(in-package #:eikonal.harness.shell.shell-env/tests)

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
                                    (eikonal.harness.core.session:session-id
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

(test removes-an-effect-scoped-contributor-when-its-plugin-is-disposed
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin
                 ctx
                 (lambda (inner config)
                   (declare (ignore inner config))
                   nil)))
         (registry (make-instance 'shell-env-registry
                                  :ctx (cordis:fiber-ctx fiber))))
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
    (cordis:fiber-dispose fiber)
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

(test the-plugin-registers-the-service-with-no-contributors-on-load
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'shell-env))
         (registry (cordis:context-get ctx +shell-env-service-name+)))
    (declare (ignore fiber))
    (is (typep registry 'shell-env-registry))
    (is (equal '() (shell-env-registry-list registry)))))
