;;;; executor.lisp --- who describes and runs a step's calls
;;;;
;;;; The registry keeps registration, scope views, admission, policy, and result
;;;; shaping; the executor owns the interaction.  These cases pin the seam: the
;;;; default, the replacement, the refusal of a second selection, and the one
;;;; consumer the registry has for DESCRIBE.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass recording-executor (tool-executor)
  ((described :initform nil :accessor recording-executor-described)
   (executed :initform nil :accessor recording-executor-executed)))

(defmethod tool-executor-describe ((executor recording-executor) definitions)
  "Record DEFINITIONS and answer a sentinel schema list."
  (setf (recording-executor-described executor) definitions)
  (list :schemas (vector (list :name "stub")) :known-names '("stub")))

(defmethod tool-executor-execute ((executor recording-executor) input)
  "Record INPUT and answer a concluded step."
  (setf (recording-executor-executed executor) input)
  (list :concluded nil))

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(test a-registry-has-no-executor-until-one-is-mounted
  ;; The execution form is a composition decision: there is no built-in fallback.
  (let* ((ctx (mounted nil :executor nil))
         (registry (registry-of ctx)))
    (is (null (tool-runtime-executor registry)))
    (is (signalled-with "Load an executor"
                        (lambda () (eikonal.harness.native.tools::wire-schemas registry)))))
  ;; A shipped composition mounts one, and that is what the fixture's default does.
  (let* ((ctx (mounted))
         (executor (tool-runtime-executor (registry-of ctx))))
    (is (typep executor 'native-tool-executor))))

(test the-native-executor-describes-one-schema-per-definition
  (let* ((ctx (registered (mounted) (echo-definition)))
         (registry (registry-of ctx))
         (described (tool-executor-describe (tool-runtime-executor registry)
                                            (list (tool-runtime-get registry "echo")))))
    (is (equal '("echo") (getf described :known-names)))
    (is (= 1 (length (getf described :schemas))))
    (is (equal "echo" (getf (aref (getf described :schemas) 0) :name)))))

(test setting-an-executor-replaces-the-selection-and-the-disposer-leaves-none
  (let* ((ctx (mounted nil :executor nil))
         (registry (registry-of ctx))
         (stub (make-instance 'recording-executor)))
    (let ((restore (tool-runtime-set-executor registry stub)))
      (is (eq stub (tool-runtime-executor registry)))
      (let ((described (tool-executor-describe (tool-runtime-executor registry) '())))
        (is (equal '("stub") (getf described :known-names)))
        (is (eq stub (tool-runtime-executor registry))))
      (funcall restore)
      ;; Unloading leaves no executor behind: it does not silently restore native.
      (is (null (tool-runtime-executor registry))))))

(test a-second-explicit-selection-is-refused
  (let* ((ctx (mounted nil :executor nil))
         (registry (registry-of ctx)))
    (tool-runtime-set-executor registry (make-instance 'recording-executor))
    (handler-case
        (progn (tool-runtime-set-executor registry (make-instance 'recording-executor))
               (fail "a second selection should have signalled"))
      (tool-executor-conflict-error (condition)
        (is (eq 'recording-executor
                (tool-executor-conflict-error-existing condition)))))))

(test clearing-the-executor-leaves-the-deployment-unable-to-run-tools
  (let* ((ctx (mounted))
         (registry (registry-of ctx)))
    (tool-runtime-clear-executor registry)
    ;; No lazy default comes back after an explicit clear: "no executor" is a
    ;; state the contract names, not one the registry papers over.
    (is (null (tool-runtime-executor registry)))))

(test declarations-come-from-the-selected-executor
  (let* ((ctx (mounted nil :executor nil))
         (registry (registry-of ctx))
         (stub (make-instance 'recording-executor)))
    (registered ctx (echo-definition))
    (tool-runtime-set-executor registry stub)
    ;; WIRE-SCHEMAS asks the executor; the registry only says which names exist.
    (let ((wire (eikonal.harness.native.tools::wire-schemas registry nil)))
      (is (equal '("stub") (map 'list (lambda (schema) (getf schema :name))
                                (getf wire :schemas))))
      (is (equal '("echo") (getf wire :known-names)))
      ;; DESCRIBE saw the resolved definition, not the raw registry table.
      (is (equal '("echo")
                 (map 'list (lambda (definition) (field definition "name"))
                      (recording-executor-described stub)))))))
