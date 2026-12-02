;;;; suite.lisp --- the suite, its helpers, and its entry point
;;;;
;;;; The fixtures mount the prompt registry, mint scopes, and read assemblies.
;;;; A scope is minted through an injecting plugin, because a scoped context
;;;; resolves services through the minting plugin's dependency chain — the same
;;;; helper EIKONAL.HARNESS.CORE.SYSTEM-PROMPT's own suite uses for the same reason.

(in-package #:eikonal.harness.native.persona/tests)

(def-suite persona-suite
  :description "The per-agent persona row: scoped shadowing, interpolation, the complete-prompt policy, and runtime-context suppression.")

(in-suite persona-suite)

(defun mount-persona (ctx config)
  "Mount the native persona service in CTX's scope, as the tree's row does.

Re-signals a failed activation, so a case that expects a refusal sees one."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-persona-service
                        :context ctx
                        :prompts (eikonal.harness.native.compat:host-service
                                  ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                        :configuration config))
                 :provide nil))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun load-plugin (ctx plugin &optional config)
  "Mount PLUGIN with CONFIG under CTX, signalling the error its fiber recorded.

A plugin body that signals — an unscoped persona colliding with the registry's
own registration — marks its fiber failed and keeps the condition there rather
than throwing it; a caller that wants a failed load to fail loudly re-signals
what the fiber kept."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (error (cordis:fiber-error fiber)))
    fiber))

(defun mount (&optional config)
  "Mount the prompt registry on a fresh context with CONFIG.
Answers (VALUES CTX REGISTRY)."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration config)
    (values ctx (context-get ctx +system-prompt-service-name+))))

(defun mint-scope (ctx name)
  "Mint a scope under CTX, the way the original's helper mounts one.

The minting plugin declares the registry as a dependency, so the minted context
resolves it; a sibling plugin's service would not be visible to a child of the
root."
  (let ((scope nil))
    (context-inject ctx (list +system-prompt-service-name+)
                    (lambda (inner config)
                      (declare (ignore config))
                      (setf scope (create-scope inner name))))
    scope))

(defun scope-key-of (scope)
  "The key SCOPE was minted with."
  (scope-of (scope-ctx scope)))

(defun assembled (ctx &optional context)
  "Assemble through CTX's registry with CONTEXT."
  (system-prompt-assemble (context-get ctx +system-prompt-service-name+) ctx context))

(defun add-section (ctx section)
  "Register SECTION through CTX's registry, in CTX's scope."
  (system-prompt-section (context-get ctx +system-prompt-service-name+) ctx section))

(defun add-context (ctx context)
  "Register CONTEXT through CTX's registry, in CTX's scope."
  (system-prompt-context (context-get ctx +system-prompt-service-name+) ctx context))

(defun add-variable (ctx name provider)
  "Register the prompt variable NAME through CTX's registry, in CTX's scope."
  (system-prompt-variable (context-get ctx +system-prompt-service-name+) ctx name provider))

;;; ---------------------------------------------------------------------------
;;; Reading an assembly
;;; ---------------------------------------------------------------------------

(defun section-records (assembly)
  "ASSEMBLY's section records, as a list."
  (coerce (getf assembly :sections) 'list))

(defun context-records (assembly)
  "ASSEMBLY's context records, as a list."
  (coerce (getf assembly :contexts) 'list))

(defun section-text (assembly name)
  "The text of the section named NAME in ASSEMBLY, or NIL when absent."
  (let ((section (find name (section-records assembly)
                       :key (lambda (section) (getf section :name)) :test #'equal)))
    (and section (getf section :text))))

(defun persona-text (ctx &optional scope-key)
  "The rendered text of the persona slot as CTX (optionally SCOPE-KEY) sees it.

The registry keeps section text uninterpolated at assembly, so this reads the
assembled record directly rather than the rendered prompt."
  (section-text (if scope-key
                    (assembled ctx (list :scope scope-key))
                    (assembled ctx))
                +persona-prefix-section+))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests persona-suite "Harness persona row Common Lisp port")
