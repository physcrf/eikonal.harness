;;;; types.lisp --- the resolved shapes crossing the backend
;;;;
;;;; Port of `compaction-basic/src/types.ts'.  The original is a module of types:
;;;; `CompactionPolicyConfig' and `BasicCompactionConfig' are the untrusted input
;;;; shapes, and `ResolvedConfig', `ResolvedRetention', `ResolvedTargetPolicy',
;;;; and `ResolvedCompactSpec' are the validated shapes the rest of the package
;;;; reads.  A TypeScript interface has no runtime presence, so the resolved ones
;;;; are plists here and the readers below are what a caller uses in place of the
;;;; original's property reads.  The input shapes are recorded in config.lisp's
;;;; header rather than spelled as classes, because they are validated by hand.
;;;;
;;;; The shapes, spelled once (keyword keys, camelCase upstream):
;;;;
;;;;   one resolved config        (:threshold-ratio N
;;;;                                either :retain-ratio N or :retain-tokens N
;;;;                                :summarization-provider TEXT
;;;;                                :summarization-model TEXT
;;;;                                :max-tokens N :compaction-retries N
;;;;                                :max-overflow-retries N
;;;;                                :model-policies (POLICY ...) :auto BOOL)
;;;;   one resolved target policy  the same fields, plus
;;;;                                (:target (:provider TEXT :model TEXT))
;;;;   one resolved compact spec   the target policy's fields minus the retention
;;;;                                form, plus (:context-window N
;;;;                                           :threshold-tokens N
;;;;                                           :retain-tokens N)
;;;;
;;;; Differences from the original:
;;;;
;;;;   The shapes are plists with named readers
;;;;     A plain-data shape is what a plist carries, so each member has a reader
;;;;     here in place of the original's property read; keyword keys rather than
;;;;     the wire's camelCase strings, because nothing serializes one as JSON.
;;;;   The retention union is a key that is present or absent
;;;;     `ResolvedRetention' is a discriminated union of two object shapes.  A
;;;;     plist states exactly one of `:retain-ratio' and `:retain-tokens'; the
;;;;     reader of the other answers NIL, which is the original's `undefined'.
;;;;   `deepFreeze' is the identity
;;;;     See EIKONAL.HARNESS.UTIL.VALUES; the calls are kept where the original makes them,
;;;;     because each names a contract — a resolved config shared by many readers
;;;;     — that the port states and cannot enforce.

(in-package #:eikonal.harness.compaction.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; One resolved config
;;; ---------------------------------------------------------------------------

(defun resolved-config-threshold-ratio (config)
  "The pressure fraction CONFIG compacts at."
  (getf config :threshold-ratio))

(defun resolved-config-retain-ratio (config)
  "CONFIG's verbatim-tail fraction, or NIL when it retained an absolute budget."
  (getf config :retain-ratio))

(defun resolved-config-retain-tokens (config)
  "CONFIG's absolute recent-context budget, or NIL when it retained a fraction."
  (getf config :retain-tokens))

(defun resolved-config-summarization-provider (config)
  "The summary provider CONFIG names, empty to inherit the conversation target."
  (getf config :summarization-provider))

(defun resolved-config-summarization-model (config)
  "The summary model CONFIG names, empty to inherit the conversation target."
  (getf config :summarization-model))

(defun resolved-config-max-tokens (config)
  "CONFIG's effective request maxTokens.

It is the output reservation one routed request declares, and the 0.2.1 headroom
alias when nothing states it."
  (getf config :max-tokens))

(defun resolved-config-headroom-tokens (config)
  "CONFIG's compaction headroom above the pressure threshold."
  (getf config :headroom-tokens))

(defun resolved-config-compaction-retries (config)
  "CONFIG's extra attempts after the first compaction."
  (getf config :compaction-retries))

(defun resolved-config-max-overflow-retries (config)
  "CONFIG's maximum retries after a canonical context overflow."
  (getf config :max-overflow-retries))

(defun resolved-config-model-policies (config)
  "CONFIG's validated exact-target overrides, in configured order."
  (getf config :model-policies))

(defun resolved-config-auto (config)
  "Whether CONFIG installs the automatic step-boundary and overflow listeners."
  (getf config :auto))

;;; ---------------------------------------------------------------------------
;;; One resolved target policy
;;; ---------------------------------------------------------------------------

(defun resolved-target-policy-target (policy)
  "The exact `(:provider ... :model ...)' route POLICY was merged for."
  (getf policy :target))

(defun resolved-target-policy-threshold-ratio (policy)
  "POLICY's pressure fraction."
  (getf policy :threshold-ratio))

(defun resolved-target-policy-retain-ratio (policy)
  "POLICY's retention fraction, or NIL when it retained an absolute budget."
  (getf policy :retain-ratio))

(defun resolved-target-policy-retain-tokens (policy)
  "POLICY's absolute retention budget, or NIL when it retained a fraction."
  (getf policy :retain-tokens))

(defun resolved-target-policy-summarization-provider (policy)
  "POLICY's summary provider."
  (getf policy :summarization-provider))

(defun resolved-target-policy-summarization-model (policy)
  "POLICY's summary model."
  (getf policy :summarization-model))

(defun resolved-target-policy-max-tokens (policy)
  "POLICY's provider generation cap for summarization."
  (getf policy :max-tokens))

(defun resolved-target-policy-compaction-retries (policy)
  "POLICY's extra attempts after the first compaction."
  (getf policy :compaction-retries))

(defun resolved-target-policy-max-overflow-retries (policy)
  "POLICY's maximum retries after a canonical context overflow."
  (getf policy :max-overflow-retries))

;;; ---------------------------------------------------------------------------
;;; One resolved compact spec
;;; ---------------------------------------------------------------------------

(defun resolved-compact-spec-target (spec)
  "The exact route SPEC was scaled for."
  (getf spec :target))

(defun resolved-compact-spec-context-window (spec)
  "SPEC's adapter-owned model capacity."
  (getf spec :context-window))

(defun resolved-compact-spec-threshold-ratio (spec)
  "SPEC's pressure fraction."
  (getf spec :threshold-ratio))

(defun resolved-compact-spec-threshold-tokens (spec)
  "SPEC's pressure threshold in tokens."
  (getf spec :threshold-tokens))

(defun resolved-compact-spec-retain-tokens (spec)
  "SPEC's verbatim-tail budget in tokens."
  (getf spec :retain-tokens))

(defun resolved-compact-spec-summarization-provider (spec)
  "SPEC's summary provider."
  (getf spec :summarization-provider))

(defun resolved-compact-spec-summarization-model (spec)
  "SPEC's summary model."
  (getf spec :summarization-model))

(defun resolved-compact-spec-max-tokens (spec)
  "SPEC's provider generation cap for summarization."
  (getf spec :max-tokens))

(defun resolved-compact-spec-compaction-retries (spec)
  "SPEC's extra attempts after the first compaction."
  (getf spec :compaction-retries))

(defun resolved-compact-spec-max-overflow-retries (spec)
  "SPEC's maximum retries after a canonical context overflow."
  (getf spec :max-overflow-retries))
