;;;; config.lisp --- plugin configuration and the one explicit resolution step
;;;;
;;;; Port of `config.ts`.  The composition entry is a DEFCONFIG object; its
;;;; native projection is both the settings section and the activation-time
;;;; check, so the bounds, the nested catalog, and the retry policy are declared
;;;; once.  The per-request resolver judges every default and bound again,
;;;; because a settings snapshot can change any of them at its first use.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The timer ceiling is gone
;;;;     The schema bounds `streamIdleTimeoutMs` and `filesApiTimeoutMs` by
;;;;     MAX_TIMER_DELAY_MS, which exists only because Node's `setTimeout`
;;;;     silently clamps a larger value to one millisecond.  EIKONAL.HARNESS.UTIL.TIMEOUT
;;;;     dropped that constant and EIKONAL.HARNESS.LLM.LLM's retry policy dropped its use,
;;;;     so the bound here is a positive finite number and nothing else.
;;;;
;;;;   Modes and tags are keywords
;;;;     `protocol: 'messages'` is `:MESSAGES`, `thinking: 'enabled'` is
;;;;     `:ENABLED`, and `systemPromptUpdate: 'in-history'` is `:IN-HISTORY`,
;;;;     which is how this port spells every closed union tag.
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `maxRequestFilesBytes` is `:MAX-REQUEST-FILES-BYTES`, and the catalog's
;;;;     `imagePixelBudget` is `:IMAGE-PIXEL-BUDGET`.
;;;;
;;;;   The endpoint is validated by hand
;;;;     `new URL(baseURL)` is asked whether the Messages root is an HTTP(S) root
;;;;     with no credentials, query, or fragment.  This port has no URL parser,
;;;;     so the authority is read by hand and the query and fragment are refused
;;;;     when they carry anything; the original asks whether the parsed query and
;;;;     fragment are empty, so a bare trailing `?` passes there and is refused
;;;;     here.  A configured root is not adversarial input and the two agree on
;;;;     every URL that names an endpoint.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; Bounds
;;; ---------------------------------------------------------------------------

(defun %safe-integer-p (value)
  "Whether VALUE is an integer a JavaScript reader represents exactly."
  (and (integerp value) (<= (abs value) +max-safe-integer+)))

(defun %positive-safe-integer-p (value)
  "Whether VALUE is a positive integer a JavaScript reader represents exactly."
  (and (%safe-integer-p value) (plusp value)))

(defun %finite-real-p (value)
  "Whether VALUE is a real number the original's `Number.isFinite` admits.

A ratio is finite here and has no JavaScript counterpart at all, so it is
admitted: the callers use the test to reject a nonsensical duration, not to prove
a JSON spelling."
  (or (rationalp value)
      (and (floatp value)
           (not (or (sb-ext:float-infinity-p value)
                    (sb-ext:float-nan-p value))))))

(defun %positive-finite-p (value)
  "Whether VALUE is a positive finite real.

This is the original's `Number.MIN_VALUE` lower bound and its dropped
MAX_TIMER_DELAY_MS upper bound at once; see the file header."
  (and (%finite-real-p value) (plusp value)))

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +public-base-url+ "https://api.deepseek.com"
  :test #'equalp
  :documentation "Public API default; the internal endpoint comes from $DEEPSEEK_BASE_URL.")

(alexandria:define-constant +messages-base-url+ "https://api.deepseek.com/anthropic"
  :test #'equalp
  :documentation "Official Messages protocol root.")

(alexandria:define-constant +base-url-env+ "DEEPSEEK_BASE_URL"
  :test #'equalp
  :documentation "Environment variable naming this provider's endpoint.")

(alexandria:define-constant +default-api-key-env+ "DEEPSEEK_API_KEY"
  :test #'equalp
  :documentation "Credential reference resolved per request when the configuration states none.")

(defparameter +model-modalities+ #(:text :image)
  "The input modalities a catalog entry may declare.")

(defparameter +protocols+ #(:chat-completions :messages)
  "The wire implementations this adapter supports; Responses is not implemented.")

(defparameter +thinking-modes+ #(:enabled :disabled)
  "The deployment thinking policies a configuration may state.")

(defparameter +reasoning-efforts+ #("off" "low" "high" "max")
  "The thinking efforts a configuration or a request may name.

These are strings rather than keywords because EIKONAL.HARNESS.LLM.LLM declares them so: its
exact-model validator requires a string effort id and its call-config resolver
compares a request's effort against those ids with EQUAL.  The thinking policy
above stays a keyword, because no other package names it.")

(defparameter +catalog-model-schema+
  (schema-object
   (list :id (schema-required (schema-string))
         :name (schema-string)
         :description (schema-string)
         :context-window (schema-min (schema-step (schema-number) 1) 1)
         :max-tokens (schema-min (schema-step (schema-number) 1) 1)
         :input-modalities
         (schema-default
          (schema-min
           (schema-array
            (schema-union (map 'list #'schema-const +model-modalities+)))
           1)
          #(:text))
         :image-pixel-budget
         (schema-union
          (list (schema-min (schema-step (schema-number) 1) 1)
                (schema-const :low)))
         :image-max-bytes (schema-min (schema-step (schema-number) 1) 1)
         :system-prompt-update (schema-const :in-history)))
  "One optional model entry advertised by the direct-fetch adapter.")

;;; The composition entry is a DEFCONFIG object.  Its native projection is the
;;; settings section and the activation-time check, so the bounds, the nested
;;; catalog, and the retry policy are declared once beside the typed fields.
;;; :FETCH is accepted from the composition entry but is not a settings field,
;;; so :SCHEMA :NONE keeps it out of the native projection.

(defconfig llm-deepseek-config
  ((protocol
    :type (:member :chat-completions :messages)
    :default :messages
    :documentation "The wire protocol the provider speaks.")
   (api-key-env
    :type :string
    :default "DEEPSEEK_API_KEY"
    :schema (schema-default
             (schema-role (schema-string) :credential-ref)
             +default-api-key-env+)
    :documentation "The credential reference resolved per request.")
   (base-url
    :type :string
    :documentation "The API root, or NIL for the environment or protocol default.")
   (thinking
    :type (:member :enabled :disabled)
    :documentation "The deployment thinking policy, or NIL for the provider default.")
   (reasoning-effort
    :type (:member "off" "low" "high" "max")
    :documentation "The deployment reasoning effort, or NIL for the provider default.")
   (max-tokens
    :type :number
    :default 256000
    :schema (schema-default
             (schema-max
              (schema-min (schema-step (schema-number) 1) 1)
              +max-safe-integer+)
             +default-max-tokens+)
    :documentation "The per-request output-token cap.")
   (default-context-window
    :type :number
    :default 1000000
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-context-window+)
    :documentation "The context-window capacity when the model does not state one.")
   (models
    :type t
    :schema (schema-default (schema-array +catalog-model-schema+) +default-models+)
    :documentation "The advisory model catalog, or NIL for the shipped catalog.")
   (stream-idle-timeout-ms
    :type :number
    :default 300000
    :schema (schema-default
             (schema-min (schema-number) 5d-324)
             +default-stream-idle-timeout-ms+)
    :documentation "The maximum idle interval of an outstanding stream read.")
   (max-request-files-bytes
    :type :number
    :default 134217728
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-max-request-files-bytes+)
    :documentation "The request file byte budget.")
   (max-inline-request-image-bytes
    :type :number
    :default 20971520
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-max-inline-request-image-bytes+)
    :documentation "The inline image byte budget after Files API fallback.")
   (max-images-per-request
    :type :number
    :default 600
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-max-images-per-request+)
    :documentation "The per-request image count cap.")
   (image-offload-byte-quantum
    :type :number
    :default 67108864
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-image-offload-byte-quantum+)
    :documentation "The deterministic raw-byte removal step.")
   (inline-image-offload-byte-quantum
    :type :number
    :default 10485760
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-inline-image-offload-byte-quantum+)
    :documentation "The deterministic base64-byte removal step.")
   (image-offload-count-quantum
    :type :number
    :default 20
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-image-offload-count-quantum+)
    :documentation "The deterministic image-count removal step.")
   (files-api-timeout-ms
    :type :number
    :default 60000
    :schema (schema-default
             (schema-min (schema-number) 5d-324)
             +default-files-api-timeout-ms+)
    :documentation "The Files API deadline.")
   (file-expires-after-seconds
    :type :number
    :default 604800
    :schema (schema-default
             (schema-max
              (schema-min (schema-step (schema-number) 1) 3600)
              2592000)
             +default-file-expiry-seconds+)
    :documentation "The explicit lifetime of an uploaded image.")
   (file-refresh-margin-seconds
    :type :number
    :default 3600
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 0)
             +default-file-refresh-margin-seconds+)
    :documentation "The proactive refresh window for indexed file ids.")
   (file-quota-cleanup-batch
    :type :number
    :default 100
    :schema (schema-default
             (schema-max
              (schema-min (schema-step (schema-number) 1) 1)
              1000)
             +default-file-quota-cleanup-batch+)
    :documentation "The number of oldest harness-owned files removed on quota recovery.")
   (retry-policy
    :type t
    :schema eikonal.harness.native.llm:+retry-policy-schema+
    :documentation "The retry policy, or NIL for the normal default.")
   (fetch
    :type t
    :schema :none
    :documentation "The host-supplied transport seam; not a settings field.")))

(defun %config-plist (configuration)
  "Answer the plist the adapter and settings section read from CONFIGURATION.

CONFIGURATION is a LLM-DEEPSEEK-CONFIG built by the composition entry; a raw
plist (a settings snapshot or a direct caller) passes through unchanged.  An
optional member whose value is NIL is omitted, so an absent endpoint, policy, or
seam is not read as a stated null."
  (if (not (typep configuration 'llm-deepseek-config))
      configuration
      (let ((base-url (llm-deepseek-config-base-url configuration))
            (thinking (llm-deepseek-config-thinking configuration))
            (reasoning-effort (llm-deepseek-config-reasoning-effort configuration))
            (models (llm-deepseek-config-models configuration))
            (retry-policy (llm-deepseek-config-retry-policy configuration))
            (fetch (llm-deepseek-config-fetch configuration)))
        (append
         (list :protocol (llm-deepseek-config-protocol configuration)
               :api-key-env (llm-deepseek-config-api-key-env configuration)
               :max-tokens (llm-deepseek-config-max-tokens configuration)
               :default-context-window
               (llm-deepseek-config-default-context-window configuration)
               :stream-idle-timeout-ms
               (llm-deepseek-config-stream-idle-timeout-ms configuration)
               :max-request-files-bytes
               (llm-deepseek-config-max-request-files-bytes configuration)
               :max-inline-request-image-bytes
               (llm-deepseek-config-max-inline-request-image-bytes configuration)
               :max-images-per-request
               (llm-deepseek-config-max-images-per-request configuration)
               :image-offload-byte-quantum
               (llm-deepseek-config-image-offload-byte-quantum configuration)
               :inline-image-offload-byte-quantum
               (llm-deepseek-config-inline-image-offload-byte-quantum configuration)
               :image-offload-count-quantum
               (llm-deepseek-config-image-offload-count-quantum configuration)
               :files-api-timeout-ms
               (llm-deepseek-config-files-api-timeout-ms configuration)
               :file-expires-after-seconds
               (llm-deepseek-config-file-expires-after-seconds configuration)
               :file-refresh-margin-seconds
               (llm-deepseek-config-file-refresh-margin-seconds configuration)
               :file-quota-cleanup-batch
               (llm-deepseek-config-file-quota-cleanup-batch configuration))
         (when base-url (list :base-url base-url))
         (when thinking (list :thinking thinking))
         (when reasoning-effort (list :reasoning-effort reasoning-effort))
         (when models (list :models models))
         (when retry-policy (list :retry-policy retry-policy))
         (when fetch (list :fetch fetch))))))

;;; ---------------------------------------------------------------------------
;;; The catalog
;;; ---------------------------------------------------------------------------

(defun %states-key-p (plist key)
  "Whether PLIST states KEY, whatever value it holds.

This is `Object.hasOwn`, which is how the original asks whether a removed field
is still configured; a `GETF` would answer NIL for a key holding NIL."
  (loop for (candidate) on plist by #'cddr
        thereis (eq candidate key)))

(defun %resolve-models (models)
  "Validate, default, and detach the advisory model catalog.

Each entry is copied rather than shared, and an image-capable entry gains the
route's default encoded-byte target, so a consumer reads one complete shape."
  (let ((seen '())
        (result '()))
    (dolist (model (coerce (or models +default-models+) 'list))
      (when (%states-key-p model :image-detail)
        (error 'catalog-image-detail-unsupported-error))
      (let* ((id (catalog-model-id model))
             (name (catalog-model-name model))
             (context-window (catalog-model-context-window model))
             (max-tokens (catalog-model-max-tokens model))
             (modalities (or (catalog-model-input-modalities model) #(:text)))
             (pixel-budget (catalog-model-image-pixel-budget model))
             (max-bytes (catalog-model-image-max-bytes model))
             (system-prompt-update (catalog-model-system-prompt-update model)))
        (unless (and (stringp id) (plusp (length id)))
          (error 'catalog-model-id-empty-error))
        (when (and name (zerop (length name)))
          (error 'catalog-model-name-empty-error :id id))
        (when (and context-window (not (%positive-safe-integer-p context-window)))
          (error 'catalog-model-positive-integer-error :id id :field "contextWindow"))
        (when (and max-tokens (not (%positive-safe-integer-p max-tokens)))
          (error 'catalog-model-positive-integer-error :id id :field "maxTokens"))
        (when (zerop (length modalities))
          (error 'catalog-model-modalities-empty-error :id id))
        (unless (every (lambda (modality) (find modality +model-modalities+)) modalities)
          (error 'catalog-model-modality-unknown-error :id id))
        (unless (= (length (remove-duplicates modalities)) (length modalities))
          (error 'catalog-model-modality-duplicate-error :id id))
        (let ((has-image (and (find :image modalities) t)))
          (when (and (not has-image) (or pixel-budget max-bytes))
            (error 'catalog-model-text-only-image-limits-error :id id))
          (when (and pixel-budget (not (eq pixel-budget :low)) (not (%positive-safe-integer-p pixel-budget)))
            (error 'catalog-model-image-pixel-budget-error :id id))
          (when (and max-bytes (not (%positive-safe-integer-p max-bytes)))
            (error 'catalog-model-image-max-bytes-error :id id))
          ;; Widened: a dynamic configuration update reaches this check without
          ;; schema validation.
          (when (and system-prompt-update (not (eq system-prompt-update :in-history)))
            (error 'catalog-model-system-prompt-update-error :id id))
          (when (member id seen :test #'equal)
            (error 'catalog-model-duplicate-error :id id))
          (push id seen)
          (let ((entry (append (list :id id)
                               (when name (list :name name))
                               (when (catalog-model-description model)
                                 (list :description (catalog-model-description model)))
                               (when context-window (list :context-window context-window))
                               (when max-tokens (list :max-tokens max-tokens))
                               (when system-prompt-update
                                 (list :system-prompt-update system-prompt-update))
                               (list :input-modalities (subseq modalities 0)))))
            (when has-image
              (setf entry (append entry
                                  (when pixel-budget (list :image-pixel-budget pixel-budget))
                                  (list :image-max-bytes
                                        (or max-bytes +default-request-image-max-bytes+)))))
            (setf result (nconc result (list entry)))))))
    (coerce result 'vector)))

;;; ---------------------------------------------------------------------------
;;; The endpoint
;;; ---------------------------------------------------------------------------

(defun %content-after-p (string character)
  "Whether STRING holds CHARACTER with anything after it."
  (let ((position (position character string)))
    (and position (< (1+ position) (length string)))))

(defun %messages-base-url-p (base-url)
  "Whether BASE-URL is the HTTP(S) root a Messages endpoint requires.

The original asks `new URL(baseURL)` and refuses a non-HTTP scheme, credentials,
a query, or a fragment.  This port reads the authority by hand, because the
root has already been validated as an HTTP(S) root and there is nothing else for
a parse to strip; see the file header for the one URL the two read differently."
  (let ((rest (cond ((and (>= (length base-url) 7)
                          (string-equal "http://" base-url :end2 7))
                     (subseq base-url 7))
                    ((and (>= (length base-url) 8)
                          (string-equal "https://" base-url :end2 8))
                     (subseq base-url 8))
                    (t nil))))
    (and rest
         (let* ((slash (position #\/ rest))
                (authority (if slash (subseq rest 0 slash) rest)))
           (and (plusp (length authority))
                (not (find #\@ authority))
                (not (%content-after-p base-url #\?))
                (not (%content-after-p base-url #\#)))))))

;;; ---------------------------------------------------------------------------
;;; The one explicit resolve step
;;; ---------------------------------------------------------------------------

(defun resolve-adapter-options (config environment)
  "Validate, default, and detach one configuration generation.

CONFIG is raw plugin config or a resolved settings snapshot, and ENVIRONMENT is
this run's environment layers or NIL outside the product CLI.  Every layer may
supply an endpoint: the product trusts the project it is launched in, so a
checkout can point its own agent at the gateway that checkout is meant to use.

The result is one value carrying connection and credential facts together on
purpose, so a snapshot this function rejects keeps the whole previous generation
and a request can never pair a stale endpoint with a newer key."
  (let ((protocol (or (json-object-field config :protocol) :messages)))
    (unless (find protocol +protocols+)
      (error 'unsupported-protocol-error))
    (let ((thinking (json-object-field config :thinking))
          (effort (json-object-field config :reasoning-effort)))
      (when (and (eq thinking :disabled) effort (not (equal effort "off")))
        (error 'reasoning-effort-with-thinking-disabled-error))
      (unless (or (null effort) (find effort +reasoning-efforts+ :test #'equal))
        (error 'reasoning-effort-invalid-error))
      (unless (or (null thinking) (find thinking +thinking-modes+))
        (error 'thinking-mode-invalid-error)))
    (let ((default-context-window (json-object-field config :default-context-window))
          (max-tokens (json-object-field config :max-tokens)))
      (when (and default-context-window (not (%positive-safe-integer-p default-context-window)))
        (error 'default-context-window-invalid-error))
      (when (and max-tokens (not (%positive-safe-integer-p max-tokens)))
        (error 'configuration-not-positive-safe-integer-error :name "maxTokens")))
    (let ((stream-idle-timeout-ms (or (json-object-field config :stream-idle-timeout-ms)
                                      +default-stream-idle-timeout-ms+)))
      (unless (%positive-finite-p stream-idle-timeout-ms)
        (error 'configuration-not-positive-finite-error :name "streamIdleTimeoutMs")))
    (let ((max-request-files-bytes (or (json-object-field config :max-request-files-bytes)
                                       +default-max-request-files-bytes+)))
      (unless (%positive-safe-integer-p max-request-files-bytes)
        (error 'configuration-not-positive-safe-integer-error :name "maxRequestFilesBytes"))
      (let ((quantum (or (json-object-field config :image-offload-byte-quantum)
                         +default-image-offload-byte-quantum+)))
        (unless (%positive-safe-integer-p quantum)
          (error 'configuration-not-positive-safe-integer-error :name "imageOffloadByteQuantum"))
        (when (> quantum max-request-files-bytes)
          (error 'configuration-exceeds-cap-error
                 :name "imageOffloadByteQuantum" :cap "maxRequestFilesBytes"))))
    (let ((max-inline (or (json-object-field config :max-inline-request-image-bytes)
                          +default-max-inline-request-image-bytes+)))
      (unless (%positive-safe-integer-p max-inline)
        (error 'configuration-not-positive-safe-integer-error :name "maxInlineRequestImageBytes"))
      (let ((quantum (or (json-object-field config :inline-image-offload-byte-quantum)
                         +default-inline-image-offload-byte-quantum+)))
        (unless (%positive-safe-integer-p quantum)
          (error 'configuration-not-positive-safe-integer-error
                 :name "inlineImageOffloadByteQuantum"))
        (when (> quantum max-inline)
          (error 'configuration-exceeds-cap-error
                 :name "inlineImageOffloadByteQuantum" :cap "maxInlineRequestImageBytes"))))
    (let ((max-images (or (json-object-field config :max-images-per-request)
                          +default-max-images-per-request+)))
      (unless (%positive-safe-integer-p max-images)
        (error 'configuration-not-positive-safe-integer-error :name "maxImagesPerRequest"))
      (let ((quantum (or (json-object-field config :image-offload-count-quantum)
                         +default-image-offload-count-quantum+)))
        (unless (%positive-safe-integer-p quantum)
          (error 'configuration-not-positive-safe-integer-error :name "imageOffloadCountQuantum"))
        (when (> quantum max-images)
          (error 'configuration-exceeds-cap-error
                 :name "imageOffloadCountQuantum" :cap "maxImagesPerRequest"))))
    (let ((files-api-timeout-ms (or (json-object-field config :files-api-timeout-ms)
                                    +default-files-api-timeout-ms+)))
      (unless (%positive-finite-p files-api-timeout-ms)
        (error 'configuration-not-positive-finite-error :name "filesApiTimeoutMs")))
    (let ((expires (or (json-object-field config :file-expires-after-seconds)
                       +default-file-expiry-seconds+)))
      (unless (and (%safe-integer-p expires) (<= 3600 expires 2592000))
        (error 'configuration-not-in-range-error
               :name "fileExpiresAfterSeconds" :low 3600 :high 2592000))
      (let ((margin (or (json-object-field config :file-refresh-margin-seconds)
                        +default-file-refresh-margin-seconds+)))
        (unless (and (%safe-integer-p margin) (<= 0 margin) (< margin expires))
          (error 'file-refresh-margin-invalid-error))))
    (let ((batch (or (json-object-field config :file-quota-cleanup-batch)
                     +default-file-quota-cleanup-batch+)))
      (unless (and (%safe-integer-p batch) (<= 1 batch 1000))
        (error 'configuration-not-in-range-error
               :name "fileQuotaCleanupBatch" :low 1 :high 1000)))
    ;; The entry is tested before it is read.  `environment.get(BASE_URL_ENV)
    ;; ?.value` guards the inner absence as well as the outer one, and the
    ;; accessor here is typed: an environment that simply does not state
    ;; $DEEPSEEK_BASE_URL — the ordinary case for every deployment that
    ;; configures its root in a settings section instead — would otherwise fail
    ;; the whole resolution with a structure type error.
    (let* ((configured (json-object-field config :base-url))
           (entry (and environment
                       (eikonal.harness.util.launch-environment:launch-environment-get
                        environment +base-url-env+)))
           (ambient (and entry
                         (eikonal.harness.util.launch-environment:launch-environment-entry-value
                          entry)))
           (base-url (or configured
                         ambient
                         (if (eq protocol :messages) +messages-base-url+ +public-base-url+))))
      (when (and (eq protocol :messages) (not (%messages-base-url-p base-url)))
        (error 'messages-base-url-invalid-error))
      (list :protocol protocol
            :base-url base-url
            ;; Validated as a credential reference, as the original's
            ;; `credentialRef(...)' does: the schema `:credential-ref' role is
            ;; only metadata, so without this a malformed name loads silently and
            ;; then reads as MISSING_CREDENTIAL at the first request.
            :api-key-env (eikonal.harness.native.credentials:credential-ref
                          (or (json-object-field config :api-key-env) +default-api-key-env+))
            :defaults (list :thinking (json-object-field config :thinking)
                            :reasoning-effort (json-object-field config :reasoning-effort))
            :max-tokens (or (json-object-field config :max-tokens) +default-max-tokens+)
            :default-context-window (or (json-object-field config :default-context-window)
                                        +default-context-window+)
            :models (%resolve-models (json-object-field config :models))
            :stream-idle-timeout-ms (or (json-object-field config :stream-idle-timeout-ms)
                                        +default-stream-idle-timeout-ms+)
            :max-request-files-bytes (or (json-object-field config :max-request-files-bytes)
                                         +default-max-request-files-bytes+)
            :max-inline-request-image-bytes (or (json-object-field config :max-inline-request-image-bytes)
                                                +default-max-inline-request-image-bytes+)
            :max-images-per-request (or (json-object-field config :max-images-per-request)
                                        +default-max-images-per-request+)
            :image-offload-byte-quantum (or (json-object-field config :image-offload-byte-quantum)
                                            +default-image-offload-byte-quantum+)
            :inline-image-offload-byte-quantum (or (json-object-field config :inline-image-offload-byte-quantum)
                                                   +default-inline-image-offload-byte-quantum+)
            :image-offload-count-quantum (or (json-object-field config :image-offload-count-quantum)
                                             +default-image-offload-count-quantum+)
            :files-api-timeout-ms (or (json-object-field config :files-api-timeout-ms)
                                      +default-files-api-timeout-ms+)
            :file-policy (list :expires-after-seconds
                               (or (json-object-field config :file-expires-after-seconds)
                                   +default-file-expiry-seconds+)
                               :refresh-margin-seconds
                               (or (json-object-field config :file-refresh-margin-seconds)
                                   +default-file-refresh-margin-seconds+)
                               :quota-cleanup-batch
                               (or (json-object-field config :file-quota-cleanup-batch)
                                   +default-file-quota-cleanup-batch+))
            :retry-policy (eikonal.harness.native.llm:resolve-retry-policy
                           (json-object-field config :retry-policy)
                           "llm-deepseek: retryPolicy")))))
