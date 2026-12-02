;;;; activation.lisp --- step-time tool admission
;;;;
;;;; Port of the `conditional-tools' half of upstream's `tools.spec.ts' that the
;;;; registry can state on its own: a registration may carry a `when', the step
;;;; resolves every condition once into a frozen set, and only an admitted set —
;;;; or an unconditional registration — may execute.
;;;;
;;;; What the original spreads across the agent loop, the prompt assembly, and the
;;;; PTC bindings is not here: this file pins the registry-side contract those
;;;; callers consume, which is what the port builds first.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun activation-context (&rest keys)
  "A step context for RESOLVE, carrying whatever KEYS states."
  (list :agent (getf keys :agent)
        :model-selection (getf keys :model-selection)
        :signal (or (getf keys :signal) (tool-signal))))

(defun registered-when (ctx definition when)
  "Register DEFINITION through CTX under the step condition WHEN."
  (tool-runtime-register (registry-of ctx) ctx definition (list :when when))
  ctx)

;;; ---------------------------------------------------------------------------
;;; Admission
;;; ---------------------------------------------------------------------------

(test an-unconditional-registration-executes-without-a-step-set
  (let* ((ctx (registered (mounted) (echo-definition)))
         (registry (registry-of ctx)))
    (is (eq (tool-runtime-get registry "echo")
            (tool-runtime-executable registry "echo")))))

(test a-conditional-registration-needs-an-admitted-set
  (let* ((ctx (registered-when (mounted) (echo-definition) (lambda (context) t)))
         (registry (registry-of ctx)))
    ;; It is still visible — a condition decides execution, not registration.
    (is (not (null (tool-runtime-get registry "echo"))))
    ;; Without a step's admission there is nothing to run it under.
    (is (null (tool-runtime-executable registry "echo")))
    (let ((set (tool-runtime-resolve registry (activation-context))))
      (is (eq (tool-runtime-get registry "echo")
              (tool-runtime-executable registry "echo" nil set)))
      (resolved-tool-set-dispose set))))

(test resolve-admits-what-the-condition-accepts-and-excludes-the-rest
  (let* ((ctx (registered-when (mounted) (echo-definition)
                               (lambda (context)
                                 (declare (ignore context))
                                 nil)))
         (registry (registry-of ctx))
         (set (tool-runtime-resolve registry (activation-context))))
    (is (null (tool-runtime-executable registry "echo" nil set)))
    (is (null (assoc "echo" (resolved-tool-set-view set nil) :test #'equal)))
    (resolved-tool-set-dispose set)))

(test a-failing-condition-ends-the-step-instead-of-hiding-the-tool
  (let* ((ctx (registered-when
               (mounted) (echo-definition)
               (lambda (context)
                 (declare (ignore context))
                 (error "the gate itself is broken"))))
         (registry (registry-of ctx)))
    (handler-case
        (progn (tool-runtime-resolve registry (activation-context))
               (fail "resolve should have signalled"))
      (tool-activation-error (condition)
        (is (equal "echo" (tool-activation-error-name condition)))
        (is (equal "TOOL_ACTIVATION_FAILED" (harness.error.code condition)))
        (is (typep (harness.error.cause condition) 'error))))))

(test a-non-callable-condition-is-refused-at-registration
  (let ((ctx (mounted)))
    (is (signals-p
         (lambda ()
           (tool-runtime-register (registry-of ctx) ctx (echo-definition)
                                  (list :when 42)))))))

(test disposing-the-set-closes-admission
  (let* ((ctx (registered-when (mounted) (echo-definition) (lambda (context) t)))
         (registry (registry-of ctx))
         (set (tool-runtime-resolve registry (activation-context))))
    (is (eq (tool-runtime-get registry "echo")
            (tool-runtime-executable registry "echo" nil set)))
    (resolved-tool-set-dispose set)
    (is (null (tool-runtime-executable registry "echo" nil set)))
    (is (null (resolved-tool-set-view set nil)))))

(test a-registration-removed-after-admission-cannot-execute
  (let* ((ctx (mounted))
         (registry (registry-of ctx))
         (undo (tool-runtime-register registry ctx (echo-definition)
                                      (list :when (lambda (context) t))))
         (set (tool-runtime-resolve registry (activation-context))))
    (is (eq (tool-runtime-get registry "echo")
            (tool-runtime-executable registry "echo" nil set)))
    (funcall undo)
    ;; The step admitted this name, but the registration that answered it is gone;
    ;; running it would execute a body the step never approved.
    (is (null (tool-runtime-executable registry "echo" nil set)))
    (resolved-tool-set-dispose set)))

(test the-condition-sees-the-step-it-is-deciding-for
  (let* ((seen '())
         (ctx (registered-when
               (mounted) (echo-definition)
               (lambda (context) (push context seen) t)))
         (registry (registry-of ctx))
         (selection (list :provider "deepseek" :model "deepseek-chat"))
         (set (tool-runtime-resolve registry (activation-context
                                              :model-selection selection))))
    (declare (ignore set))
    (is (= 1 (length seen)))
    (is (equal selection (getf (first seen) :model-selection)))
    (is (typep (getf (first seen) :signal) 'abort-signal))))

(test schema-projections-follow-the-step-admission
  ;; The declarations a step sees and the PTC bindings a program gets are built
  ;; from the step's admission: a condition that excluded a tool removes it from
  ;; both, which is what keeps the SDK section from offering an uncallable name.
  (let* ((ctx (mounted))
         (registry (registry-of ctx))
         (admitted (lambda (context) (declare (ignore context)) t))
         (excluded (lambda (context) (declare (ignore context)) nil)))
    (registered-when ctx (string-tool "kept") admitted)
    (registered-when ctx (string-tool "gone") excluded)
    (let ((set (tool-runtime-resolve registry (activation-context))))
      (is (equal '("gone" "kept")
                 (sort (map 'list (lambda (schema) (getf schema :name))
                            (tool-runtime-schemas registry nil))
                       #'string<)))
      (is (equal '("kept")
                 (map 'list (lambda (schema) (getf schema :name))
                      (tool-runtime-schemas registry nil set))))
      (resolved-tool-set-dispose set))))
