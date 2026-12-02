;;;; preset-selection.lisp --- deployment preset choices

(in-package #:eikonal.harness.subagent.tool-subagent/tests)

(in-suite tool-suite)

(defun preset-registry (&rest definitions)
  "A registry carrying DEFINITIONS as (id . description) pairs, never mounted."
  (let ((registry (make-agent-preset-registry
                   :owner nil
                   :policy (make-agent-preset-policy :default "standard"))))
    (dolist (definition definitions)
      (agent-preset-registry-register
       registry (list :id (car definition)
                      :description (cdr definition)
                      :plugins (vector (list :name "unused")))))
    registry))

(defun preset-provider (&key (agent-preset-capability t) (inherits-parent nil))
  (make-subagent-provider
   :name "preset-provider"
   :capabilities (make-subagent-capabilities :agent-preset agent-preset-capability)
   :inherits-parent-context inherits-parent
   :start (lambda (request) (declare (ignore request)) nil)))

(test the-selection-refuses-a-duplicate-or-unreachable-default
  (signals error
    (make-subagent-preset-selection :allowed-agent-presets '("a" "a")))
  (signals error
    (make-subagent-preset-selection :agent-preset "c" :allowed-agent-presets '("a" "b"))))

(test only-a-stated-default-or-allowlist-configures-selection
  (is (null (subagent-preset-selection-configured-p (make-subagent-preset-selection))))
  (is (subagent-preset-selection-configured-p
       (make-subagent-preset-selection :agent-preset "a")))
  (is (subagent-preset-selection-configured-p
       (make-subagent-preset-selection :allowed-agent-presets '("a" "b"))))
  (is (equal '("a" "b")
             (subagent-preset-selection-choices
              (make-subagent-preset-selection :allowed-agent-presets '("a" "b")))))
  (is (null (subagent-preset-selection-choices
             (make-subagent-preset-selection :agent-preset "a")))))

(test the-description-states-the-fallback-and-the-roster-copy
  (is (string= "Agent preset for this child. Omit to inherit the parent agent's current preset."
               (subagent-preset-selection-description
                (make-subagent-preset-selection))))
  (is (string= "Agent preset for this child. Omit to use standard."
               (subagent-preset-selection-description
                (make-subagent-preset-selection :agent-preset "standard"))))
  (let ((selection (make-subagent-preset-selection
                    :agent-preset "standard" :allowed-agent-presets '("standard" "ptc"))))
    (setf (subagent-preset-selection-descriptions selection)
          '("standard: The standard preset." "ptc: The PTC preset."))
    (is (search "Available presets: standard: The standard preset.; ptc: The PTC preset."
                (subagent-preset-selection-description selection)))))

(test validating-reads-every-stated-declaration
  (let* ((selection (make-subagent-preset-selection
                     :agent-preset "standard" :allowed-agent-presets '("standard" "ptc")))
         (registry (preset-registry (cons "standard" "The standard preset.")
                                    (cons "ptc" "The PTC preset."))))
    (subagent-preset-selection-validate selection registry)
    (is (equal '("standard: The standard preset." "ptc: The PTC preset.")
               (subagent-preset-selection-descriptions selection)))
    ;; A declaration the roster does not carry is refused.
    (signals error (subagent-preset-selection-validate
                    (make-subagent-preset-selection :agent-preset "missing")
                    registry))
    ;; A configured selection without the roster refuses up front.
    (signals error (subagent-preset-selection-validate selection nil))
    ;; An unconfigured selection needs nothing.
    (is (null (subagent-preset-selection-validate
               (make-subagent-preset-selection) nil)))))

(test a-provider-must-support-independent-presets
  (let ((selection (make-subagent-preset-selection :agent-preset "standard")))
    (is (null (subagent-preset-selection-assert-provider
               selection (preset-provider))))
    (signals error (subagent-preset-selection-assert-provider
                    selection (preset-provider :agent-preset-capability nil)))
    (signals error (subagent-preset-selection-assert-provider
                    selection (preset-provider :inherits-parent t)))
    ;; An unconfigured selection asserts nothing.
    (is (null (subagent-preset-selection-assert-provider
               (make-subagent-preset-selection)
               (preset-provider :agent-preset-capability nil))))))

(test resolving-applies-the-default-and-checks-the-allowlist
  (let ((with-default (make-subagent-preset-selection
                       :agent-preset "standard" :allowed-agent-presets '("standard" "ptc")))
        (choices-only (make-subagent-preset-selection
                       :allowed-agent-presets '("standard" "ptc")))
        (default-only (make-subagent-preset-selection :agent-preset "standard")))
    ;; Omission inherits the deployment default (or the parent).
    (is (string= "standard" (subagent-preset-selection-resolve with-default '())))
    (is (null (subagent-preset-selection-resolve choices-only '())))
    (is (string= "standard" (subagent-preset-selection-resolve default-only '())))
    ;; A model selection must be in the allowlist.
    (is (string= "ptc" (subagent-preset-selection-resolve
                        with-default (list :agent-preset "ptc"))))
    (signals error (subagent-preset-selection-resolve
                    with-default (list :agent-preset "other")))
    ;; A default-only tool disables model selection entirely.
    (signals error (subagent-preset-selection-resolve
                    default-only (list :agent-preset "ptc")))))
