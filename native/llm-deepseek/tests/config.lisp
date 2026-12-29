;;;; config.lisp --- one configuration generation and the model metadata it yields

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

(defun resolve-default (&rest config)
  "The connection facts one CONFIG resolves to, with no environment."
  (resolve-adapter-options config nil))

(defun process-environment (name value)
  "A launch-environment snapshot whose process layer states NAME."
  (eikonal.harness.util.launch-environment:create-launch-environment-snapshot
   (list (list :source :process :values (list (cons name value))))))

;;; ---------------------------------------------------------------------------
;;; The defaults
;;; ---------------------------------------------------------------------------

(test defaults-resolve
  (let ((connection (resolve-default)))
    (is (eq :messages (connection-protocol connection)))
    (is (string= +messages-base-url+ (connection-base-url connection)))
    (is (string= "DEEPSEEK_API_KEY" (connection-api-key-env connection)))
    (is (= 2 (length (connection-models connection))))
    (is (= +default-max-tokens+ (connection-max-tokens connection)))
    (is (= +default-context-window+ (connection-default-context-window connection)))
    (is (= +default-stream-idle-timeout-ms+ (connection-stream-idle-timeout-ms connection)))
    (is (= +default-files-api-timeout-ms+ (connection-files-api-timeout-ms connection)))
    (is (null (request-defaults-thinking (connection-defaults connection))))
    (is (null (request-defaults-reasoning-effort (connection-defaults connection))))
    (is (eq :normal (eikonal.harness.native.llm:retry-policy-mode (connection-retry-policy connection))))))

(test the-config-object-materializes-its-defaults
  (let ((config (make-llm-deepseek-config '())))
    (is (eq :messages (llm-deepseek-config-protocol config)))
    (is (string= "DEEPSEEK_API_KEY" (llm-deepseek-config-api-key-env config)))
    (is (null (llm-deepseek-config-base-url config)))
    (is (null (llm-deepseek-config-thinking config)))
    (is (null (llm-deepseek-config-reasoning-effort config)))
    (is (= +default-max-tokens+ (llm-deepseek-config-max-tokens config)))
    (is (= +default-context-window+ (llm-deepseek-config-default-context-window config)))
    (is (null (llm-deepseek-config-models config)))
    (is (= +default-stream-idle-timeout-ms+
           (llm-deepseek-config-stream-idle-timeout-ms config)))
    (is (= +default-max-request-files-bytes+
           (llm-deepseek-config-max-request-files-bytes config)))
    (is (= +default-max-inline-request-image-bytes+
           (llm-deepseek-config-max-inline-request-image-bytes config)))
    (is (= +default-max-images-per-request+
           (llm-deepseek-config-max-images-per-request config)))
    (is (= +default-image-offload-byte-quantum+
           (llm-deepseek-config-image-offload-byte-quantum config)))
    (is (= +default-inline-image-offload-byte-quantum+
           (llm-deepseek-config-inline-image-offload-byte-quantum config)))
    (is (= +default-image-offload-count-quantum+
           (llm-deepseek-config-image-offload-count-quantum config)))
    (is (= +default-files-api-timeout-ms+
           (llm-deepseek-config-files-api-timeout-ms config)))
    (is (= +default-file-expiry-seconds+
           (llm-deepseek-config-file-expires-after-seconds config)))
    (is (= +default-file-refresh-margin-seconds+
           (llm-deepseek-config-file-refresh-margin-seconds config)))
    (is (= +default-file-quota-cleanup-batch+
           (llm-deepseek-config-file-quota-cleanup-batch config)))
    (is (null (llm-deepseek-config-retry-policy config)))
    (is (null (llm-deepseek-config-fetch config))))
  (is (search "max-tokens"
              (error-text (lambda () (make-llm-deepseek-config '(:max-tokens "lots"))))))
  (is (search "nope"
              (error-text (lambda () (make-llm-deepseek-config '(:nope 1)))))))

(test chat-completions-defaults-to-the-public-root
  (let ((connection (resolve-default :protocol :chat-completions)))
    (is (eq :chat-completions (connection-protocol connection)))
    (is (string= +public-base-url+ (connection-base-url connection)))))

(test a-configured-root-wins
  (is (string= "https://gateway.example/v1"
               (connection-base-url (resolve-default :base-url "https://gateway.example/v1")))))

(test the-environment-supplies-the-root
  ;; Every layer may supply an endpoint, so a checkout can point its own agent at
  ;; the gateway that checkout is meant to use.
  (is (string= "https://from-env.example"
               (connection-base-url
                (resolve-adapter-options
                 (list)
                 (process-environment "DEEPSEEK_BASE_URL" "https://from-env.example")))))
  (is (string= "https://configured.example"
               (connection-base-url
                (resolve-adapter-options
                 (list :base-url "https://configured.example")
                 (process-environment "DEEPSEEK_BASE_URL" "https://from-env.example"))))))

(test an-environment-that-states-no-root-is-not-an-absence-of-environment
  "An environment that simply does not carry $DEEPSEEK_BASE_URL resolves the
default root rather than failing the whole resolution: the accessor is typed, so
the absent entry has to be tested before it is read."
  (is (string= +messages-base-url+
               (connection-base-url
                (resolve-adapter-options
                 (list)
                 (process-environment "SOMETHING_ELSE" "x")))))
  (is (string= +public-base-url+
               (connection-base-url
                (resolve-adapter-options
                 (list :protocol :chat-completions)
                 (process-environment "SOMETHING_ELSE" "x"))))))

;;; ---------------------------------------------------------------------------
;;; Refusals
;;; ---------------------------------------------------------------------------

(test protocol-is-refused-when-unknown
  (is (search "protocol must be"
              (error-text (lambda () (resolve-default :protocol :responses))))))

(test thinking-disabled-admits-only-off
  (is (eq :disabled (request-defaults-thinking
                     (connection-defaults (resolve-default :thinking :disabled
                                                           :reasoning-effort "off")))))
  (is (search "only reasoningEffort"
              (error-text (lambda () (resolve-default :thinking :disabled
                                                      :reasoning-effort "high")))))
  (is (search "reasoningEffort must be"
              (error-text (lambda () (resolve-default :reasoning-effort "medium"))))))

(test numeric-bounds-are-refused
  (is (search "defaultContextWindow"
              (error-text (lambda () (resolve-default :default-context-window 0)))))
  (is (search "maxTokens"
              (error-text (lambda () (resolve-default :max-tokens -1)))))
  (is (search "streamIdleTimeoutMs"
              (error-text (lambda () (resolve-default :stream-idle-timeout-ms 0)))))
  (is (search "filesApiTimeoutMs"
              (error-text (lambda () (resolve-default :files-api-timeout-ms :forever))))))

(test quanta-cannot-exceed-their-bound
  ;; Each removal step has to be able to fit inside the bound it relieves.
  (is (search "imageOffloadByteQuantum must not exceed"
              (error-text (lambda () (resolve-default :max-request-files-bytes 100
                                                      :image-offload-byte-quantum 200)))))
  (is (search "inlineImageOffloadByteQuantum must not exceed"
              (error-text (lambda () (resolve-default :max-inline-request-image-bytes 100
                                                      :inline-image-offload-byte-quantum 200)))))
  (is (search "imageOffloadCountQuantum must not exceed"
              (error-text (lambda () (resolve-default :max-images-per-request 5
                                                      :image-offload-count-quantum 10))))))

(test file-policy-bounds
  (is (search "fileExpiresAfterSeconds"
              (error-text (lambda () (resolve-default :file-expires-after-seconds 60)))))
  (is (search "fileExpiresAfterSeconds"
              (error-text (lambda () (resolve-default :file-expires-after-seconds 2592001)))))
  ;; The refresh margin must stay below the lifetime, or a file would be replaced
  ;; the moment it was uploaded.
  (is (search "fileRefreshMarginSeconds"
              (error-text (lambda () (resolve-default :file-expires-after-seconds 3600
                                                      :file-refresh-margin-seconds 3600)))))
  (is (search "fileQuotaCleanupBatch"
              (error-text (lambda () (resolve-default :file-quota-cleanup-batch 0))))))

(test messages-root-validation
  ;; The Messages endpoint requires an HTTP(S) root without credentials, query,
  ;; or fragment.
  (dolist (root '("ftp://api.example" "https://user:secret@api.example"
                  "https://api.example?x=1" "https://api.example#frag" "not-a-url"))
    (is (search "Messages baseURL"
                (error-text (lambda () (resolve-default :base-url root))))
        "~a is refused" root))
  ;; Chat Completions makes no such demand, which is what the original does too.
  (is (string= "not-a-url"
               (connection-base-url (resolve-default :protocol :chat-completions
                                                     :base-url "not-a-url")))))

;;; ---------------------------------------------------------------------------
;;; The catalog
;;; ---------------------------------------------------------------------------

(test catalog-defaults-are-detached
  (let* ((connection (resolve-default))
         (first-model (aref (connection-models connection) 0)))
    (is (string= "deepseek-flash" (catalog-model-id first-model)))
    (is (string= "DeepSeek-V41-Flash" (catalog-model-name first-model)))
    (is (same #(:text :image) (catalog-model-input-modalities first-model)))
    (is (eq :in-history (catalog-model-system-prompt-update first-model)))
    ;; An image-capable entry gains the route's default encoded-byte target, so a
    ;; consumer reads one complete shape.
    (is (= +default-request-image-max-bytes+ (catalog-model-image-max-bytes first-model)))
    (is (null (catalog-model-image-max-bytes (aref (connection-models connection) 1))))))

(test catalog-refusals
  (flet ((refused (model)
           (error-text (lambda () (resolve-default :models (list model))))))
    (is (search "ids must be non-empty" (refused (list :id ""))))
    (is (search "empty name" (refused (list :id "a" :name ""))))
    (is (search "contextWindow" (refused (list :id "a" :context-window 0))))
    (is (search "maxTokens" (refused (list :id "a" :max-tokens 1.5))))
    (is (search "inputModalities must not be empty"
                (refused (list :id "a" :input-modalities #()))))
    (is (search "only \"text\" and \"image\""
                (refused (list :id "a" :input-modalities #(:audio)))))
    (is (search "must not contain duplicates"
                (refused (list :id "a" :input-modalities #(:text :text)))))
    ;; A text-only model cannot declare image limits, because nothing would ever
    ;; read them.
    (is (search "text-only catalog model"
                (refused (list :id "a" :input-modalities #(:text) :image-max-bytes 10))))
    (is (search "imagePixelBudget"
                (refused (list :id "a" :input-modalities #(:image) :image-pixel-budget 0))))
    (is (search "systemPromptUpdate"
                (refused (list :id "a" :system-prompt-update :leading))))
    (is (search "duplicate catalog model"
                (error-text (lambda () (resolve-default
                                        :models (list (list :id "a") (list :id "a")))))))
    ;; The removed field is refused when it is still configured, whatever it holds.
    (is (search "imageDetail is no longer supported"
                (refused (list :id "a" :image-detail "high"))))
    (is (search "imageDetail is no longer supported"
                (refused (list :id "a" :image-detail nil))))))

(test catalog-image-entry-keeps-its-overrides
  (let* ((connection (resolve-default
                      :models (list (list :id "v"
                                          :input-modalities #(:image)
                                          :image-pixel-budget :low
                                          :image-max-bytes 4096))))
         (model (aref (connection-models connection) 0)))
    (is (eq :low (catalog-model-image-pixel-budget model)))
    (is (= 4096 (catalog-model-image-max-bytes model)))))

;;; ---------------------------------------------------------------------------
;;; Model metadata
;;; ---------------------------------------------------------------------------

(test uncatalogued-models-are-text-only
  ;; Declaring an unverified image capability would let the host persist input the
  ;; endpoint may reject on every later turn.
  (let ((info (model-info (resolve-default) "deepseek-official" "some-other-model")))
    (is (string= "some-other-model" (getf info :name)))
    (is (same #(:text) (getf info :input-modalities)))
    (is (= +default-context-window+ (getf (getf info :context) :context-window)))
    (is (= +default-max-tokens+ (getf info :default-max-tokens)))))

(test catalogued-model-metadata
  (let ((info (model-info (resolve-default) "deepseek-official" "deepseek-v4-pro")))
    (is (string= "DeepSeek-V4-Pro" (getf info :name)))
    (is (stringp (getf info :description)))
    (is (= +default-context-window+ (getf (getf info :context) :context-window)))
    (is (null (getf info :system-prompt-update)))))

(test reasoning-defaults-follow-the-effort
  (flet ((default-effort (config)
           (getf (getf (model-info (apply #'resolve-default config) "p" "deepseek-flash") :reasoning)
                 :default-effort)))
    (is (string= "high" (default-effort (list))))
    (is (string= "off" (default-effort (list :reasoning-effort "off"))))
    (is (string= "low" (default-effort (list :reasoning-effort "low"))))
    (is (string= "max" (default-effort (list :reasoning-effort "max"))))
    ;; A deployment with thinking disabled advertises one choice and one default.
    (let ((reasoning (getf (model-info (resolve-default :thinking :disabled) "p" "deepseek-flash")
                           :reasoning)))
      (is (= 1 (length (getf reasoning :efforts))))
      (is (string= "off" (getf reasoning :default-effort))))))

;;; ---------------------------------------------------------------------------
;;; The Messages endpoint policy
;;; ---------------------------------------------------------------------------

(test messages-api-root-does-not-duplicate-a-version
  (is (string= "https://api.deepseek.com/anthropic/v1"
               (messages-api-root "https://api.deepseek.com/anthropic")))
  (is (string= "https://api.deepseek.com/anthropic/v1"
               (messages-api-root "https://api.deepseek.com/anthropic/")))
  (is (string= "https://api.deepseek.com/v1"
               (messages-api-root "https://api.deepseek.com/v1")))
  (is (string= "https://api.deepseek.com/v1"
               (messages-api-root "https://api.deepseek.com/v1/")))
  (is (string= "https://api.deepseek.com/v1"
               (messages-api-root "https://api.deepseek.com"))))
