;;;; config.lisp --- plugin configuration and the one explicit resolution step
;;;;
;;;; Port of `config.ts`.  Programmatic construction may bypass the schema, so
;;;; every default and every bound is judged again here, twice: once for the
;;;; composition entry at load, where it fails loud, and once for each settings
;;;; snapshot at its first use.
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
;;; The configuration schema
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
  (schemastery:schema-object
   (list :id (schemastery:schema-required (schemastery:schema-string))
         :name (schemastery:schema-string)
         :description (schemastery:schema-string)
         :context-window (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
         :max-tokens (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
         :input-modalities
         (schemastery:schema-default
          (schemastery:schema-min
           (schemastery:schema-array
            (schemastery:schema-union (map 'list #'schemastery:schema-const +model-modalities+)))
           1)
          #(:text))
         :image-pixel-budget
         (schemastery:schema-union
          (list (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
                (schemastery:schema-const :low)))
         :image-max-bytes (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
         :system-prompt-update (schemastery:schema-const :in-history)))
  "One optional model entry advertised by the direct-fetch adapter.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :protocol
         (schemastery:schema-default
          (schemastery:schema-union (map 'list #'schemastery:schema-const +protocols+))
          :messages)
         :api-key-env
         (schemastery:schema-default
          (schemastery:schema-role (schemastery:schema-string) :credential-ref)
          +default-api-key-env+)
         :base-url (schemastery:schema-string)
         :thinking
         (schemastery:schema-union (map 'list #'schemastery:schema-const +thinking-modes+))
         :reasoning-effort
         (schemastery:schema-union (map 'list #'schemastery:schema-const +reasoning-efforts+))
         :max-tokens
         (schemastery:schema-default
          (schemastery:schema-max
           (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
           +max-safe-integer+)
          +default-max-tokens+)
         :default-context-window
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-context-window+)
         :models
         (schemastery:schema-default (schemastery:schema-array +catalog-model-schema+) +default-models+)
         :stream-idle-timeout-ms
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 5d-324)
          +default-stream-idle-timeout-ms+)
         :max-request-files-bytes
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-max-request-files-bytes+)
         :max-inline-request-image-bytes
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-max-inline-request-image-bytes+)
         :max-images-per-request
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-max-images-per-request+)
         :image-offload-byte-quantum
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-image-offload-byte-quantum+)
         :inline-image-offload-byte-quantum
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-inline-image-offload-byte-quantum+)
         :image-offload-count-quantum
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
          +default-image-offload-count-quantum+)
         :files-api-timeout-ms
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 5d-324)
          +default-files-api-timeout-ms+)
         :file-expires-after-seconds
         (schemastery:schema-default
          (schemastery:schema-max
           (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 3600)
           2592000)
          +default-file-expiry-seconds+)
         :file-refresh-margin-seconds
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 0)
          +default-file-refresh-margin-seconds+)
         :file-quota-cleanup-batch
         (schemastery:schema-default
          (schemastery:schema-max
           (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)
           1000)
          +default-file-quota-cleanup-batch+)
         :retry-policy eikonal.harness.native.llm:+retry-policy-schema+))
  "Plugin config, validated by this schema and doubling as the settings section.

Every field is optional in a configuration file: a missing API key resolves
through :API-KEY-ENV at each request rather than at plugin load, an omitted
thinking mode uses the provider default, and an omitted reasoning effort
resolves to :HIGH.")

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
            ;; `credentialRef(...)' does: the schemastery `:credential-ref' role is
            ;; only metadata, so without this a malformed name loads silently and
            ;; then reads as MISSING_CREDENTIAL at the first request.
            :api-key-env (eikonal.harness.credentials.credentials:credential-ref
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
