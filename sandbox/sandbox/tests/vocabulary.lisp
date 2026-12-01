;;;; vocabulary.lisp --- the fail-closed error's structured identity
;;;;
;;;; Port of tests/vocabulary.spec.ts.
;;;;
;;;; The fail-closed error's structured identity is what tool results and consumers
;;;; key on, so its shape is pinned here, next to the vocabulary that owns it.
;;;; Provider behavior is each implementation's suite (`dsh-sandbox-local');
;;;; consumer behavior is each consumer's (`dsh-bash-sandbox').

(in-package #:eikonal.harness.sandbox.sandbox/tests)

(in-suite sandbox-suite)

(test it-carries-the-structured-code-identity-consumers-key-on
  (let ((error (make-sandbox-unavailable-error :read-only)))
    (is (typep error 'sandbox-unavailable-error))
    (is (typep error 'harness.error))
    (is (typep error 'error))
    ;; The original's `name' field has no counterpart: a condition's type IS its
    ;; identity here, so TYPEP is the check and the class is this package's own.
    (is (eq 'sandbox-unavailable-error (class-name (class-of error))))
    (is (string= +sandbox-unavailable-code+ (harness.error.code error)))))

(test it-names-the-refused-mode-and-the-operator-escape-hatches-in-its-message
  (let ((error (make-sandbox-unavailable-error :workspace-write)))
    (is (search "\"workspace-write\"" (harness.error.message error)))
    (is (search "danger-full-access" (harness.error.message error)))
    (is (not (search "Runner failure" (harness.error.message error))))))

(test it-carries-the-runner-detail-when-the-failure-is-discovered-at-execution-time
  ;; The late twin of the confine-time throw: an unprobed sole candidate that fails
  ;; closed at exec surfaces the SAME error, with the runner's own first stderr line
  ;; as the cause.
  (let ((error (make-sandbox-unavailable-error
                :read-only
                "landlock-run: landlock is not enforced by this kernel")))
    (is (string= +sandbox-unavailable-code+ (harness.error.code error)))
    (is (search "Runner failure: landlock-run: landlock is not enforced by this kernel"
                (harness.error.message error)))))

(test the-runtime-sandbox-outcome-has-a-named-reader-and-a-wire-codec
  ;; A PTC runtime reports plain data; the consumer reads named slots and the
  ;; encoder answers the same plist the runtime seam documented.
  (let ((outcome (sandbox-outcome-from-plist
                  (list :mode :workspace-write :denied t :enforcement :partial))))
    (is (sandbox-outcome-p outcome))
    (is (eq :workspace-write (sandbox-outcome-mode outcome)))
    (is (eq t (sandbox-outcome-denied outcome)))
    (is (eq :partial (sandbox-outcome-enforcement outcome)))
    (is (equal (list :mode :workspace-write :denied t :enforcement :partial)
               (sandbox-outcome-to-plist outcome))))
  (let ((outcome (make-sandbox-outcome :mode :danger-full-access :denied nil)))
    (is (equal (list :mode :danger-full-access :denied nil)
               (sandbox-outcome-to-plist outcome)))))
