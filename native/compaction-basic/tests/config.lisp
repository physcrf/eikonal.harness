;;;; config.lisp --- the load-time validation and policy resolution
;;;;
;;;; Port of `describe('compact configuration and defaults')' of
;;;; `compaction-basic.spec.ts'.  Every case is portable because the subject is
;;;; pure: it validates a plist and answers derived plists.
;;;;
;;;; Differences from the original:
;;;;
;;;;   * `expect(Object.isFrozen(resolved)).toBe(true)' has no counterpart: the
;;;;     port's DEEP-FREEZE is the identity (see EIKONAL.HARNESS.UTIL.VALUES), so the frozen
;;;;     contract is stated in config.lisp's header rather than tested.
;;;;   * The bad-value table's keys are kebab-case keywords, so the unknown-key
;;;;     cases name `threshold-rato' where the original named `thresholdRato'.
;;;;   * `modelPolicies' is a general vector here, not a JavaScript array.

(in-package #:eikonal.harness.native.compaction-basic/tests)

(in-suite basic-compaction-suite)

;;; ---------------------------------------------------------------------------
;;; Defaults and overrides
;;; ---------------------------------------------------------------------------

(test uses-low-friction-service-wide-defaults
  (let ((resolved (resolve-config)))
    (is (= 0.8 (resolved-config-threshold-ratio resolved)))
    (is (= 0.16 (resolved-config-retain-ratio resolved)))
    (is (null (resolved-config-retain-tokens resolved)))
    (is (equal "" (resolved-config-summarization-provider resolved)))
    (is (equal "" (resolved-config-summarization-model resolved)))
    (is (= 65536 (resolved-config-max-tokens resolved)))
    (is (= 65536 (resolved-config-headroom-tokens resolved)))
    (is (= 1 (resolved-config-compaction-retries resolved)))
    (is (= 1 (resolved-config-max-overflow-retries resolved)))
    (is (null (resolved-config-model-policies resolved)))
    (is (eq t (resolved-config-auto resolved)))))

(test a-resolved-config-resolves-again-with-model-policies
  "The validator answers this package's resolved config and the constructor
resolves it a second time, so a config carrying exact-target policies has to
survive RESOLVE-CONFIG twice — the resolved form spells policies as a list where
the raw form spells them as a vector."
  (let* ((raw (list :model-policies
                    (vector (list :provider "p" :model "m" :retain-tokens 100))))
         (once (resolve-config raw))
         (twice (resolve-config once)))
    (is (= 1 (length (resolved-config-model-policies once))))
    (is (= 1 (length (resolved-config-model-policies twice))))
    (is (= 100 (getf (first (resolved-config-model-policies twice)) :retain-tokens))))
  ;; An explicitly stated NIL is still refused, as upstream's `Array.isArray(null)'.
  (signals compaction-basic-error (resolve-config (list :model-policies nil)))
  (is (search "modelPolicies must be an array"
              (handler-case (progn (resolve-config (list :model-policies nil)) "")
                (compaction-basic-error (condition) (princ-to-string condition))))))

(test resolves-threshold-and-retention-overrides-independently
  (let ((threshold-only (resolve-config (list :threshold-ratio 0.5))))
    (is (= 0.5 (resolved-config-threshold-ratio threshold-only)))
    (is (= 0.16 (resolved-config-retain-ratio threshold-only))))
  (let ((retention-only (resolve-config (list :retain-tokens 70))))
    (is (= 0.8 (resolved-config-threshold-ratio retention-only)))
    (is (= 70 (resolved-config-retain-tokens retention-only)))
    (is (null (resolved-config-retain-ratio retention-only)))))

(test merges-exact-provider-model-policy-overrides-and-scales-ratios-per-model
  (let* ((config (resolve-config
                  (list :threshold-ratio 0.8 :retain-ratio 0.1
                        :headroom-tokens 10
                        :model-policies
                        (vector (list :provider "small-provider" :model "shared-id"
                                      :threshold-ratio 0.5 :retain-tokens 120)))))
         (small (resolve-target-policy config (list :provider "small-provider" :model "shared-id")))
         (other (resolve-target-policy config (list :provider "large-provider" :model "shared-id"))))
    (is (= 500 (resolved-compact-spec-threshold-tokens (resolve-compact-spec small 1000))))
    (is (= 120 (resolved-compact-spec-retain-tokens (resolve-compact-spec small 1000))))
    (is (= 1600 (resolved-compact-spec-threshold-tokens (resolve-compact-spec other 2000))))
    (is (= 200 (resolved-compact-spec-retain-tokens (resolve-compact-spec other 2000)))))
  (let* ((config (resolve-config
                  (list :retain-tokens 200
                        :headroom-tokens 10
                        :model-policies
                        (vector (list :provider "ratio-provider" :model "ratio-model"
                                      :threshold-ratio 0.6 :retain-ratio 0.2
                                      :summarization-provider "summary-provider"
                                      :summarization-model "summary-model"
                                      :max-tokens 512
                                      :compaction-retries 2
                                      :max-overflow-retries 3)))))
         (policy (resolve-target-policy config (list :provider "ratio-provider" :model "ratio-model")))
         (spec (resolve-compact-spec policy 2000)))
    (is (= 1200 (resolved-compact-spec-threshold-tokens spec)))
    (is (= 400 (resolved-compact-spec-retain-tokens spec)))
    (is (equal "summary-provider" (resolved-compact-spec-summarization-provider spec)))
    (is (equal "summary-model" (resolved-compact-spec-summarization-model spec)))
    (is (= 512 (resolved-compact-spec-max-tokens spec)))
    (is (= 2 (resolved-compact-spec-compaction-retries spec)))
    (is (= 3 (resolved-compact-spec-max-overflow-retries spec)))))

(test a-small-context-window-does-not-refuse-the-default-headroom
  ;; 65536 is both the shipped headroom and the whole window of a 64K model.
  ;; The default is clamped to half the message budget; an explicit value would
  ;; still be refused, which the next case pins.
  (let* ((config (resolve-config (list :threshold-ratio 0.8 :retain-ratio 0.16)))
         (policy (resolve-target-policy config (list :provider +model+ :model +model+)))
         (spec (resolve-compact-spec policy 65536)))
    (is (plusp (resolved-compact-spec-threshold-tokens spec)))
    (is (< (resolved-compact-spec-retain-tokens spec)
           (resolved-compact-spec-threshold-tokens spec))))
  ;; 70000 is larger than the 64K window and is not the shipped default, so it
  ;; is an explicit deployment value: the formula refuses it rather than
  ;; clamping a number the deployment chose.
  (let* ((config (resolve-config (list :threshold-ratio 0.8 :retain-ratio 0.16
                                       :headroom-tokens 70000)))
         (policy (resolve-target-policy config (list :provider +model+ :model +model+))))
    (signals error (resolve-compact-spec policy 65536))))

(test inherits-clears-and-replaces-the-summarization-target-as-a-pair
  (let ((config (resolve-config
                 (list :summarization-provider "default-provider"
                       :summarization-model "default-model"
                       :model-policies
                       (vector (list :provider "inherit-provider" :model +model+)
                               (list :provider "clear-provider" :model +model+
                                     :summarization-provider "" :summarization-model "")
                               (list :provider "replace-provider" :model +model+
                                     :summarization-provider "replacement-provider"
                                     :summarization-model "replacement-model"))))))
    (let ((inherit (resolve-target-policy config (list :provider "inherit-provider" :model +model+))))
      (is (equal "default-provider" (resolved-target-policy-summarization-provider inherit)))
      (is (equal "default-model" (resolved-target-policy-summarization-model inherit))))
    (let ((clear (resolve-target-policy config (list :provider "clear-provider" :model +model+))))
      (is (equal "" (resolved-target-policy-summarization-provider clear)))
      (is (equal "" (resolved-target-policy-summarization-model clear))))
    (let ((replace (resolve-target-policy config (list :provider "replace-provider" :model +model+))))
      (is (equal "replacement-provider" (resolved-target-policy-summarization-provider replace)))
      (is (equal "replacement-model" (resolved-target-policy-summarization-model replace))))))

;;; ---------------------------------------------------------------------------
;;; The refusal table
;;; ---------------------------------------------------------------------------

(test validates-common-values-and-pressure-policy-invariants
  (let ((bad (list
              (cons (lambda () (resolve-config (list :max-tokens 0))) "maxTokens")
              (cons (lambda () (resolve-config (list :compaction-retries -1))) "compactionRetries")
              (cons (lambda () (resolve-config (list :max-overflow-retries -1))) "maxOverflowRetries")
              (cons (lambda () (resolve-config (list :auto "yes"))) "auto must be a boolean")
              (cons (lambda () (resolve-config (list :summarization-provider 1))) "summarizationProvider must be a string")
              (cons (lambda () (resolve-config (list :summarization-model 1))) "summarizationModel must be a string")
              (cons (lambda () (resolve-config (list :summarization-provider +model+))) "must be set together")
              (cons (lambda () (resolve-config (list :summarization-model +model+))) "must be set together")
              (cons (lambda () (resolve-config (list :summarization-provider ""))) "must be set together")
              (cons (lambda () (resolve-config (list :summarization-model ""))) "must be set together")
              (cons (lambda () (resolve-config (list :threshold-ratio 0))) "number in (0, 1]")
              (cons (lambda () (resolve-config (list :threshold-ratio 1.1))) "number in (0, 1]")
              (cons (lambda () (resolve-config (list :retain-ratio 0.9))) "retainRatio (0.9) must be less than the resolved thresholdRatio (0.8)")
              (cons (lambda () (resolve-config (list :threshold-ratio 0.1))) "retainRatio (0.16) must be less than the resolved thresholdRatio (0.1)")
              (cons (lambda () (resolve-config (list :retain-tokens -1))) "non-negative integer")
              (cons (lambda () (resolve-config (list :retain-ratio 0.2 :retain-tokens 100))) "mutually exclusive")
              (cons (lambda () (resolve-config (list :model-policies "x"))) "modelPolicies must be an array")
              (cons (lambda () (resolve-config (list :model-policies (vector 1)))) "modelPolicies[0] must be an object")
              (cons (lambda () (resolve-config (list :model-policies (vector nil)))) "modelPolicies[0] must be an object")
              (cons (lambda () (resolve-config (list :model-policies (vector (vector))))) "modelPolicies[0] must be an object")
              (cons (lambda () (resolve-config (list :model-policies (vector (list :provider 1 :model +model+))))) "provider must be a non-empty string")
              (cons (lambda () (resolve-config (list :model-policies (vector (list :provider "" :model +model+))))) "provider must be a non-empty string")
              (cons (lambda () (resolve-config (list :model-policies (vector (list :provider +model+ :model 1))))) "model must be a non-empty string")
              (cons (lambda () (resolve-config (list :model-policies (vector (list :provider +model+ :model ""))))) "model must be a non-empty string")
              (cons (lambda () (resolve-config (list :model-policies (vector (list :provider +model+ :model +model+ :summarization-provider 1))))) "summarizationProvider must be a string")
              (cons (lambda () (resolve-config (list :summarization-provider "default-provider"
                                                     :summarization-model "default-model"
                                                     :model-policies
                                                     (vector (list :provider +model+ :model +model+
                                                                   :summarization-model "")))))
                    "must be set together")
              (cons (lambda () (resolve-config (list :model-policies
                                                     (vector (list :provider +model+ :model +model+
                                                                   :retain-ratio 0.2 :retain-tokens 100)))))
                    "mutually exclusive")
              (cons (lambda () (resolve-config (list :model-policies
                                                     (vector (list :provider +model+ :model +model+
                                                                   :threshold-ratio 0.1)))))
                    "retainRatio (0.16) must be less than the resolved thresholdRatio (0.1)")
              (cons (lambda () (resolve-config (list :model-policies
                                                     (vector (list :provider +model+ :model +model+
                                                                   :retain-ratio 0.9)))))
                    "retainRatio (0.9) must be less than the resolved thresholdRatio (0.8)")
              (cons (lambda () (resolve-config (list :model-policies
                                                     (vector (list :provider +model+ :model +model+)
                                                             (list :provider +model+ :model +model+)))))
                    "duplicate model policy")
              (cons (lambda () (resolve-config (list :models "x"))) "BasicCompactionConfig: unknown key")
              (cons (lambda () (resolve-config (list :threshold-rato 0.5))) "BasicCompactionConfig: unknown key"))))
    ;; Every refusal is this package's own condition, and its report names the
    ;; documented fragment.
    (dolist (entry bad)
      (let ((condition (signalled-condition (car entry))))
        (is (typep condition 'compaction-basic-error))
        (is (search (cdr entry) (and condition (princ-to-string condition)))))))

  (let ((invalid (resolve-target-policy (resolve-config (list :threshold-ratio 0.5 :retain-tokens 500
                                                                 :headroom-tokens 10))
                                        (list :provider +model+ :model +model+))))
    ;; A large window and a small headroom reach the retention check rather than
    ;; the budget checks the 0.2.1 formula performs first.
    (is (signalled-with "less than threshold"
                        (lambda () (resolve-compact-spec invalid 1000 0))))
    (is (signalled-with "positive integer" (lambda () (resolve-compact-spec invalid 1.5))))
    (is (signalled-with "positive integer" (lambda () (resolve-compact-spec invalid 0))))))

(test validate-config-answers-issues-for-the-plugin-slot
  (multiple-value-bind (value issues) (validate-config (list :threshold-ratio 0.5))
    (is (not (null value)))
    (is (null issues))
    (is (= 0.5 (resolved-config-threshold-ratio value))))
  (multiple-value-bind (value issues) (validate-config (list :threshold-rato 0.5))
    (is (null value))
    (is (= 1 (length issues)))
    (is (search "unknown key" (car (first issues))))))
(test the-pressure-threshold-is-capped-by-the-budget-left-after-reservations
  ;; 0.2.1: pressure is min(window × ratio, window − reserved − headroom), and the
  ;; retention budget scales the message budget before headroom is deducted.
  (let* ((config (resolve-config (list :threshold-ratio 0.8 :headroom-tokens 100
                                       :retain-ratio 0.2)))
         (policy (resolve-target-policy config (list :provider "p" :model "m"))))
    ;; Window fraction wins: 10000 × 0.8 = 8000 < 10000 − 500 − 100.
    (let ((spec (resolve-compact-spec policy 10000 500)))
      (is (= 8000 (resolved-compact-spec-threshold-tokens spec)))
      (is (= 1900 (resolved-compact-spec-retain-tokens spec))))
    ;; Remaining budget wins: 10000 × 0.99 = 9900 > 10000 − 2000 − 100.
    (let* ((config (resolve-config (list :threshold-ratio 0.99 :headroom-tokens 100
                                         :retain-ratio 0.2)))
           (policy (resolve-target-policy config (list :provider "p" :model "m")))
           (spec (resolve-compact-spec policy 10000 2000)))
      (is (= 7900 (resolved-compact-spec-threshold-tokens spec))))))

(test the-pressure-budgets-refuse-an-unusable-window
  (let* ((config (resolve-config (list :headroom-tokens 1000)))
         (policy (resolve-target-policy config (list :provider "p" :model "m"))))
    ;; The reservation consumes the whole window.
    (is (signalled-with "leaving no message budget"
                        (lambda () (resolve-compact-spec policy 1000 1000))))
    (is (signalled-with "non-negative integer"
                        (lambda () (resolve-compact-spec policy 10000 -1))))
    ;; The headroom consumes what the reservation left.
    (is (signalled-with "leaving no pressure budget"
                        (lambda () (resolve-compact-spec policy 1000 100))))))
