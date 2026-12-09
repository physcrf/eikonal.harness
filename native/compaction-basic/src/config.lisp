;;;; config.lisp --- load-time validation and routed-model policy resolution
;;;;
;;;; Port of `compaction-basic/src/config.ts'.  The original validates by hand —
;;;; not through a schema — so the same hand-written checks live here: the
;;;; public key set, the shared policy fields, the retention conflict, the
;;;; summarization pair, and the exact-target override table.  `resolveConfig'
;;;; validates and resolves a raw plugin config, `resolveTargetPolicy' merges the
;;;; exact override over the validated defaults, and `resolveCompactSpec' scales
;;;; one routed policy into concrete token budgets for its model capacity.
;;;;
;;;; Shapes:
;;;;
;;;;   one raw config       a plist over the keys below, camelCase upstream and
;;;;                        kebab-case keywords here
;;;;   :model-policies      a vector of policy records
;;;;   one policy record    (:provider TEXT :model TEXT [policy fields ...])
;;;;
;;;; Differences from the original:
;;;;
;;;;   Hand validation returns issues through VALIDATE-CONFIG
;;;;     `resolveConfig' throws, which is what a direct caller sees.  The service
;;;;     declares its CONFIG schema, so the plugin's config slot is VALIDATE-CONFIG,
;;;;     which catches this package's conditions and answers `(VALUES NIL ISSUES)'
;;;;     the way `schema-validate' answers for every other ported
;;;;     plugin; identity-returning on success.
;;;;   A key is a keyword, and the report lowercases its name
;;;;     `Object.keys' yields camelCase strings; the port's keys are keywords, so
;;;;     the unknown-key report prints `(string-downcase (symbol-name key))' and a
;;;;     misspelling such as `:threshold-rato' renders `threshold-rato' where the
;;;;     original rendered `thresholdRato'.  The check itself is the same.
;;;;   A JavaScript integer is a CL integer, not a float
;;;;     `Number.isInteger(1.0)' is true; an integer spelled `1.0' is a float here
;;;;     and is refused.  Every value that reaches these checks from the wire is
;;;;     an integer in both.
;;;;   A record is a plist, and an array a general vector
;;;;     `isUnknownRecord' and `Array.isArray' have their EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD
;;;;     counterparts, spelled here.
;;;;   `deepFreeze' is the identity
;;;;     See EIKONAL.HARNESS.UTIL.VALUES.

(in-package #:eikonal.harness.native.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; Defaults and the public key sets
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-threshold-ratio+ 0.8
  :test #'equalp
  :documentation "Default request-pressure fraction for every routed model.")

(alexandria:define-constant +default-retain-ratio+ 0.16
  :test #'equalp
  :documentation "Default verbatim-tail fraction for every routed model.")

(alexandria:define-constant +default-headroom-tokens+ 65536
  :test #'equalp
  :documentation "Default headroom reserved above the pressure threshold.

It is also the default request `maxTokens' when nothing states one, which is why
the old `maxTokens' default (8192) is gone: upstream 0.2.1 made the two the same
number and treats the retention budget as the message budget's fraction.")

(alexandria:define-constant +policy-config-keys+ '(:threshold-ratio :headroom-tokens :retain-ratio :retain-tokens
    :summarization-provider :summarization-model :max-tokens
    :compaction-retries :max-overflow-retries)
  :test #'equalp
  :documentation "Fields shared by top-level defaults and exact-target overrides.")

(defparameter +basic-compact-config-keys+
  (append +policy-config-keys+ '(:model-policies :auto))
  "Complete public top-level configuration key set.")

(defparameter +model-policy-keys+
  (append '(:provider :model) +policy-config-keys+)
  "Complete exact-target override key set.")

;;; ---------------------------------------------------------------------------
;;; Reading a raw plist
;;; ---------------------------------------------------------------------------

(defun %plist-keys (plist)
  "The keys PLIST states, in order.  Reads keys rather than values, so a stated
key holding NIL is still seen."
  (loop for tail = plist then (cddr tail)
        while (consp tail)
        collect (car tail)))

(defun %key-present-p (plist key)
  "Whether PLIST states KEY, which is what the original reads off `undefined'."
  (and (member key (%plist-keys plist)) t))

(defun %record-p (value)
  "Whether VALUE is a plist, which is what this port spells a JSON object with.

A non-empty proper even-length list qualifies.  NIL is false rather than the empty
object — that is EIKONAL.HARNESS.UTIL.JSON's keyword — and a general vector is a JSON array, so
both are refused along with every scalar."
  (and (consp value)
       (loop for tail = value then (cddr tail)
             do (cond ((null tail) (return t))
                      ((not (consp tail)) (return nil))
                      ((not (consp (cdr tail))) (return nil))))))

(defun %array-p (value)
  "Whether VALUE is a general vector, which is what this port spells a JSON array
with.  A string and a bit-vector are each their own JSON spelling, so neither is."
  (and (vectorp value) (eq (array-element-type value) t)))

;;; ---------------------------------------------------------------------------
;;; Primitive assertions
;;; ---------------------------------------------------------------------------

(defun %finite-real-p (value)
  "Whether VALUE is a real number that is neither NaN nor infinite."
  (and (realp value)
       (not (and (floatp value)
                 (or (sb-ext:float-nan-p value)
                     (sb-ext:float-infinity-p value))))))

(defun %ratio-p (value)
  "Whether VALUE is a number in the interval (0, 1]."
  (and (%finite-real-p value) (> value 0) (<= value 1)))

(defun %positive-integer-p (value)
  "Whether VALUE is a positive integer."
  (and (integerp value) (plusp value)))

(defun %non-negative-integer-p (value)
  "Whether VALUE is a non-negative integer."
  (and (integerp value) (>= value 0)))

(defun %non-empty-string-p (value)
  "Whether VALUE is a non-empty string."
  (and (stringp value) (plusp (length value))))

(defun %assert-ratio (name value)
  "Refuse VALUE unless it is a number in (0, 1]."
  (unless (%ratio-p value)
    (error 'config-ratio-error :name name :value value)))

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is a positive integer."
  (unless (%positive-integer-p value)
    (error 'config-positive-integer-error :name name :value value)))

(defun %assert-non-negative-integer (name value)
  "Refuse VALUE unless it is a non-negative integer."
  (unless (%non-negative-integer-p value)
    (error 'config-non-negative-integer-error :name name :value value)))

(defun %assert-provider (name value)
  "Refuse VALUE unless it is a non-empty string, as an exact-target provider."
  (unless (%non-empty-string-p value)
    (error 'config-provider-error :name name)))

(defun %assert-model-id (name value)
  "Refuse VALUE unless it is a non-empty string, as an exact-target model id."
  (unless (%non-empty-string-p value)
    (error 'config-model-error :name name)))

;;; ---------------------------------------------------------------------------
;;; Whole-record validation
;;; ---------------------------------------------------------------------------

(defun validate-keys (config keys name)
  "Refuse CONFIG for any key outside KEYS, before a default could hide it."
  (dolist (key (%plist-keys config))
    (unless (member key keys)
      (error 'config-unknown-key-error :name name :key key))))

(defun validate-policy (config name)
  "Validate the fields common to defaults and exact-target partial overrides."
  (let ((threshold-present (%key-present-p config :threshold-ratio))
        (retain-ratio-present (%key-present-p config :retain-ratio))
        (retain-tokens-present (%key-present-p config :retain-tokens)))
    (when threshold-present
      (%assert-ratio (format nil "~a.thresholdRatio" name) (getf config :threshold-ratio)))
    (when retain-ratio-present
      (%assert-ratio (format nil "~a.retainRatio" name) (getf config :retain-ratio)))
    (when retain-tokens-present
      (%assert-non-negative-integer (format nil "~a.retainTokens" name)
                                    (getf config :retain-tokens)))
    (when (and retain-ratio-present retain-tokens-present)
      (error 'config-retention-exclusive-error :name name))
    (when (%key-present-p config :headroom-tokens)
      (%assert-positive-integer (format nil "~a.headroomTokens" name)
                                (getf config :headroom-tokens)))
    (when (%key-present-p config :max-tokens)
      (%assert-positive-integer (format nil "~a.maxTokens" name) (getf config :max-tokens)))
    (when (%key-present-p config :compaction-retries)
      (%assert-non-negative-integer (format nil "~a.compactionRetries" name)
                                    (getf config :compaction-retries)))
    (when (%key-present-p config :max-overflow-retries)
      (%assert-non-negative-integer (format nil "~a.maxOverflowRetries" name)
                                    (getf config :max-overflow-retries))))
  (validate-summarization-pair config name))

(defun validate-summarization-pair (config name)
  "Require one scope to omit, clear, or replace the summarization target as a pair."
  (let ((provider-present (%key-present-p config :summarization-provider))
        (model-present (%key-present-p config :summarization-model)))
    (when (and provider-present (not (stringp (getf config :summarization-provider))))
      (error 'config-summarization-provider-type-error :name name))
    (when (and model-present (not (stringp (getf config :summarization-model))))
      (error 'config-summarization-model-type-error :name name))
    (when (and (not provider-present) (not model-present))
      (return-from validate-summarization-pair nil))
    (unless (and provider-present model-present
                 (eq (zerop (length (getf config :summarization-provider)))
                     (zerop (length (getf config :summarization-model)))))
      (error 'config-summarization-pair-error :name name)))
  nil)

(defun assert-model-policy (source name)
  "Validate one untrusted exact-target override and narrow its public shape."
  (unless (%record-p source)
    (error 'config-model-policy-shape-error :name name))
  (validate-keys source +model-policy-keys+ name)
  (%assert-provider (format nil "~a.provider" name) (getf source :provider))
  (%assert-model-id (format nil "~a.model" name) (getf source :model))
  (validate-policy source name))

(defun resolve-model-policies (configured configured-present-p)
  "Validate, detach, and reject duplicate exact-target policies.

CONFIGURED is the raw value — a general vector, which is how this port spells a
JSON array.  A non-empty LIST is accepted as well, because VALIDATE-CONFIG answers
this function's own output as the service's config and the constructor resolves
that once more; by then the policies are a list, so a config has to survive
RESOLVE-CONFIG twice.  An explicitly stated NIL is still refused, which is
upstream's `Array.isArray(null)'."
  (unless configured-present-p
    (return-from resolve-model-policies '()))
  (let ((sources (cond ((%array-p configured) (coerce configured 'list))
                       ((consp configured) configured)
                       (t (error 'config-model-policies-type-error)))))
    (let ((seen (make-hash-table :test #'equal))
          (policies '()))
      (loop for source in sources
            for index from 0
            do (let ((name (format nil "BasicCompactionConfig: modelPolicies[~d]" index)))
                 (assert-model-policy source name)
                 (let ((key (format nil "~a~c~a"
                                    (getf source :provider) #\Nul (getf source :model))))
                   (when (gethash key seen)
                     (error 'config-duplicate-model-policy-error
                            :provider (getf source :provider)
                            :model (getf source :model)))
                   (setf (gethash key seen) t)
                   (push (copy-list source) policies))))
      (nreverse policies))))

;;; ---------------------------------------------------------------------------
;;; Retention resolution
;;; ---------------------------------------------------------------------------

(defun resolve-retention (config fallback)
  "Choose an explicit retention form or inherit the already-resolved FALLBACK."
  (cond ((%key-present-p config :retain-tokens) (list :retain-tokens (getf config :retain-tokens)))
        ((%key-present-p config :retain-ratio) (list :retain-ratio (getf config :retain-ratio)))
        (t fallback)))

(defun validate-ratio-retention (threshold-ratio retention name)
  "Reject a capacity-independent retention conflict."
  (let ((retain-ratio (getf retention :retain-ratio)))
    (when (and (%key-present-p retention :retain-ratio) (>= retain-ratio threshold-ratio))
      (error 'config-retention-ratio-error
             :name name :retain-ratio retain-ratio :threshold-ratio threshold-ratio)))
  nil)

;;; ---------------------------------------------------------------------------
;;; resolveConfig
;;; ---------------------------------------------------------------------------

(defun resolve-config (&optional config)
  "Resolve and validate service defaults plus exact-target partial overrides.

CONFIG is untrusted plugin configuration; an absent one is the empty record.
Answers detached defaults and validated exact-target overrides, or signals a
condition from errors.lisp.  See VALIDATE-CONFIG for the plugin's config slot."
  (let ((config config))
    (validate-keys config +basic-compact-config-keys+ "BasicCompactionConfig")
    (validate-policy config "BasicCompactionConfig")
    (when (and (%key-present-p config :auto)
               (not (or (eq (getf config :auto) t) (null (getf config :auto)))))
      (error 'config-auto-type-error :name "BasicCompactionConfig"))
    (let* ((threshold-ratio (if (%key-present-p config :threshold-ratio)
                                (getf config :threshold-ratio)
                                +default-threshold-ratio+))
           (retention (resolve-retention config (list :retain-ratio +default-retain-ratio+)))
           (headroom-tokens (if (%key-present-p config :headroom-tokens)
                                (getf config :headroom-tokens)
                                +default-headroom-tokens+))
           (max-tokens (if (%key-present-p config :max-tokens)
                           (getf config :max-tokens)
                           ;; The old name stays an alias: `maxTokens` defaults to
                           ;; the headroom when it states nothing itself.
                           headroom-tokens)))
      (%assert-positive-integer "BasicCompactionConfig.maxTokens (explicit or from headroomTokens)"
                                max-tokens)
      (validate-ratio-retention threshold-ratio retention "BasicCompactionConfig")
      (let ((model-policies (resolve-model-policies
                             (getf config :model-policies)
                             (%key-present-p config :model-policies))))
        (loop for policy in model-policies
              for index from 0
              do (when (and (not (%key-present-p policy :max-tokens))
                            (not (%key-present-p config :max-tokens))
                            (%key-present-p policy :headroom-tokens))
                   (setf (getf policy :max-tokens) (getf policy :headroom-tokens)))
                 (%assert-positive-integer
                  (format nil "BasicCompactionConfig: modelPolicies[~d].maxTokens (explicit or from headroomTokens)"
                          index)
                  (or (getf policy :max-tokens) max-tokens))
                 (validate-ratio-retention
                  (if (%key-present-p policy :threshold-ratio)
                      (getf policy :threshold-ratio)
                      threshold-ratio)
                  (resolve-retention policy retention)
                  (format nil "BasicCompactionConfig: modelPolicies[~d]" index)))
        (deep-freeze
         (append (list :threshold-ratio threshold-ratio
                       :headroom-tokens headroom-tokens)
                 retention
                 (list :summarization-provider
                       (if (%key-present-p config :summarization-provider)
                           (getf config :summarization-provider)
                           "")
                       :summarization-model
                       (if (%key-present-p config :summarization-model)
                           (getf config :summarization-model)
                           "")
                       :max-tokens max-tokens
                       :compaction-retries
                       (if (%key-present-p config :compaction-retries)
                           (getf config :compaction-retries)
                           1)
                       :max-overflow-retries
                       (if (%key-present-p config :max-overflow-retries)
                           (getf config :max-overflow-retries)
                           1)

                       ;; An empty policy list is rendered as the empty vector,
                       ;; not NIL: the validator returns this plist as the
                       ;; service's config and the constructor resolves it a
                       ;; second time, so a NIL here would be read back as a
                       ;; stated non-array and refused.  A resolved config has to
                       ;; be one RESOLVE-CONFIG accepts again, which is what the
                       ;; whole-tree driver mount found.
                       :auto
                       (if (%key-present-p config :auto)
                           (getf config :auto)
                           t))
                 ;; Stated only when there are policies, so the resolved
                 ;; config is one RESOLVE-CONFIG accepts again: the validator
                 ;; returns this plist as the service's config and the
                 ;; constructor resolves it a second time, and an empty list
                 ;; stated as NIL would be read back as a stated non-array.
                 (when model-policies
                   (list :model-policies model-policies))))))))

(defun validate-config (config)
  "Validate CONFIG for the service's CONFIG slot.

Answers `(VALUES RESOLVED NIL)' on success, or `(VALUES NIL ISSUES)' with one
`(MESSAGE PATH)' issue when this package's own validation refuses CONFIG — the
shape the configuration seam expects, so the service's config slot accepts it
unchanged."
  (handler-case (values (resolve-config config) nil)
    (compaction-basic-error (condition)
      (values nil (list (list (princ-to-string condition) nil))))))

;;; ---------------------------------------------------------------------------
;;; resolveTargetPolicy
;;; ---------------------------------------------------------------------------

(defun %override-value (override config key)
  "OVERRIDE's KEY when it states it, otherwise CONFIG's — the original's `??'."
  (if (and override (%key-present-p override key))
      (getf override key)
      (getf config key)))

(defun resolve-target-policy (config target)
  "Merge the exact provider/model override over the validated default policy.

CONFIG is a resolved config and TARGET the exact `(:provider ... :model ...)'
route to match.  Answers a detached policy before model-capacity scaling."
  (let* ((override (find-if (lambda (policy)
                              (and (equal (getf policy :provider) (getf target :provider))
                                   (equal (getf policy :model) (getf target :model))))
                            (getf config :model-policies)))
         (inherited-retention (if (%key-present-p config :retain-tokens)
                                  (list :retain-tokens (getf config :retain-tokens))
                                  (list :retain-ratio (getf config :retain-ratio)))))
    (deep-freeze
     (append (list :target (list :provider (getf target :provider)
                                 :model (getf target :model))
                   :threshold-ratio (%override-value override config :threshold-ratio)
                   :headroom-tokens (%override-value override config :headroom-tokens))
             (resolve-retention override inherited-retention)
             (list :summarization-provider (%override-value override config :summarization-provider)
                   :summarization-model (%override-value override config :summarization-model)
                   :max-tokens (%override-value override config :max-tokens)
                   :compaction-retries (%override-value override config :compaction-retries)
                   :max-overflow-retries (%override-value override config :max-overflow-retries))))))

;;; ---------------------------------------------------------------------------
;;; resolveCompactSpec
;;; ---------------------------------------------------------------------------

(defun resolve-compact-spec (policy context-window &optional (reserved-completion-tokens 0))
  "Scale one routed POLICY into concrete token budgets for its model capacity.

POLICY is a resolved target policy, CONTEXT-WINDOW the positive adapter-owned
capacity for that target, and RESERVED-COMPLETION-TOKENS the output tokens one
routed request reserves (non-negative).  Pressure is capped by both the window
fraction and the capacity remaining after the reservation plus compaction
headroom; retention scales the message budget before headroom is deducted.
Answers detached pressure and retention budgets, or a TARGET-PRESSURE-CONFIG-ERROR
when any budget or the merged retention is unusable."
  (let* ((target (getf policy :target))
         (provider (getf target :provider))
         (model (getf target :model))
         (target-key (format nil "~a/~a" provider model)))
    (unless (%positive-integer-p context-window)
      (error 'target-pressure-config-error
             :target-key target-key
             :message (format nil "BasicCompactionConfig: contextWindow (~a) must be a positive integer"
                              context-window)))
    (unless (and (integerp reserved-completion-tokens)
                 (not (minusp reserved-completion-tokens)))
      (error 'target-pressure-config-error
             :target-key target-key
             :message (format nil "BasicCompactionConfig: reservedCompletionTokens (~a) must be a non-negative integer"
                              reserved-completion-tokens)))
    (let* ((message-budget (- context-window reserved-completion-tokens))
           (raw-headroom (getf policy :headroom-tokens))
           ;; A 64K-window model meets the shipped 65536 default headroom as the
           ;; whole window, and the formula then refuses a pressure budget.  Only
           ;; the DEFAULT is clamped (to half the message budget); a deployment
           ;; that states the value explicitly still fails loudly, because that
           ;; is a deliberate configuration this code must not silently undo.
           (headroom (if (and (= raw-headroom +default-headroom-tokens+)
                              (>= raw-headroom message-budget))
                         (max 1 (floor message-budget 2))
                         raw-headroom))
           (pressure-budget (- message-budget headroom)))
      (when (<= message-budget 0)
        (error 'target-pressure-config-error
               :target-key target-key
               :message (format nil
                                "compaction-basic: ~a reserves ~a completion tokens of its ~a-token context window, leaving no message budget; configure the adapter model's contextWindow above the effective request maxTokens"
                                target-key reserved-completion-tokens context-window)))
      (when (<= pressure-budget 0)
        (error 'target-pressure-config-error
               :target-key target-key
               :message (format nil
                                "compaction-basic: ~a reserves ~a completion tokens and ~a headroom tokens of its ~a-token context window, leaving no pressure budget; reduce the effective request maxTokens or compaction headroomTokens, or configure a larger adapter model contextWindow"
                                target-key reserved-completion-tokens headroom context-window)))
      (let* ((threshold-tokens (floor (min (* context-window (getf policy :threshold-ratio))
                                           pressure-budget)))
             (retain-tokens (if (%key-present-p policy :retain-tokens)
                                (getf policy :retain-tokens)
                                (floor (* message-budget (getf policy :retain-ratio))))))
        (when (>= retain-tokens threshold-tokens)
          (error 'target-pressure-config-error
                 :target-key target-key
                 :message (format nil "BasicCompactionConfig: ~a/~a retainTokens (~a) must be less than threshold tokens ~a"
                                  provider model retain-tokens threshold-tokens)))
        (deep-freeze
         (list :target (copy-list target)
               :context-window context-window
               :threshold-ratio (getf policy :threshold-ratio)
               :threshold-tokens threshold-tokens
               :retain-tokens retain-tokens
               :summarization-provider (getf policy :summarization-provider)
               :summarization-model (getf policy :summarization-model)
               :max-tokens (getf policy :max-tokens)
               :compaction-retries (getf policy :compaction-retries)
               :max-overflow-retries (getf policy :max-overflow-retries)))))))
