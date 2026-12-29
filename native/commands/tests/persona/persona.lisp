;;;; persona.lisp --- the persona row, its scoped shadowing, and its policies
;;;;
;;;; Port of tests/persona.spec.ts.  The original is one `describe' block of ten
;;;; cases, one of them parameterized over two environments; the eleven cases are
;;;; here, in the same order.

(in-package #:eikonal.harness.native.persona/tests)

(in-suite persona-suite)

(test shadows-and-interpolates-the-environment-per-scope-restoring-both-defaults-on-disposal
  (multiple-value-bind (ctx registry)
      (mount (list :persona-prefix "Deployment." :persona-suffix "Global workspace."))
    (declare (ignore registry))
    (add-variable ctx "cwd" (lambda (context) (declare (ignore context)) "/local"))
    (add-section ctx (list :name "guidance" :order 100 :text "Use tools."))
    (let* ((key (list :agent "environment"))
           (scope (mint-scope ctx key))
           (fiber (mount-persona (scope-ctx scope)
                               (list :prefix "Preset." :suffix "Workspace {{cwd}}."))))
      (is (string= "Workspace {{cwd}}."
                   (section-text (assembled ctx (list :scope key))
                                 +persona-suffix-section+)))
      (is (string=
           (format nil "You are an AI agent powered by DeepSeek Harness.~%~%Preset.~%~%Use tools.~%~%Workspace /local.")
           (render-prompt (assembled ctx (list :scope key)))))
      (is (search "Global workspace." (render-prompt (assembled ctx))))
      (fiber-dispose fiber)
      (let ((restored (render-prompt (assembled ctx (list :scope key)))))
        (is (search "Deployment." restored))
        (is (search "Global workspace." restored))
        (is (not (search "Workspace /local." restored)))))))

(test shadows-the-default-environment-with-an-omitted-or-empty-value
  ;; The original's `it.each([{}, { suffix: '' }])'.
  (dolist (environment (list '() (list :suffix "")))
    (multiple-value-bind (ctx registry) (mount (list :persona-suffix "Global workspace."))
      (declare (ignore registry))
      (let* ((key (list :agent "empty-environment"))
             (scope (mint-scope ctx key)))
        (mount-persona (scope-ctx scope)
                     (append (list :prefix "Preset.") environment))
        (is (not (search "Global workspace."
                         (render-prompt (assembled ctx (list :scope key))))))
        (is (string= "" (section-text (assembled ctx (list :scope key))
                                      +persona-suffix-section+)))))))

(test rejects-an-unscoped-mount-which-would-collide-with-the-registry-default
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (is (signalled-with
         "\"deployment:persona-prefix\" is already registered"
         (lambda () (mount-persona ctx (list :prefix "composition identity")))))))

(test shadows-the-deployment-default-for-one-scope-only
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (let* ((key (list :agent "a1"))
           (scope (mint-scope ctx key)))
      (mount-persona (scope-ctx scope) (list :prefix "preset identity"))
      (is (string= "preset identity" (persona-text ctx key)))
      (is (string= "deployment identity" (persona-text ctx))))))

(test gives-two-scopes-independent-personas
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix ""))
    (declare (ignore registry))
    (let ((first (list :agent "a1"))
          (second (list :agent "a2")))
      (mount-persona (scope-ctx (mint-scope ctx first))
                   (list :prefix "first identity"))
      (mount-persona (scope-ctx (mint-scope ctx second))
                   (list :prefix "second identity"))
      (is (string= "first identity" (persona-text ctx first)))
      (is (string= "second identity" (persona-text ctx second))))))

(test shadows-the-deployment-persona-away-entirely-when-its-text-is-empty
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (let ((key (list :agent "a1")))
      (mount-persona (scope-ctx (mint-scope ctx key)) (list :prefix ""))
      ;; The slot is still occupied, so the deployment persona is gone for this
      ;; agent; an empty section is dropped when the prompt renders.
      (is (string= "" (persona-text ctx key)))
      (is (string= "deployment identity" (persona-text ctx))))))

(test restores-the-shadowed-default-when-its-fiber-unloads
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (let* ((key (list :agent "a1"))
           (scope (mint-scope ctx key))
           (fiber (mount-persona (scope-ctx scope) (list :prefix "preset identity"))))
      (is (string= "preset identity" (persona-text ctx key)))
      (fiber-dispose fiber)
      (is (string= "deployment identity" (persona-text ctx key))))))

(test interpolates-prompt-variables-strictly-like-any-other-section
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix ""))
    (declare (ignore registry))
    (let* ((key (list :agent "a1"))
           (scope (mint-scope ctx key)))
      (add-variable ctx "model" (lambda (context) (declare (ignore context)) "deepseek-v4-pro"))
      (mount-persona (scope-ctx scope) (list :prefix "You run on {{model}}."))
      ;; `assemble' keeps section text uninterpolated; `render-prompt' is the
      ;; stage that resolves `{{…}}' against the assembly's variables.
      (is (string= "You run on {{model}}." (persona-text ctx key)))
      (is (search "You run on deepseek-v4-pro."
                  (render-prompt (assembled ctx (list :scope key))))))))

(test makes-a-complete-persona-the-exact-prompt-after-every-other-contribution
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (let* ((key (list :agent "a1"))
           (scope (mint-scope ctx key)))
      (add-section ctx (list :name "global:extra" :order 100 :text "global guidance"))
      (mount-persona (scope-ctx scope)
                   (list :prefix "Only this." :suffix "{{unknown}}" :complete t))
      (context-on (scope-ctx scope) 'system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore context))
                    (vector-push-extend (list :name "late:extra" :text "late guidance")
                                        (getf assembly :sections))
                    (funcall next))
                  :prepend t)
      (let ((assembly (assembled ctx (list :scope key))))
        (is (equal (list (list :name +persona-prefix-section+ :text "Only this."))
                   (section-records assembly)))
        (is (string= "Only this." (render-prompt assembly)))))))

(test can-suppress-runtime-context-for-its-scope-without-changing-the-global-assembly
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (let* ((key (list :agent "a1"))
           (scope (mint-scope ctx key)))
      (add-context ctx (list :name "policy" :order 1 :text "global policy"))
      (let ((fiber (mount-persona (scope-ctx scope)
                                (list :prefix "Only this." :include-runtime-context nil))))
        (is (null (context-records (assembled ctx (list :scope key)))))
        (is (equal (list (list :name "policy" :text "global policy"))
                   (context-records (assembled ctx))))
        (fiber-dispose fiber)
        (is (equal (list (list :name "policy" :text "global policy"))
                   (context-records (assembled ctx (list :scope key)))))))))

(test keeps-runtime-context-by-default-when-register-persona-receives-a-prefix-only-config
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "deployment identity"))
    (declare (ignore registry))
    (let ((key (list :agent "a1")))
      (add-context ctx (list :name "policy" :order 1 :text "global policy"))
      ;; The original mounts a plugin whose only act is a direct `Persona.apply'
      ;; with a bare config; the port's entry point is REGISTER-PERSONA and the
      ;; scope is minted through an injecting plugin so the registry is visible.
      (let (scope)
        (context-inject ctx (list +system-prompt-service-name+)
                        (lambda (inner config)
                          (declare (ignore config))
                          (setf scope (create-scope inner key))))
        (register-persona (scope-ctx scope)
                          (context-get (scope-ctx scope) +system-prompt-service-name+)
                          (make-persona-config
                           (list :prefix "Scoped identity."))))
      (is (equal (list (list :name "policy" :text "global policy"))
                 (context-records (assembled ctx (list :scope key))))))))
