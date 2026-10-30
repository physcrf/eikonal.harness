;;;; suite.lisp --- the account configuration generation

(in-package #:eikonal.harness.llm.llm-deepseek-account/tests)

(def-suite account-suite :description "The DeepSeek account route's configuration.")

(in-suite account-suite)

(defun refusal-of (thunk)
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(test the-listing-endpoint-shares-the-messages-origin
  (is (equal "https://api.deepseek.com/models"
             (listing-endpoint "https://api.deepseek.com")))
  ;; A path on the Messages URL is replaced, not appended to.
  (is (equal "https://gateway.example/models"
             (listing-endpoint "https://gateway.example/v1/deepseek")))
  (is (equal "http://127.0.0.1:8080/models"
             (listing-endpoint "http://127.0.0.1:8080/base"))))

(test a-configuration-carrying-models-is-refused
  (let ((message (refusal-of (lambda () (resolve-account-options (list :models (vector)))))))
    (is (search "models is no longer configurable" message))
    (is (search "modelOverrides" message))))

(test the-catalog-timing-has-its-defaults-and-bounds
  (let* ((resolved (resolve-account-options (list :base-url "https://api.deepseek.com")))
         (catalog (getf resolved :catalog)))
    (is (equal 5000 (getf catalog :timeout-ms)))
    (is (equal 600000 (getf catalog :max-age-ms)))
    (is (equal "https://api.deepseek.com/models" (getf catalog :url))))
  ;; An explicit timeout and age win.
  (let ((catalog (getf (resolve-account-options (list :base-url "https://api.deepseek.com"
                                                      :models-timeout-ms 250
                                                      :models-max-age-ms 0))
                       :catalog)))
    (is (equal 250 (getf catalog :timeout-ms)))
    (is (equal 0 (getf catalog :max-age-ms))))
  ;; Bounds are judged here because settings updates can bypass schema validation.
  (dolist (bad '(0 -1 2147483648))
    (is (search "modelsTimeoutMs must be a positive finite number"
                (refusal-of (lambda () (resolve-account-options
                                        (list :base-url "https://api.deepseek.com"
                                              :models-timeout-ms bad)))))))
  (dolist (bad '(-1 1.5))
    (is (search "modelsMaxAgeMs must be"
                (refusal-of (lambda () (resolve-account-options
                                        (list :base-url "https://api.deepseek.com"
                                              :models-max-age-ms bad))))))))

(test an-override-keeps-only-its-declared-fields
  (is (equal '(:max-tokens 4096)
             (resolve-override "deepseek-chat" (list :max-tokens 4096 :name nil))))
  ;; An empty list reads as inherited, not declared.
  (is (equal '(:max-tokens 4096)
             (resolve-override "deepseek-chat" (list :max-tokens 4096 :input-modalities #()))))
  ;; An empty key and an explicit id are refused.
  (is (search "non-empty model ids" (refusal-of (lambda () (resolve-override "" '())))))
  (is (search "which is its key"
              (refusal-of (lambda () (resolve-override "m" (list :id "other"))))))
  ;; An invalid declared field names the model.
  (is (search "modelOverrides.bad is invalid"
              (refusal-of (lambda () (resolve-override "bad" (list :max-tokens 0)))))))

(test the-resolved-generation-carries-its-overrides
  (let ((resolved (resolve-account-options (list :base-url "https://api.deepseek.com"
                                                 :model-overrides (list "deepseek-chat" (list :max-tokens 8192))))))
    (is (equal '(("deepseek-chat" :max-tokens 8192))
               (mapcar (lambda (entry) (cons (car entry) (cdr entry)))
                       (getf resolved :model-overrides))))
    ;; The protocol block is the Messages generation.
    (is (equal "https://api.deepseek.com" (getf (getf resolved :protocol) :base-url)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests account-suite "Harness DeepSeek account Common Lisp port")

;;; ---------------------------------------------------------------------------
;;; The catalog
;;;

(defun model (&key (id "deepseek-chat") (name nil) (max-tokens 4096)
                   (modalities #(:text)) (system-prompt-update nil)
                   (image-pixel-budget nil) (image-max-bytes nil))
  (append (list :id id)
          (when name (list :name name))
          (list :max-tokens max-tokens :input-modalities modalities)
          (when system-prompt-update
            (list :system-prompt-update system-prompt-update))
          (when image-pixel-budget (list :image-pixel-budget image-pixel-budget))
          (when image-max-bytes (list :image-max-bytes image-max-bytes))))

(defun listing-entry (&key (id "deepseek-chat") (name "Chat") (requirement (list :kind :none))
                            (usable t) (reason nil) (facts nil))
  (list :id id
        :name name
        :requirement requirement
        :capabilities (append (list :usable (and usable t))
                              (when reason (list :reason reason))
                              (list :facts (or facts
                                               (list :context-window 65536
                                                     :max-output-tokens 8192
                                                     :system-prompt-update :leading-only
                                                     :input-modalities #(:text)))))))

(test a-version-is-compared-in-semver-order
  (is (version-at-least-p "1.2.3" "1.2.3"))
  (is (version-at-least-p "1.10.0" "1.9.9"))
  (is (not (version-at-least-p "1.2.3" "1.2.4")))
  ;; A release outranks its own prerelease.
  (is (not (version-at-least-p "1.2.3-rc.1" "1.2.3")))
  (is (version-at-least-p "1.2.3" "1.2.3-rc.1"))
  (is (version-at-least-p "1.2.3-rc.2" "1.2.3-rc.1"))
  (is (not (version-at-least-p "1.2.3-rc.1" "1.2.3-rc.2")))
  ;; Unreadable versions never satisfy a requirement.
  (is (not (version-at-least-p "beta" "1.2.3"))))

(test without-a-listing-the-builds-own-models-are-offered
  (let ((catalog (resolve-account-catalog
                  (list :listing nil
                        :supported (list (model :id "deepseek-chat")
                                         (model :id "deepseek-reasoner" :max-tokens 8192))
                        :overrides '()
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (is (equal '("deepseek-chat" "deepseek-reasoner")
               (mapcar (lambda (item) (getf item :id)) (coerce (getf catalog :offered) 'list))))
    (is (null (getf catalog :refusals)))
    (is (null (getf catalog :problems)))))

(test a-listing-gates-and-layers-the-offered-models
  (let ((catalog (resolve-account-catalog
                  (list :listing (list (listing-entry
                                        :id "deepseek-chat"
                                        :facts (list :context-window 131072
                                                     :max-output-tokens 16384
                                                     :system-prompt-update :in-history
                                                     :input-modalities #(:text :image))))
                        :supported (list (model :id "deepseek-chat"
                                                :image-pixel-budget 1000
                                                :image-max-bytes 2000))
                        :overrides '()
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (let ((offered (getf catalog :offered)))
      (is (= 1 (length offered)))
      (let ((chat (aref offered 0)))
        (is (equal 131072 (getf chat :context-window)))
        ;; The route cap bounds a listed output capability.
        (is (= 8192 (getf chat :max-tokens)))
        (is (eq :in-history (getf chat :system-prompt-update)))
        (is (equal '(:text :image) (coerce (getf chat :input-modalities) 'list)))))))

(test an-unusable-or-unknown-model-is-refused
  ;; A listed model this build does not know and that declares no minimum.
  (let ((catalog (resolve-account-catalog
                  (list :listing (list (listing-entry :id "mystery"))
                        :supported '()
                        :overrides '()
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (is (zerop (length (getf catalog :offered))))
    (is (equal :unsupported (getf (cdr (assoc "mystery" (getf catalog :refusals) :test #'equal))
                                  :kind))))
  ;; A minimum client version this build lacks.
  (let ((catalog (resolve-account-catalog
                  (list :listing (list (listing-entry :id "future"
                                                      :requirement (list :kind :min-version
                                                                         :version "2.0.0")))
                        :supported (list (model :id "future"))
                        :overrides '()
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (is (equal :upgrade-required
               (getf (cdr (assoc "future" (getf catalog :refusals) :test #'equal)) :kind))))
  ;; An unreadable requirement is a problem, not a crash.
  (let ((catalog (resolve-account-catalog
                  (list :listing (list (listing-entry :id "odd"
                                                      :requirement (list :kind :min-version
                                                                         :version "soon")))
                        :supported (list (model :id "odd"))
                        :overrides '()
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (is (zerop (length (getf catalog :offered))))
    (is (getf catalog :problems))))

(test an-override-layers-over-the-listing-and-reports-bad-ids
  (let ((catalog (resolve-account-catalog
                  (list :listing (list (listing-entry :id "deepseek-chat"))
                        :supported (list (model :id "deepseek-chat"))
                        :overrides (list (cons "deepseek-chat" (list :max-tokens 2048)))
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (is (= 2048 (getf (aref (getf catalog :offered) 0) :max-tokens))))
  ;; An override naming nothing the listing or the build knows is reported.
  (let ((catalog (resolve-account-catalog
                  (list :listing (list (listing-entry :id "deepseek-chat"))
                        :supported (list (model :id "deepseek-chat"))
                        :overrides (list (cons "ghost" (list :max-tokens 2048)))
                        :route-max-tokens 8192
                        :client-version "1.0.0"))))
    (is (getf catalog :override-errors))
    (is (search "ghost" (first (getf catalog :override-errors))))))

(test a-text-only-layer-drops-inherited-image-limits
  (let ((merged (layered (model :image-pixel-budget 1000 :image-max-bytes 2000)
                         (list :input-modalities #(:text)))))
    (is (null (getf merged :image-pixel-budget)))
    (is (null (getf merged :image-max-bytes))))
  ;; A layer that restates a limit keeps it.
  (let ((merged (layered (model) (list :input-modalities #(:text) :image-max-bytes 500))))
    (is (= 500 (getf merged :image-max-bytes)))))

;;; ---------------------------------------------------------------------------
;;; The listing body
;;;

(defun entry-json (&key (id "m1") (name "Model One") (input-modalities #("text"))
                          (output-modalities nil) (context-window 65536)
                          (max-output-tokens 2048)
                          (messages t) (system-prompt-update nil)
                          (requirement nil) (badge nil))
  (append (list "id" id)
          (when name (list "name" name))
          (when input-modalities (list "input_modalities" input-modalities))
          (when output-modalities (list "output_modalities" output-modalities))
          (when context-window (list "context_window" context-window))
          (when max-output-tokens (list "max_output_tokens" max-output-tokens))
          (when messages
            (list "api_capabilities"
                  (list "anthropic_messages"
                        (if system-prompt-update
                            (list "system_prompt_update" system-prompt-update)
                            eikonal.harness.util.json:+empty-object+))))
          (when requirement
            (list "client_requirements" (list +client-product-key+
                                              (list "min_version" requirement))))
          (when badge
            (list "client_metadata"
                  (list +client-product-key+ (list "badge" badge))))))

(defun listing-body (&rest entries)
  (list "data" (coerce entries 'vector)))

(test a-successful-load-notifies-the-host-and-a-failure-does-not
  (let* ((calls '())
         (catalog (make-account-model-catalog
                   :changed (lambda (catalog)
                              (push (account-model-catalog-listing catalog) calls))))
         (settings (list :url "https://api.example" :max-age-ms 600000)))
    (declare (ignore settings))
    (let ((generation (catalog-begin-load catalog)))
      (is (catalog-record-load catalog generation (list :entries (vector)) 100))
      (is (= 1 (length calls))))
    ;; A failed load keeps the previous listing and does not notify.
    (let ((generation (catalog-begin-load catalog)))
      (catalog-record-failure catalog generation 200)
      (is (= 1 (length calls))))
    ;; A superseded load changes nothing and does not notify.
    (let ((generation (catalog-begin-load catalog)))
      (catalog-rescope catalog "other")
      (is (null (catalog-record-load catalog generation (list :entries (vector)) 300)))
      (is (= 1 (length calls))))))

(test a-listed-badge-reaches-the-catalog-and-the-model-info
  (let* ((entry (list :id "m1" :name "M"
                      :requirement (list :kind :none)
                      :capabilities (list :usable t
                                          :facts (list :input-modalities #(:text)))
                      :badge (list :kind :badge :text "New" :tone :info)))
         (catalog (resolve-account-catalog
                   (list :listing (list entry)
                         :supported (list (list :id "m1"))
                         :overrides '()
                         :route-max-tokens 4096 :client-version "1.0.0")))
         (model (aref (getf catalog :offered) 0)))
    (is (equal "New" (getf (getf model :badge) :text)))
    (is (eq :info (getf (getf model :badge) :tone)))
    ;; The adapter-facing model info carries it too, so a selector can render it.
    (is (equal "New" (getf (getf (eikonal.harness.llm.llm-deepseek:catalog-model-info
                                  "deepseek" model)
                                 :badge)
                           :text)))))

(test a-selector-badge-is-decoded-under-the-product-metadata
  (flet ((badge-of-entry (&rest entry-args)
           (getf (aref (getf (parse-model-listing
                              (listing-body (apply #'entry-json entry-args)))
                             :entries)
                       0)
                 :badge)))
    ;; A literal label, with no tone declared, keeps the least emphasis.
    (let ((badge (badge-of-entry :badge (list "text" "New"))))
      (is (equal :badge (getf badge :kind)))
      (is (equal "New" (getf badge :text)))
      (is (eq :neutral (getf badge :tone))))
    ;; Translations must include English; the tone is one of the declared values.
    (let ((badge (badge-of-entry
                  :badge (list "text" (list "en" "New" "de" "Neu")
                               "tone" "success"))))
      (is (equal :success (getf badge :tone)))
      (is (equal '(("en" . "New") ("de" . "Neu")) (getf badge :text))))
    ;; A malformed declaration is a diagnostic, never a reason to drop the entry.
    (let ((badge (badge-of-entry :badge (list "text" (list "de" "Neu")))))
      (is (equal :invalid (getf badge :kind))))
    (is (null (badge-of-entry)))))

(test a-usable-entry-carries-its-facts
  (let* ((listing (parse-model-listing
                   (listing-body (entry-json :system-prompt-update "in-history"))))
         (entry (aref (getf listing :entries) 0)))
    (is (equal "m1" (getf entry :id)))
    (is (equal "Model One" (getf entry :name)))
    (is (eq :none (getf (getf entry :requirement) :kind)))
    (is (getf (getf entry :capabilities) :usable))
    (let ((facts (getf (getf entry :capabilities) :facts)))
      (is (equal '(:text) (coerce (getf facts :input-modalities) 'list)))
      (is (= 65536 (getf facts :context-window)))
      (is (= 2048 (getf facts :max-output-tokens)))
      (is (eq :in-history (getf facts :system-prompt-update)))))
  ;; An unknown system-prompt value reads as leading-only, and absent capacities stay off.
  (let* ((listing (parse-model-listing
                   (listing-body (entry-json :context-window nil :max-output-tokens nil
                                             :system-prompt-update "other"))))
         (facts (getf (getf (aref (getf listing :entries) 0) :capabilities) :facts)))
    (is (eq :leading-only (getf facts :system-prompt-update)))
    (is (null (getf facts :context-window)))
    (is (null (getf facts :max-output-tokens)))))

(test an-unusable-entry-says-why
  ;; No Messages capability at all.
  (let ((entry (aref (getf (parse-model-listing (listing-body (entry-json :messages nil)))
                           :entries) 0)))
    (is (null (getf (getf entry :capabilities) :usable)))
    (is (search "anthropic_messages" (getf (getf entry :capabilities) :reason))))
  ;; Text output missing.
  (let ((entry (aref (getf (parse-model-listing
                            (listing-body (entry-json :output-modalities #("image"))))
                           :entries) 0)))
    (is (search "no text output" (getf (getf entry :capabilities) :reason))))
  ;; No supported input modality.
  (let ((entry (aref (getf (parse-model-listing
                            (listing-body (entry-json :input-modalities #("audio"))))
                           :entries) 0)))
    (is (search "no input modality" (getf (getf entry :capabilities) :reason))))
  ;; An invalid capacity.
  (let ((entry (aref (getf (parse-model-listing
                            (listing-body (entry-json :context-window 0)))
                           :entries) 0)))
    (is (search "invalid context_window" (getf (getf entry :capabilities) :reason)))))

(test a-requirement-is-read-under-the-product-token
  (let ((entry (aref (getf (parse-model-listing
                            (listing-body (entry-json :requirement "2.0.0")))
                           :entries) 0)))
    (is (eq :min-version (getf (getf entry :requirement) :kind)))
    (is (equal "2.0.0" (getf (getf entry :requirement) :version))))
  ;; An empty minimum is invalid, not a requirement.
  (let ((entry (aref (getf (parse-model-listing
                            (listing-body (entry-json :requirement "")))
                           :entries) 0)))
    (is (eq :invalid (getf (getf entry :requirement) :kind)))))

(test rows-without-a-usable-id-are-skipped
  (let ((listing (parse-model-listing
                  (listing-body (entry-json :id "m1")
                                (entry-json :id "")
                                (entry-json :id "m1")))))
    (is (= 1 (length (getf listing :entries))))
    (is (= 2 (getf listing :skipped)))))

(test a-body-that-is-not-a-listing-is-refused
  (flet ((code-of (body)
           (handler-case (progn (parse-model-listing body) nil)
             (eikonal.harness.llm.llm:llm-error (condition)
               (eikonal.harness.llm.llm:harness.error.code condition)))))
    (is (equal "INVALID_RESPONSE" (code-of (list "models" (vector)))))
    (is (equal "INVALID_RESPONSE" (code-of (listing-body))))
    (is (equal "INVALID_RESPONSE" (code-of (listing-body (list "no_id" "x")))))))

;;; ---------------------------------------------------------------------------
;;; The account refusals
;;;

(defun code-and-message (thunk)
  "The LLM error THUNK raises, as a plist of :code and :message."
  (handler-case (progn (funcall thunk) nil)
    (eikonal.harness.llm.llm:llm-error (condition)
      (list :code (eikonal.harness.llm.llm:harness.error.code condition)
            :message (eikonal.harness.llm.llm:harness.error.message condition)))))

(test a-refused-model-names-the-version-or-its-absence
  ;; An upgrade requirement names the version to install.
  (let* ((caught (code-and-message
                  (lambda () (refuse-model "deepseek-chat"
                                           (list :kind :upgrade-required :required-version "2.0.0")
                                           "1.0.0")))))
    (is (equal "CLIENT_UPGRADE_REQUIRED" (getf caught :code)))
    (is (search "2.0.0" (getf caught :message)))
    (is (search "1.0.0" (getf caught :message))))
  ;; An unsupported model says so.
  (let* ((caught (code-and-message
                  (lambda () (refuse-model "mystery" (list :kind :unsupported) "1.0.0")))))
    (is (equal "MODEL_UNSUPPORTED" (getf caught :code)))
    (is (search "mystery" (getf caught :message))))
  ;; No refusal means the model runs.
  (is (null (refuse-model "deepseek-chat" nil "1.0.0"))))

(test an-account-request-needs-a-token
  (let ((caught (code-and-message (lambda () (authentication nil)))))
    (is (equal "ACCOUNT_SIGN_IN_REQUIRED" (getf caught :code)))
    (is (search "Sign in to DeepSeek" (getf caught :message))))
  ;; A token travels in its own header.
  (is (equal '(("x-dsh-auth-token" . "t"))
             (getf (authentication "t") :headers))))

(test a-quota-or-token-failure-belongs-to-the-account
  (is (equal "ACCOUNT_QUOTA"
             (getf (map-request-error eikonal.harness.llm.llm:+quota-exceeded-code+ "quota" 200) :code)))
  (is (equal "ACCOUNT_TOKEN_INVALID"
             (getf (map-request-error "OTHER" "unauthorized" 401) :code)))
  ;; Any other failure is kept as it is.
  (is (null (map-request-error "OTHER" "boom" 500))))

;;; ---------------------------------------------------------------------------
;;; The listing cache
;;;

(defparameter +settings+ (list :url "https://api.deepseek.com/models"
                               :timeout-ms 5000 :max-age-ms 600000))

(defparameter +listing+ (list :entries (vector (list :id "m1")) :skipped 0))

(test a-first-access-waits-and-a-signed-out-access-publishes-nothing
  (let ((catalog (make-account-model-catalog)))
    ;; Signed out: no listing and nothing to do.
    (let ((view (catalog-view catalog +settings+ nil 0)))
      (is (null (getf view :signed-in-p)))
      (is (null (getf view :listing)))
      (is (eq :none (getf view :action))))
    ;; Signed in, nothing loaded yet: the caller waits for the first load.
    (let ((view (catalog-view catalog +settings+ "token-1" 0)))
      (is (getf view :signed-in-p))
      (is (eq :wait (getf view :action))))))

(test a-stale-listing-refreshes-in-the-background
  (let ((catalog (make-account-model-catalog)))
    (catalog-view catalog +settings+ "token-1" 0)
    (let ((generation (catalog-begin-load catalog)))
      (is (integerp generation))
      (is (catalog-record-load catalog generation +listing+ 1000)))
    ;; Fresh.
    (let ((view (catalog-view catalog +settings+ "token-1" 1000)))
      (is (eq :none (getf view :action)))
      (is (equal +listing+ (getf view :listing))))
    ;; Exactly the max age counts as stale.
    (let ((view (catalog-view catalog +settings+ "token-1" 601000)))
      (is (eq :refresh (getf view :action))))))

(test a-changed-credential-drops-the-previous-listing
  (let ((catalog (make-account-model-catalog)))
    (catalog-view catalog +settings+ "token-1" 0)
    (let ((generation (catalog-begin-load catalog)))
      (catalog-record-load catalog generation +listing+ 0))
    (is (equal +listing+ (getf (catalog-view catalog +settings+ "token-1" 0) :listing)))
    ;; A different token rescopes: the old listing is gone and a load is needed.
    (let ((view (catalog-view catalog +settings+ "token-2" 0)))
      (is (null (getf view :listing)))
      (is (eq :wait (getf view :action))))))

(test a-superseded-load-changes-nothing
  (let ((catalog (make-account-model-catalog)))
    (catalog-view catalog +settings+ "token-1" 0)
    (let ((stale (catalog-begin-load catalog)))
      ;; The scope moves on while the load is in flight.
      (catalog-view catalog +settings+ "token-2" 0)
      (is (null (catalog-record-load catalog stale +listing+ 0)))
      (is (null (getf (catalog-current catalog) :listing))))))

(test the-first-failure-of-a-streak-warns-once
  (let ((catalog (make-account-model-catalog)))
    (catalog-view catalog +settings+ "token-1" 0)
    (let ((generation (catalog-begin-load catalog)))
      ;; No previous listing: the bundled catalog is the fallback.
      (is (equal "using the bundled catalog"
                 (getf (catalog-record-failure catalog generation 10) :warning))))
    (let ((generation (catalog-begin-load catalog)))
      (is (null (getf (catalog-record-failure catalog generation 20) :warning))))
    ;; A successful load clears the streak, so the next failure warns again.
    (let ((generation (catalog-begin-load catalog)))
      (catalog-record-load catalog generation +listing+ 30))
    (let ((generation (catalog-begin-load catalog)))
      (is (equal "keeping the previous catalog"
                 (getf (catalog-record-failure catalog generation 40) :warning))))))

(test a-single-flight-load-is-not-started-twice
  (let ((catalog (make-account-model-catalog)))
    (catalog-view catalog +settings+ "token-1" 0)
    (is (integerp (catalog-begin-load catalog)))
    ;; While one load is in flight a second start answers nothing.
    (is (null (catalog-begin-load catalog)))))
