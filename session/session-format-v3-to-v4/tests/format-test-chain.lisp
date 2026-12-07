;;;; chain.lisp --- the adjacent plan and its streaming compiler
;;;;
;;;; Port of tests/chain.spec.ts, eight cases.

(in-package #:eikonal.harness.session.session-format/tests)

(in-suite session-format-suite)

(defun stream-of (chain &optional (source +current-header+) (cut 0))
  "One compiled stream over SOURCE, with a fresh collector behind it.

Answers (VALUES STREAM COLLECTOR), so a case can inspect both ends.  The
original's `discard' context — an object with two empty methods — is not needed
here: a collector is what a stream emits into, and ignoring its contents is how a
case says it does not care."
  (let ((collector (make-session-format-event-collector)))
    (values (session-format-chain-create-stream chain source cut collector) collector)))

(test bypasses-adjacent-stages-for-current-input
  (let* ((calls 0)
         (migration (edge :create-stage (lambda (input) (incf calls) (stage-from-input input)))))
    (multiple-value-bind (stream collector) (stream-of (chain migration))
      (emit-event stream +event+)
      (is (same +current-header+ (session-format-migration-stream-header stream)))
      (is (eql 0 (session-format-migration-stream-finish stream)))
      (is (same (vector +event+) (session-format-event-collector-values collector)))
      (is (eql 0 calls)))))

(test composes-one-adjacent-stage-and-its-header-conversion
  (let ((chain (chain))
        (source (with-version +current-header+ 0)))
    (multiple-value-bind (stream collector) (stream-of chain source)
      (emit-event stream +event+)
      (is (eql 1 (getf (session-format-migration-stream-header stream) :version)))
      (is (eql 0 (session-format-migration-stream-finish stream)))
      (is (same (vector +event+) (session-format-event-collector-values collector)))
      (is (eql 1 (getf (session-format-chain-migrate-header chain source) :version))))))

(test rejects-invalid-declarations-and-incomplete-chain-construction
  (let ((base (edge)))
    (is (signalled-with "name"
                        (lambda () (define-session-format-migration (edge :name "")))))
    (is (signalled-with "adjacent"
                        (lambda () (define-session-format-migration (edge :to-version 2)))))
    (is (signalled-with "missing"
                        (lambda () (create-session-format-chain
                                    :current-version 1
                                    :migrations '()
                                    :restore-current-header #'identity))))
    (is (signalled-with "Session migration v0->v1 is duplicated"
                        (lambda () (create-session-format-chain
                                    :current-version 1
                                    :migrations (list base base)
                                    :restore-current-header #'identity))))
    (is (signalled-with "name \"@test/v0-to-v1\" is duplicated"
                        (lambda () (create-session-format-chain
                                    :current-version 2
                                    :migrations (list base (edge :from-version 1 :to-version 2))
                                    :restore-current-header #'identity))))
    (is (signalled-with "does not lead"
                        (lambda () (create-session-format-chain
                                    :current-version 1
                                    :migrations (list base (edge :name "@test/v1-to-v2"
                                                                 :from-version 1 :to-version 2))
                                    :restore-current-header #'identity))))))

(test composes-stages-whose-inherited-cut-is-derived-from-the-body
  ;; The first edge's stage declares no cut, so the second one is built with
  ;; `sourceInheritedEventCount' absent rather than zero — the one case where the
  ;; two must not be confused.
  (let* ((first (edge :create-stage (lambda (input)
                                      (declare (ignore input))
                                      (identity-migration-stage))))
         (second (edge :name "@test/v1-to-v2" :from-version 1 :to-version 2
                       :migrate-header (lambda (header) (with-version header 2))))
         (chain (create-session-format-chain :current-version 2
                                             :migrations (list first second)
                                             :restore-current-header #'identity)))
    (multiple-value-bind (stream collector) (stream-of chain (with-version +current-header+ 0))
      (declare (ignore collector))
      (is (eql 0 (session-format-migration-stream-finish stream)))))

  (let* ((calls 0)
         (kind nil)
         (second (edge :name "@test/v1-to-v2" :from-version 1 :to-version 2
                       :migrate-header (lambda (header) (with-version header 2))
                       :create-stage (lambda (input)
                                       (incf calls)
                                       (setf kind (getf input :source-kind))
                                       (identity-migration-stage 0))))
         (chain (create-session-format-chain :current-version 2
                                             :migrations (list (edge) second)
                                             :restore-current-header #'identity)))
    (multiple-value-bind (stream collector) (stream-of chain (with-version +current-header+ 0))
      (declare (ignore collector))
      (is (eql 0 (session-format-migration-stream-finish stream)))
      (is (eql 1 calls))
      (is (eq :transformed kind)))))

(test rejects-newer-inputs-and-wrong-header-versions
  (let ((chain (chain (edge :migrate-header #'identity)))
        (source (with-version +current-header+ 0)))
    (is (signalled-with "newer"
                        (lambda () (stream-of chain (with-version +current-header+ 2)))))
    (is (signalled-with "non-negative"
                        (lambda () (stream-of chain (with-version +current-header+ -1)))))
    (is (signalled-with "header returned v0" (lambda () (stream-of chain source))))
    (is (signalled-with "header returned v0"
                        (lambda () (session-format-chain-migrate-header chain source))))))

(test classifies-stage-failures-as-unsupported-and-preserves-explicit-refusals
  (let* ((source (with-version +current-header+ 0))
         (policy-failure (condition-of "target relationship is invalid"))
         (failed (chain (edge :create-stage (lambda (input)
                                              (declare (ignore input))
                                              (error policy-failure)))))
         (refusal (signalled-condition (lambda () (stream-of failed source)))))
    (is (typep refusal 'session-format-unsupported-migration-error))
    (is (search "target relationship is invalid" (princ-to-string refusal)))
    (is (eq policy-failure (session-format-error-cause refusal))))

  (let* ((source (with-version +current-header+ 0))
         (already (make-condition 'session-format-unsupported-migration-error
                                  :message "explicit edge refusal"))
         (preserved (chain (edge :create-stage (lambda (input)
                                                 (declare (ignore input))
                                                 (error already))))))
    (is (eq already (signalled-condition (lambda () (stream-of preserved source))))))

  (let* ((source (with-version +current-header+ 0))
         (finish-failure (condition-of "finish relationship is invalid"))
         (finishing (chain (edge :create-stage
                                 (lambda (input)
                                   (declare (ignore input))
                                   (identity-migration-stage
                                    0
                                    :finish (lambda (sink)
                                              (declare (ignore sink))
                                              (error finish-failure))))))))
    (multiple-value-bind (stream collector) (stream-of finishing source)
      (declare (ignore collector))
      (let ((refusal (signalled-condition (lambda () (session-format-migration-stream-finish stream)))))
        (is (typep refusal 'session-format-unsupported-migration-error))
        (is (eq finish-failure (session-format-error-cause refusal))))))

  (let* ((source (with-version +current-header+ 0))
         (event-failure (condition-of "event relationship is invalid"))
         (failing (chain (edge :create-stage
                               (lambda (input)
                                 (declare (ignore input))
                                 (identity-migration-stage
                                  0
                                  :transform-event (lambda (event sink)
                                                     (declare (ignore event sink))
                                                     (error event-failure))))))))
    (multiple-value-bind (stream collector) (stream-of failing source)
      (declare (ignore collector))
      (is (signalled-with "event relationship is invalid"
                          (lambda () (emit-event stream +event+))))))

  (let* ((source (with-version +current-header+ 0))
         (run-failure (condition-of "run relationship is invalid"))
         (failing (chain (edge :create-stage
                               (lambda (input)
                                 (declare (ignore input))
                                 (identity-migration-stage
                                  0
                                  :transform-run (lambda (run sink)
                                                   (declare (ignore run sink))
                                                   (error run-failure))))))))
    (multiple-value-bind (stream collector) (stream-of failing source)
      (declare (ignore collector))
      (let ((refusal (signalled-condition
                      (lambda ()
                        (emit-run stream (make-session-format-event-run
                                          :run-type "test-run"
                                          :first-seq 0
                                          :event-count 1
                                          :expand (lambda () (list +event+))))))))
        (is (typep refusal 'session-format-unsupported-migration-error))
        (is (eq run-failure (session-format-error-cause refusal))))))

  (let* ((source (with-version +current-header+ 0))
         (non-error (chain (edge :create-stage (lambda (input)
                                                 (declare (ignore input))
                                                 (error "non-Error stage refusal"))))))
    (is (signalled-with "non-Error stage refusal" (lambda () (stream-of non-error source))))))

(test collects-compact-runs-as-expanded-events
  (let ((collector (make-session-format-event-collector)))
    (emit-run collector (make-session-format-event-run
                         :run-type "test-run"
                         :first-seq 0
                         :event-count 1
                         :expand (lambda () (list +event+))))
    (is (same (vector +event+) (session-format-event-collector-values collector)))))

(test validates-every-adjacent-target-header-and-the-final-current-header
  (let* ((calls 0)
         (validating (edge :validate-target-header
                           (lambda (header)
                             (incf calls)
                             (unless (eq (getf header :target-marker) t)
                               (error "target header lacks marker")))))
         (chain (chain validating))
         (source (with-version +current-header+ 0))
         (refusal (signalled-condition
                   (lambda () (session-format-chain-migrate-header chain source)))))
    (is (typep refusal 'session-format-unsupported-migration-error))
    (is (search "target header lacks marker" (princ-to-string refusal)))
    (is (eql 1 calls)))

  (let* ((chain (chain (edge :migrate-header (lambda (header)
                                               (declare (ignore header))
                                               (error "historical header policy")))))
         (source (with-version +current-header+ 0)))
    (is (signalled-with "historical header policy"
                        (lambda () (session-format-chain-migrate-header chain source)))))

  (let ((chain (create-session-format-chain
                :current-version 1
                :migrations (list (edge))
                :restore-current-header (lambda (header)
                                          (declare (ignore header))
                                          (list :version 1)))))
    (is (signalled-with "current Session header restoration id"
                        (lambda () (session-format-chain-migrate-header chain +current-header+)))))

  (let ((chain (create-session-format-chain
                :current-version 1
                :migrations (list (edge))
                :restore-current-header (lambda (header) (with-version header 0)))))
    (is (signalled-with "header restorer returned v0"
                        (lambda () (session-format-chain-migrate-header chain +current-header+))))))
