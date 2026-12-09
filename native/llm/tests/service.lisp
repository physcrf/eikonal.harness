;;;; service.lisp --- the LLM service: registry, exact resolution, dispatch
;;;;
;;;; The fixtures below are shared with TOPOLOGY.LISP, which is loaded after this
;;;; file: the adapter a test drives is the same shape whether the test is about
;;;; a call or about a registry event.

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defparameter +script+
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text "hi")
          (list :type :block-end :index 0 :block (list :type :text :text "hi"))
          (list :type :finish :reason (list :kind :stop)))
  "The chunk script a stub adapter replays when it is given no stream of its own.")

(defclass stub-adapter (llm-adapter)
  ((provider-info-fn :initarg :provider-info :initform nil)
   (retry-policy-fn :initarg :retry-policy :initform nil)
   (pricing-fn :initarg :pricing :initform nil)
   (models-fn :initarg :models :initform nil)
   (resolve-fn :initarg :resolve :initform nil)
   (prepare-fn :initarg :prepare :initform nil)
   (stream-fn :initarg :stream
              :initform (lambda (options) (declare (ignore options)) +script+))
   (last-options :initform nil :accessor stub-adapter-last-options))
  (:documentation
   "A programmable adapter: each slot holds the function answering one operation.

An operation with no function falls through to the base method, so `:STREAM NIL`
is how a test reaches the base method's refusal.  The original's specs subclass
LlmAdapter once per behaviour; one adapter driven by closures says the same thing
in one class, and CALL-NEXT-METHOD keeps every default reachable."))

(defmethod adapter-provider-info ((adapter stub-adapter) provider)
  (let ((function (slot-value adapter 'provider-info-fn)))
    (if function (funcall function provider) (call-next-method))))

(defmethod adapter-provider-retry-policy ((adapter stub-adapter) provider)
  (let ((function (slot-value adapter 'retry-policy-fn)))
    (if function (funcall function provider) (call-next-method))))

(defmethod adapter-image-request-pricing ((adapter stub-adapter) provider model)
  (let ((function (slot-value adapter 'pricing-fn)))
    (if function (funcall function provider model) (call-next-method))))

(defmethod adapter-list-models ((adapter stub-adapter) provider)
  (let ((function (slot-value adapter 'models-fn)))
    (if function (funcall function provider) (call-next-method))))

(defmethod adapter-resolve-model ((adapter stub-adapter) provider model &optional signal)
  (let ((function (slot-value adapter 'resolve-fn)))
    (if function (funcall function provider model signal) (call-next-method))))

(defmethod adapter-prepare-call ((adapter stub-adapter) provider model &optional signal)
  (let ((function (slot-value adapter 'prepare-fn)))
    (if function (funcall function provider model signal) (call-next-method))))

(defmethod adapter-stream ((adapter stub-adapter) options &key on-chunk)
  (setf (stub-adapter-last-options adapter) options)
  (let ((function (slot-value adapter 'stream-fn)))
    (if function (funcall function options) (call-next-method))))

(defclass host-path-store ()
  ((path :initarg :path :initform nil :reader host-path-store-path)
   (throw-p :initarg :throw-p :initform nil :reader host-path-store-throw-p))
  (:documentation
   "The attachment store's seam, the way a test provider answers it.

The original's fixture is an object literal with one `fileHostPath` member; here
the member is a method on the generic function DSH-LLM consumes."))

(defmethod attachment-store-file-host-path ((store host-path-store) ref)
  (declare (ignore ref))
  (if (host-path-store-throw-p store)
      (error "invalid ref")
      (host-path-store-path store)))

(defclass mapping-filesystem ()
  ((path :initarg :path :reader mapping-filesystem-path))
  (:documentation "The filesystem provider's seam, answering one fixed mapping."))

(defmethod filesystem-process-path-from-host-path ((filesystem mapping-filesystem) host-path)
  (declare (ignore host-path))
  (mapping-filesystem-path filesystem))

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun setup (&key attachments fs)
  "A root context carrying the native LLM service, plus its two capabilities.

ATTACHMENTS and FS are constructor arguments of the native runtime, which is how
the source's `ctx.get' lookups became injected dependencies.  They are also
provided under the original strings so a fixture that reads them from the tree
still finds them; the seam itself no longer does."
  (let ((ctx (host:make-context)))
    (when attachments (host:context-provide ctx "attachments" attachments))
    (when fs (host:context-provide ctx "fs" fs))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm
     ctx :attachments attachments :filesystem fs)
    ctx))

(defun signal-code (thunk)
  "The code of the LLM-ERROR THUNK signals, or NIL when it returns.

A refusal is pinned by its machine code rather than by its message, which is what
a caller routes on."
  (handler-case (progn (funcall thunk) nil)
    (llm-error (condition) (harness.error.code condition))))

(defun request (config &key provider model (messages #()))
  "CONFIG with MESSAGES appended, and PROVIDER or MODEL overridden when given.

The overrides exist so a test can state a request that drifted from the config a
prepared call captured."
  (let ((result config))
    (when provider (setf result (eikonal.harness.native.llm::%plist-put result :provider provider)))
    (when model (setf result (eikonal.harness.native.llm::%plist-put result :model model)))
    (append result (list :messages messages))))

(defun terminal-reason (chunks)
  "The finish reason of CHUNKS' last chunk."
  (stream-chunk-reason (aref chunks (1- (length chunks)))))

(defun terminal-failure (chunks)
  "The failure plist CHUNKS ended with."
  (finish-reason-failure (terminal-reason chunks)))

(defun reasoning-model-resolver (efforts &optional default)
  "A resolve function answering EFFORTS and DEFAULT for every exact model."
  (lambda (provider model signal)
    (declare (ignore signal))
    (let ((reasoning (list :efforts efforts)))
      (when default (setf reasoning (append reasoning (list :default-effort default))))
      (list :provider provider :id model :name model :reasoning reasoning))))

(defparameter +standard-efforts+ (vector (list :id "standard" :name "Standard")))

(defparameter +high-efforts+ (vector (list :id "high" :name "High")))

(defparameter +ultra-efforts+
  (vector (list :id "standard" :name "Standard")
          (list :id "ultra" :name "Ultra" :description "Largest budget")))

;;; ---------------------------------------------------------------------------
;;; The typed error
;;; ---------------------------------------------------------------------------

(test an-llm-error-carries-its-code-and-extends-the-harness-base
  (let* ((cause (make-condition 'simple-error :format-control "root cause"))
         (condition (make-llm-error "boom" "AUTH" :cause cause)))
    (is (typep condition 'error))
    (is (is-harness-error condition))
    (is (same "boom" (harness.error.message condition)))
    (is (same "AUTH" (harness.error.code condition)))
    (is (eq cause (harness.error.cause condition)))
    (is (same "llm-error" (string-downcase (class-name (class-of condition)))))))

(test an-llm-error-refuses-non-serializable-facts-at-construction
  ;; A bad message or code is a programming error, not a failure a caller could
  ;; route on, so the refusal is a plain error naming the offending argument.
  (dolist (thunk (list (lambda () (make-llm-error "" "RATE_LIMIT"))
                       (lambda () (make-llm-error "busy" ""))
                       (lambda () (make-llm-error "busy" "RATE_LIMIT" :status 42))
                       (lambda () (make-llm-error "busy" "RATE_LIMIT" :status 600))
                       (lambda () (make-llm-error "busy" "RATE_LIMIT"
                                                  :provider-retry-after-ms :forever))
                       (lambda () (make-llm-error "busy" "RATE_LIMIT"
                                                  :provider-retry-after-ms 0))
                       (lambda () (make-llm-error "busy" "RATE_LIMIT" :request-id ""))
                       (lambda () (make-llm-error "busy" "RATE_LIMIT" :request-id 1))))
    (is (typep (error-text thunk) 'string)))
  (is (search "message" (error-text (lambda () (make-llm-error 1 "X")))))
  (is (search "code" (error-text (lambda () (make-llm-error "busy" 1)))))
  (is (search "status" (error-text (lambda () (make-llm-error "busy" "X" :status 42)))))
  (is (search "providerRetryAfterMs"
              (error-text (lambda () (make-llm-error "busy" "X"
                                                     :provider-retry-after-ms :forever)))))
  (is (search "requestId" (error-text (lambda () (make-llm-error "busy" "X" :request-id ""))))))

(test an-llm-error-snapshots-the-facts-it-stated
  (is (same (list :message "provider busy" :code "RATE_LIMIT"
                  :status 429 :provider-retry-after-ms 1500 :request-id "req-7")
            (llm-error-failure (make-llm-error "provider busy" "RATE_LIMIT"
                                               :status 429
                                               :provider-retry-after-ms 1500
                                               :request-id "req-7"))))
  ;; A member the caller did not state stays absent, however the condition was
  ;; built: the facts are read from the slots rather than stored beside them.
  (is (same (list :message "busy" :code "AUTH")
            (llm-error-failure (make-condition 'llm-error :message "busy" :code "AUTH")))))

(test assert-usable-api-key-returns-the-trimmed-key
  (is (same "sk-abc" (assert-usable-api-key "  sk-abc  " "llm-deepseek" "DEEPSEEK_API_KEY"))))

(test assert-usable-api-key-refuses-a-blank-credential
  (is (search "llm-deepseek: the API key resolved from DEEPSEEK_API_KEY is blank"
              (error-text (lambda () (assert-usable-api-key "   " "llm-deepseek" "DEEPSEEK_API_KEY"))))))

(test assert-usable-api-key-refuses-an-unusable-credential
  (let ((condition (handler-case (assert-usable-api-key "sk-😀" "llm-pi-ai" "ACME_API_KEY")
                     (llm-error (condition) condition))))
    (is (same +invalid-credential-code+ (harness.error.code condition)))
    (is (search "llm-pi-ai" (harness.error.message condition)))
    (is (search "ACME_API_KEY" (harness.error.message condition)))))

(test assert-usable-api-key-never-echoes-the-key-it-refuses
  (is (not (search "supersecret"
                   (error-text (lambda () (assert-usable-api-key "sk-😀supersecret"
                                                                 "llm-deepseek"
                                                                 "DEEPSEEK_API_KEY")))))))

;;; ---------------------------------------------------------------------------
;;; The adapter registry
;;; ---------------------------------------------------------------------------

(test routes-stream-to-the-registered-adapter
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "test-provider") (make-instance 'stub-adapter))
    (is (same +script+
              (llm-stream ctx (list :provider "test-provider" :model "test-model"
                                    :messages #()))))))

(test trusts-the-immutable-message-creation-boundary
  ;; A hand-built request's messages already obey the creation contract; the
  ;; adapter receives their wire view, which is the same detached message.
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter))
         (message (create-message :user
                                  (vector (list :type :text :text "hello"))
                                  (list :kind :user))))
    (llm-register-adapter ctx (list "test-provider") adapter)
    (llm-stream ctx (list :provider "test-provider" :model "test-model"
                          :messages (vector message)))
    (is (equalp (encode-message message)
                (aref (getf (stub-adapter-last-options adapter) :messages) 0)))))

(test captures-provider-owned-retry-policy-and-defaults-omission
  (let* ((ctx (setup))
         (configured (resolve-retry-policy (list :mode :always) "test retryPolicy"))
         (adapter (make-instance 'stub-adapter
                                 :retry-policy (lambda (provider)
                                                 (and (equal provider "configured") configured)))))
    (llm-register-adapter ctx (list "configured" "defaulted") adapter)
    (is (eq configured (llm-provider-retry-policy ctx "configured")))
    (let ((defaulted (llm-provider-retry-policy ctx "defaulted")))
      (is (eq :normal (retry-policy-mode defaulted)))
      (is (= 5 (retry-policy-max-retries defaulted))))
    (is (same "NO_ADAPTER" (signal-code (lambda () (llm-provider-retry-policy ctx "missing")))))))

(test keeps-a-prepared-registration-and-retry-policy-after-route-replacement
  (let* ((ctx (setup))
         (old-policy (resolve-retry-policy (list :mode :always) "old retryPolicy"))
         (new-policy (resolve-retry-policy (list :mode :normal :max-retries 0) "new retryPolicy"))
         (old-failure (make-llm-error "old route failed" "AUTH"))
         (dispose-old (llm-register-adapter
                       ctx (list "route")
                       (make-instance 'stub-adapter
                                      :retry-policy (lambda (provider)
                                                      (declare (ignore provider)) old-policy)
                                      :stream (lambda (options)
                                                (declare (ignore options))
                                                (error old-failure)))))
         (prepared (llm-prepare-call ctx (list :provider "route" :model "model"))))
    (funcall dispose-old)
    (llm-register-adapter ctx (list "route")
                          (make-instance 'stub-adapter
                                         :retry-policy (lambda (provider)
                                                         (declare (ignore provider)) new-policy)))
    (let ((chunks (funcall (getf prepared :stream) (request (getf prepared :config)))))
      (is (same (list :message "old route failed" :code "AUTH") (terminal-failure chunks))))
    (is (eq old-policy (getf prepared :retry-policy)))
    (is (eq new-policy (llm-provider-retry-policy ctx "route")))))

(test removes-the-adapter-when-the-returned-disposer-is-called
  (let* ((ctx (setup))
         (dispose (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))))
    (is (same (vector (list :id "m1" :name "m1")) (llm-list-providers ctx)))
    (funcall dispose)
    (is (same #() (llm-list-providers ctx)))))

(test rejects-a-duplicate-adapter-registration
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))
    (let ((condition (handler-case (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))
                       (llm-error (condition) condition))))
      (is (typep condition 'llm-error))
      (is (search "already registered" (harness.error.message condition)))
      (is (same "DUPLICATE_ADAPTER" (harness.error.code condition))))))

(test rejects-empty-and-internally-duplicated-provider-registrations-atomically
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter)))
    (is (same "INVALID_ADAPTER"
              (signal-code (lambda () (llm-register-adapter ctx '() adapter)))))
    (is (same "INVALID_ADAPTER"
              (signal-code (lambda () (llm-register-adapter ctx (list "") adapter)))))
    (is (same "DUPLICATE_ADAPTER"
              (signal-code (lambda () (llm-register-adapter ctx (list "first" "first") adapter)))))
    (is (same #() (llm-list-providers ctx)))))

(test re-registers-a-provider-after-its-prior-registration-is-disposed
  (let* ((ctx (setup)))
    (let ((dispose (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))))
      (is (same (vector (list :id "m1" :name "m1")) (llm-list-providers ctx)))
      (funcall dispose)
      (is (same #() (llm-list-providers ctx))))
    ;; The duplicate check is not wedged: the same route registers cleanly again.
    (let ((dispose-again (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))))
      (is (same (vector (list :id "m1" :name "m1")) (llm-list-providers ctx)))
      (funcall dispose-again)
      (is (same #() (llm-list-providers ctx))))))

(test refuses-to-replace-routes-on-a-released-registration
  ;; The leak this prevents: the effect's disposer has run, so a route added
  ;; afterwards would sit in the registry with nothing left to release it.
  (let* ((ctx (setup)))
    (multiple-value-bind (dispose replace)
        (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))
      (funcall dispose)
      (is (same "REGISTRATION_DISPOSED" (signal-code (lambda () (funcall replace (list "leaked"))))))
      (is (same #() (llm-list-providers ctx))))))

(test allows-an-empty-route-set-on-a-live-registration
  ;; The settings-section-emptied case: legal, and it must not be mistaken for
  ;; disposal by the guard above.
  (let* ((ctx (setup)))
    (multiple-value-bind (dispose replace)
        (llm-register-adapter ctx (list "m1") (make-instance 'stub-adapter))
      (funcall replace '())
      (is (same #() (llm-list-providers ctx)))
      (funcall replace (list "m2"))
      (is (same (vector (list :id "m2" :name "m2")) (llm-list-providers ctx)))
      (funcall dispose)
      (is (same #() (llm-list-providers ctx))))))

(test rejects-invalid-provider-metadata-atomically
  (dolist (metadata (list (list :id 1 :name "Name")
                          (list :id "other" :name "Name")
                          (list :id "route" :name 1)
                          (list :id "route" :name "")))
    (let* ((ctx (setup))
           (adapter (make-instance 'stub-adapter
                                   :provider-info (lambda (provider)
                                                    (declare (ignore provider)) metadata))))
      (is (same "INVALID_ADAPTER"
                (signal-code (lambda () (llm-register-adapter ctx (list "route") adapter))))
          (format nil "~s should be refused" metadata))
      (is (same #() (llm-list-providers ctx))))))

(test unregisters-adapters-when-the-owning-fiber-is-disposed
  (let* ((ctx (setup))
         (fiber (host:context-inject
                 ctx (list 'llm)
                 (lambda (inner config)
                   (declare (ignore config))
                   (llm-register-adapter inner
                                         (list "scoped-model")
                                         (make-instance 'stub-adapter))))))
    (is (same (vector (list :id "scoped-model" :name "scoped-model")) (llm-list-providers ctx)))
    (host:fiber-dispose fiber)
    (is (same #() (llm-list-providers ctx)))))

;;; ---------------------------------------------------------------------------
;;; Failures at the adapter boundary
;;; ---------------------------------------------------------------------------

(test normalizes-an-unregistered-provider-to-a-terminal-failure
  (let* ((ctx (setup))
         (chunks (llm-stream ctx (list :provider "nope" :model "any-model" :messages #()))))
    (is (= 1 (length chunks)))
    (is (eq :finish (stream-chunk-type (aref chunks 0))))
    (is (eq :error (finish-reason-kind (terminal-reason chunks))))
    (is (same "NO_ADAPTER" (getf (terminal-failure chunks) :code)))
    (is (search "no adapter registered" (getf (terminal-failure chunks) :message)))))

(test normalizes-a-synchronous-adapter-dispatch-failure
  (let* ((ctx (setup))
         (failure (make-llm-error "dispatch failed" "BOUNDARY_FAILED")))
    (llm-register-adapter ctx (list "test")
                          (make-instance 'stub-adapter
                                         :stream (lambda (options)
                                                   (declare (ignore options))
                                                   (error failure))))
    (let ((chunks (llm-stream ctx (list :provider "test" :model "test" :messages #()))))
      (is (same (list :message "dispatch failed" :code "BOUNDARY_FAILED")
                (terminal-failure chunks)))
      (is (eq :error (finish-reason-kind (terminal-reason chunks)))))))

(test normalizes-a-base-adapter-that-implements-nothing
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "test") (make-instance 'stub-adapter :stream nil))
    (let ((chunks (llm-stream ctx (list :provider "test" :model "test" :messages #()))))
      (is (search "does not implement STREAM" (getf (terminal-failure chunks) :message)))
      (is (same "UNKNOWN" (getf (terminal-failure chunks) :code))))))

(test preserves-structured-llm-error-facts-in-the-terminal-failure
  (let* ((ctx (setup))
         (failure (make-llm-error "provider busy" "RATE_LIMIT"
                                  :status 429 :provider-retry-after-ms 1500
                                  :request-id "req-7")))
    (llm-register-adapter ctx (list "test")
                          (make-instance 'stub-adapter
                                         :stream (lambda (options)
                                                   (declare (ignore options))
                                                   (error failure))))
    (is (same (list :message "provider busy" :code "RATE_LIMIT" :status 429
                    :provider-retry-after-ms 1500 :request-id "req-7")
              (terminal-failure (llm-stream ctx (list :provider "test" :model "test"
                                                      :messages #())))))))

(test normalizes-an-arbitrary-adapter-failure-with-the-unknown-code
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "test")
                          (make-instance 'stub-adapter
                                         :stream (lambda (options)
                                                   (declare (ignore options))
                                                   (error "plain provider failure"))))
    (is (same (list :message "plain provider failure" :code "UNKNOWN")
              (terminal-failure (llm-stream ctx (list :provider "test" :model "test"
                                                      :messages #())))))))

(test maps-an-adapter-failure-to-aborted-when-the-request-signal-aborted
  (let* ((ctx (setup))
         (signal (eikonal.harness.util.timeout:make-abort-signal)))
    (llm-register-adapter ctx (list "test")
                          (make-instance 'stub-adapter
                                         :stream (lambda (options)
                                                   (declare (ignore options))
                                                   (error "stopped"))))
    (eikonal.harness.util.timeout:abort-signal-abort signal "cancelled")
    (let ((chunks (llm-stream ctx (list :provider "test" :model "test" :messages #()
                                        :signal signal))))
      (is (eq :aborted (finish-reason-kind (terminal-reason chunks))))
      (is (same (list :message "stopped" :code "UNKNOWN") (terminal-failure chunks))))))

(test leaves-a-waterfall-listener-failure-signalled
  ;; A listener runs above the adapter boundary, so its failure is not a provider
  ;; failure and must not be flattened into a finish chunk.
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "test") (make-instance 'stub-adapter))
    (host:context-on ctx 'llm/stream
                       (lambda (options next)
                         (declare (ignore options next))
                         (error "middleware failed")))
    (is (same "middleware failed"
              (error-text (lambda () (llm-stream ctx (list :provider "test" :model "test"
                                                           :messages #()))))))))

;;; ---------------------------------------------------------------------------
;;; The catalog and exact model resolution
;;; ---------------------------------------------------------------------------

(test discovers-detached-provider-and-advisory-model-metadata
  (let* ((ctx (setup))
         (provider (list :id "catalog" :name "Catalog Provider"))
         (model (list :provider "catalog" :id "fast" :name "Fast"
                      :description "Low latency" :input-modalities #("text")))
         (adapter (make-instance 'stub-adapter
                                 :provider-info (lambda (name)
                                                  (declare (ignore name)) provider)
                                 :models (lambda (name)
                                           (declare (ignore name)) (vector model)))))
    (llm-register-adapter ctx (list "catalog") adapter)
    (let ((providers (llm-list-providers ctx))
          (models (llm-list-models ctx "catalog")))
      (is (same (vector provider) providers))
      (is (same (vector model) models))
      (is (not (eq (getf (aref models 0) :input-modalities) (getf model :input-modalities))))
      ;; A caller mutating what it got, and the adapter mutating what it gave,
      ;; both leave the registry's own copy alone; the catalog itself is the
      ;; adapter's, so the next read reflects the adapter's change.
      (setf (getf (aref providers 0) :name) "mutated")
      (setf (getf (aref models 0) :name) "mutated")
      (setf (getf provider :name) "source mutated")
      (setf (getf model :name) "source mutated")
      (is (same (vector (list :id "catalog" :name "Catalog Provider"))
                (llm-list-providers ctx)))
      (is (same (vector (list :provider "catalog" :id "fast" :name "source mutated"
                              :description "Low latency" :input-modalities #("text")))
                (llm-list-models ctx "catalog"))))))

(test defaults-adapters-to-their-route-name-and-an-empty-advisory-list
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "plain") (make-instance 'stub-adapter))
    (is (same (vector (list :id "plain" :name "plain")) (llm-list-providers ctx)))
    (is (same #() (llm-list-models ctx "plain")))
    (is (same "NO_ADAPTER" (signal-code (lambda () (llm-list-models ctx "missing")))))
    (is (same (list :provider "plain" :id "unlisted" :name "unlisted")
              (llm-resolve-model-info ctx "plain" "unlisted")))
    (is (same "NO_ADAPTER"
              (signal-code (lambda () (llm-resolve-model-info ctx "missing" "m")))))))

(test rejects-invalid-exact-model-metadata
  (dolist (metadata (list (list :provider 1 :id "model" :name "Model")
                          (list :provider "other" :id "model" :name "Model")
                          (list :provider "route" :id 1 :name "Model")
                          (list :provider "route" :id "other" :name "Model")
                          (list :provider "route" :id "model" :name 1)
                          (list :provider "route" :id "model" :name "")
                          (list :provider "route" :id "model" :name "Model" :description 1)))
    (let* ((ctx (setup))
           (adapter (make-instance 'stub-adapter
                                   :resolve (lambda (provider model signal)
                                              (declare (ignore provider model signal))
                                              metadata))))
      (llm-register-adapter ctx (list "route") adapter)
      (is (same "INVALID_MODEL_INFO"
                (signal-code (lambda () (llm-resolve-model-info ctx "route" "model"))))
          (format nil "~s should be refused" metadata)))))

(test preserves-modality-metadata-through-exact-model-resolution
  ;; Downstream preflights (image admission) act on this exact field; a rebuild
  ;; that drops it silently reads as "modalities unknown".
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (list :provider provider :id model :name "Model"
                                                  :input-modalities #("text" "image"))))))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same (list :provider "route" :id "model" :name "Model"
                    :input-modalities #("text" "image"))
              (llm-resolve-model-info ctx "route" "model")))))

(test resolves-detached-model-context-independently-of-catalog-membership
  (let* ((ctx (setup))
         (source (list :context-window 32000))
         (adapter (make-instance 'stub-adapter
                                 :models (lambda (name) (declare (ignore name)) #())
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (if (equal model "unlisted")
                                                (list :provider provider :id model :name model
                                                      :context source)
                                                (list :provider provider :id model :name model))))))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((resolved (llm-resolve-model-info ctx "route" "unlisted")))
      (is (same (list :context-window 32000) (getf resolved :context)))
      (setf (getf source :context-window) 64000)
      (is (same (list :context-window 32000) (getf resolved :context))))
    (is (same (list :provider "route" :id "other" :name "other")
              (llm-resolve-model-info ctx "route" "other")))))

(test rejects-invalid-adapter-model-context
  (dolist (context-window (list 0 -1 1.5))
    (let* ((ctx (setup))
           (adapter (make-instance 'stub-adapter
                                   :resolve (lambda (provider model signal)
                                              (declare (ignore signal))
                                              (list :provider provider :id model :name model
                                                    :context (list :context-window context-window))))))
      (llm-register-adapter ctx (list "route") adapter)
      (is (same "INVALID_MODEL_CONTEXT"
                (signal-code (lambda () (llm-resolve-model-info ctx "route" "model"))))
          (format nil "contextWindow ~s should be refused" context-window)))))

(test captures-a-declared-in-history-system-prompt-update-and-rejects-any-other
  (let* ((ctx (setup))
         (modes (let ((table (make-hash-table :test 'equal)))
                  (setf (gethash "capable" table) :in-history)
                  (setf (gethash "bogus" table) "leading")
                  table))
         (adapter (make-instance 'stub-adapter
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (let ((resolved (list :provider provider :id model :name model)))
                                              (let ((mode (gethash model modes)))
                                                (when mode
                                                  (setf resolved (append resolved
                                                                         (list :system-prompt-update mode)))))
                                              resolved)))))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same (list :provider "route" :id "capable" :name "capable" :system-prompt-update :in-history)
              (llm-resolve-model-info ctx "route" "capable")))
    (is (same (list :provider "route" :id "plain" :name "plain")
              (llm-resolve-model-info ctx "route" "plain")))
    (is (same "INVALID_MODEL_INFO"
              (signal-code (lambda () (llm-resolve-model-info ctx "route" "bogus")))))
    (let ((capable (llm-prepare-call ctx (list :provider "route" :model "capable")))
          (plain (llm-prepare-call ctx (list :provider "route" :model "plain"))))
      (is (eq :in-history (getf capable :system-prompt-update)))
      (is (null (getf plain :system-prompt-update))))))

(test rejects-invalid-model-metadata
  (dolist (metadata (list (list :provider 1 :id "m" :name "M")
                          (list :provider "other" :id "m" :name "M")
                          (list :provider "route" :id 1 :name "M")
                          (list :provider "route" :id "" :name "M")
                          (list :provider "route" :id "m" :name 1)
                          (list :provider "route" :id "m" :name "")
                          (list :provider "route" :id "m" :name "M" :description 1)))
    (let* ((ctx (setup))
           (adapter (make-instance 'stub-adapter
                                   :models (lambda (name) (declare (ignore name)) (vector metadata)))))
      (llm-register-adapter ctx (list "route") adapter)
      (is (same "INVALID_CATALOG" (signal-code (lambda () (llm-list-models ctx "route"))))
          (format nil "~s should be refused" metadata)))))

(test rejects-duplicate-model-ids-in-one-catalog
  (let* ((ctx (setup))
         (model (list :provider "route" :id "same" :name "Same"))
         (adapter (make-instance 'stub-adapter
                                 :models (lambda (name)
                                           (declare (ignore name)) (vector model model)))))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same "INVALID_CATALOG" (signal-code (lambda () (llm-list-models ctx "route")))))))

(test resolves-detached-reasoning-metadata-and-materializes-its-default
  (let* ((ctx (setup))
         (source (list :efforts (vector (list :id "standard" :name "Standard")
                                        (list :id "ultra" :name "Ultra"
                                              :description "Largest budget"))
                       :default-effort "standard"))
         (adapter (make-instance
                   'stub-adapter
                   :resolve (lambda (provider model signal)
                              (declare (ignore signal))
                              (if (equal model "providerDefault")
                                  (list :provider provider :id model :name model
                                        :reasoning (list :efforts +standard-efforts+))
                                  (list :provider provider :id model :name model
                                        :reasoning source))))))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((resolved (llm-resolve-model-info ctx "route" "model")))
      (is (same source (getf resolved :reasoning)))
      (setf (getf (aref (getf source :efforts) 0) :name) "mutated")
      (is (same "Standard"
                (getf (aref (getf (getf resolved :reasoning) :efforts) 0) :name))))
    (is (same (list :provider "route" :model "model" :reasoning-effort "standard")
              (llm-resolve-call-config ctx (list :provider "route" :model "model"))))
    (let ((explicit (list :provider "route" :model "model" :reasoning-effort "ultra")))
      (is (eq explicit (llm-resolve-call-config ctx explicit))))
    (let ((provider-default (list :provider "route" :model "providerDefault")))
      (is (eq provider-default (llm-resolve-call-config ctx provider-default))))))

(test materializes-an-adapter-owned-max-tokens-default-while-preserving-an-explicit-cap
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (list :provider provider :id model :name model
                                                  :default-max-tokens 256000)))))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same (list :provider "route" :id "model" :name "model" :default-max-tokens 256000)
              (llm-resolve-model-info ctx "route" "model")))
    (is (same (list :provider "route" :model "model" :max-tokens 256000)
              (llm-resolve-call-config ctx (list :provider "route" :model "model"))))
    (is (same (list :max-tokens t)
              (getf (llm-prepare-call ctx (list :provider "route" :model "model"))
                    :adapter-defaults)))
    (let ((explicit (list :provider "route" :model "model" :max-tokens 8192)))
      (is (eq explicit (llm-resolve-call-config ctx explicit))))
    (is (same '() (getf (llm-prepare-call ctx (list :provider "route" :model "model"
                                                    :max-tokens 8192))
                        :adapter-defaults)))))

(test rejects-invalid-adapter-owned-default-max-tokens
  (dolist (default-max-tokens (list 0 1.5 9007199254740992))
    (let* ((ctx (setup))
           (adapter (make-instance 'stub-adapter
                                   :resolve (lambda (provider model signal)
                                              (declare (ignore signal))
                                              (list :provider provider :id model :name model
                                                    :default-max-tokens default-max-tokens)))))
      (llm-register-adapter ctx (list "route") adapter)
      (is (same "INVALID_MODEL_MAX_TOKENS"
                (signal-code (lambda () (llm-resolve-model-info ctx "route" "model"))))
          (format nil "maxTokens ~s should be refused" default-max-tokens)))))

(test rejects-invalid-model-reasoning-metadata
  (dolist (reasoning (list (list :efforts #())
                           (list :efforts (vector (list :id "" :name "Empty")))
                           (list :efforts (vector (list :id "valid" :name "")))
                           (list :efforts (vector (list :id "valid" :name "Valid" :description 1)))
                           (list :efforts (vector (list :id "same" :name "One")
                                                  (list :id "same" :name "Two")))
                           (list :efforts +standard-efforts+ :default-effort "other")))
    (let* ((ctx (setup))
           (adapter (make-instance 'stub-adapter
                                   :resolve (lambda (provider model signal)
                                              (declare (ignore signal))
                                              (list :provider provider :id model :name model
                                                    :reasoning reasoning)))))
      (llm-register-adapter ctx (list "route") adapter)
      (is (same "INVALID_MODEL_REASONING"
                (signal-code (lambda () (llm-resolve-model-info ctx "route" "model"))))
          (format nil "~s should be refused" reasoning)))))

(test rejects-unsupported-reasoning-efforts-without-clamping
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (list :provider provider :id model :name model
                                                  :reasoning (list :efforts
                                                                   (vector (list :id "ultra"
                                                                                 :name "Ultra"))))))))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same "UNSUPPORTED_REASONING_EFFORT"
              (signal-code (lambda () (llm-resolve-call-config
                                       ctx (list :provider "route" :model "model"
                                                 :reasoning-effort "standard"))))))
    ;; A model that declares no reasoning metadata at all refuses an explicit
    ;; effort the same way, rather than dropping it.
    (is (same "UNSUPPORTED_REASONING_EFFORT"
              (signal-code (lambda () (llm-resolve-call-config
                                       ctx (list :provider "route" :model "plain"
                                                 :reasoning-effort "standard"))))))))

(test resolves-reasoning-defaults-at-the-final-adapter-boundary-after-a-waterfall
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter
                                 :resolve (reasoning-model-resolver +standard-efforts+ "standard"))))
    (llm-register-adapter ctx (list "routed") adapter)
    (let ((dispose (host:context-on ctx 'llm/stream
                                      (lambda (options next)
                                        (setf (getf options :provider) "routed")
                                        (funcall next)))))
      (llm-stream ctx (list :provider "initial" :model "model" :messages #()))
      (is (same "standard" (getf (stub-adapter-last-options adapter) :reasoning-effort)))
      (funcall dispose))
    (llm-stream ctx (list :provider "routed" :model "model" :messages #()))
    (is (same "standard" (getf (stub-adapter-last-options adapter) :reasoning-effort)))))

(test passes-cancellation-through-exact-model-resolution
  (let* ((ctx (setup))
         (seen nil)
         (signal (eikonal.harness.util.timeout:make-abort-signal))
         (adapter (make-instance
                   'stub-adapter
                   :resolve (lambda (provider model signal)
                              (setf seen signal)
                              (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
                                (error "reasoning aborted"))
                              (list :provider provider :id model :name model)))))
    (llm-register-adapter ctx (list "route") adapter)
    (llm-resolve-call-config ctx (list :provider "route" :model "model") signal)
    (is (eq signal seen))
    (eikonal.harness.util.timeout:abort-signal-abort signal "cancel reasoning")
    (is (same "reasoning aborted"
              (error-text (lambda () (llm-resolve-call-config
                                      ctx (list :provider "route" :model "model") signal)))))))

;;; ---------------------------------------------------------------------------
;;; Prepared calls
;;; ---------------------------------------------------------------------------

(test prepares-a-one-shot-registration-bound-call-and-rejects-config-drift
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter
                                 :resolve (reasoning-model-resolver +high-efforts+ "high"))))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((prepared (llm-prepare-call ctx (list :provider "route" :model "model"))))
      (is (same (list :reasoning-effort t) (getf prepared :adapter-defaults)))
      (is (same "INVALID_PREPARED_CALL"
                (signal-code (lambda () (funcall (getf prepared :stream)
                                                 (request (getf prepared :config)
                                                          :model "other"))))))
      (is (same +script+ (funcall (getf prepared :stream) (request (getf prepared :config)))))
      (is (same "INVALID_PREPARED_CALL"
                (signal-code (lambda () (funcall (getf prepared :stream)
                                                 (request (getf prepared :config))))))))))

(test rejects-a-prepared-call-whose-config-a-listener-rewrote
  ;; A listener runs between the handle's own check and the adapter, so the
  ;; boundary checks again; the failure is the stream's terminal outcome.
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter
                                 :resolve (reasoning-model-resolver +high-efforts+ "high")))
         (prepared (progn (llm-register-adapter ctx (list "route") adapter)
                          (llm-prepare-call ctx (list :provider "route" :model "model")))))
    (host:context-on ctx 'llm/stream
                       (lambda (options next)
                         (setf (getf options :model) "other")
                         (funcall next)))
    (is (same (list :message "prepared LLM call config changed before adapter dispatch"
                    :code "INVALID_PREPARED_CALL")
              (terminal-failure (funcall (getf prepared :stream)
                                         (request (getf prepared :config))))))))

(test reuses-one-exact-model-lookup-for-prepared-config-and-context
  (let* ((ctx (setup))
         (resolutions 0)
         (source (list :context-window 128000))
         (adapter (make-instance
                   'stub-adapter
                   :resolve (lambda (provider model signal)
                              (declare (ignore signal))
                              (incf resolutions)
                              (list :provider provider :id model :name model
                                    :description "Resolved model"
                                    :context source
                                    :reasoning (if (equal model "no-default")
                                                   (list :efforts +high-efforts+)
                                                   (list :efforts +high-efforts+
                                                         :default-effort "high")))))))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((prepared (llm-prepare-call ctx (list :provider "route" :model "model"))))
      (setf (getf source :context-window) 64000)
      (is (same "high" (getf (getf prepared :config) :reasoning-effort)))
      (is (same (list :context-window 128000) (getf prepared :context)))
      (funcall (getf prepared :stream) (request (getf prepared :config)))
      (is (= 1 resolutions)))
    (let ((no-default (llm-prepare-call ctx (list :provider "route" :model "no-default"))))
      (is (same (list :provider "route" :model "no-default") (getf no-default :config)))
      (is (same (list :context-window 64000) (getf no-default :context)))
      (is (= 2 resolutions)))))

(test binds-adapter-owned-capabilities-and-dispatch-to-one-prepared-generation
  (let* ((ctx (setup))
         (generation "first")
         (dispatched nil)
         (adapter (make-instance
                   'stub-adapter
                   :prepare (lambda (provider model signal)
                              (declare (ignore signal))
                              (let ((captured generation))
                                (list :model (list :provider provider :id model :name model
                                                   :input-modalities #("text"))
                                      :stream (lambda (options)
                                                (declare (ignore options))
                                                (setf dispatched captured)
                                                +script+)))))))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((prepared (llm-prepare-call ctx (list :provider "route" :model "model"))))
      (setf generation "second")
      (is (same #("text") (getf prepared :input-modalities)))
      (funcall (getf prepared :stream) (request (getf prepared :config)))
      (is (same "first" dispatched)))))

;;; ---------------------------------------------------------------------------
;;; Request assembly
;;; ---------------------------------------------------------------------------

(test projects-file-blocks-through-every-host-path-outcome
  (let ((attachment (list :attachment-id (format nil "sha256:~a" (make-string 64 :initial-element #\a))
                          :name "notes.txt" :bytes 3)))
    (dolist (fixture
             (list (list :name "native tools under read-only permission"
                         :attachments (make-instance 'host-path-store :path "/host/notes.txt")
                         :fs (make-instance 'mapping-filesystem :path "/sandbox/notes.txt")
                         :expected "\"/sandbox/notes.txt\""
                         :mapped t)
                   (list :name "Code Mode under workspace-write permission"
                         :attachments (make-instance 'host-path-store :path "/host/notes.txt")
                         :fs (make-instance 'mapping-filesystem :path "/code-sandbox/notes.txt")
                         :expected "\"/code-sandbox/notes.txt\""
                         :mapped t)
                   (list :name "missing attachment service"
                         :expected "current execution environment cannot access a readable path")
                   (list :name "provider without a host path"
                         :attachments (make-instance 'host-path-store :path nil)
                         :expected "current execution environment cannot access a readable path")
                   (list :name "invalid durable reference"
                         :attachments (make-instance 'host-path-store :throw-p t)
                         :expected "current execution environment cannot access a readable path")
                   (list :name "missing filesystem mapping"
                         :attachments (make-instance 'host-path-store :path "/host/notes.txt")
                         :expected "current execution environment cannot access a readable path")))
      (let* ((ctx (setup :attachments (getf fixture :attachments) :fs (getf fixture :fs)))
             (adapter (make-instance 'stub-adapter)))
        (llm-register-adapter ctx (list "test-provider") adapter)
        (llm-stream ctx (list :provider "test-provider" :model "test-model"
                              :messages (vector
                                         (create-user-message
                                          (vector (list :type :file :attachment attachment))
                                          (list :kind :user)))))
        (let* ((message (aref (getf (stub-adapter-last-options adapter) :messages) 0))
               (block (aref (message-content message) 0)))
          (is (eq :text (content-block-type block)) (getf fixture :name))
          (is (search (getf fixture :expected) (content-block-text block))
              (getf fixture :name))
          (when (getf fixture :mapped)
            (is (search "include this saved path in the delegation prompt"
                        (content-block-text block))
                (getf fixture :name))))))))

(test projects-historical-images-to-stable-text-after-the-waterfall
  (let* ((ctx (setup))
         (seen '())
         (waterfall '())
         (attachment (list :attachment-id (format nil "sha256:~a" (make-string 64 :initial-element #\a))
                           :media-type "image/png" :bytes 3 :width 1 :height 1))
         (adapter (make-instance 'stub-adapter
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (list :provider provider :id model :name model
                                                  :input-modalities #("text")))
                                 :stream (lambda (options) (push options seen) +script+))))
    (llm-register-adapter ctx (list "route") adapter)
    (host:context-on ctx 'llm/stream
                       (lambda (options next)
                         (push options waterfall)
                         (funcall next)))
    (llm-stream ctx (list :provider "route" :model "text-only"
                          :messages (vector
                                     (create-user-message
                                      (vector (list :type :image :attachment attachment))
                                      (list :kind :plugin :plugin "test")))))
    ;; The listener sees the durable block; the adapter sees the placeholder.
    (is (same (vector (list :type :image :attachment attachment))
              (message-content (aref (getf (first waterfall) :messages) 0))))
    (is (same (vector (list :type :text
                            :text "[image omitted because this model accepts text only; attachment sha256:aaaaaaaa]"))
              (message-content (aref (getf (first seen) :messages) 0))))))

(test keeps-replay-state-when-both-providers-share-one-adapter
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter)))
    (llm-register-adapter ctx (list "historical" "target") adapter)
    (llm-stream ctx (list :provider "target" :model "new-model"
                          :messages (vector
                                     (create-assistant-message
                                      (vector (list :type :text :text "old response"))
                                      "historical" "old-model" (list :private "state")))))
    (is (same (list :kind :model :provider "historical" :model "old-model"
                    :replay-state (list :private "state"))
              (message-source (aref (getf (stub-adapter-last-options adapter) :messages) 0))))))

(test strips-replay-state-when-the-target-uses-another-adapter
  (let* ((ctx (setup))
         (target (make-instance 'stub-adapter)))
    (llm-register-adapter ctx (list "historical") (make-instance 'stub-adapter))
    (llm-register-adapter ctx (list "target") target)
    (llm-stream ctx (list :provider "target" :model "new-model"
                          :messages (vector
                                     (create-assistant-message
                                      (vector (list :type :text :text "old response"))
                                      "historical" "old-model" (list :private "state")))))
    (is (same (list :kind :model :provider "historical" :model "old-model")
              (message-source (aref (getf (stub-adapter-last-options target) :messages) 0))))))

(test strips-replay-state-without-reusing-the-request-plist
  ;; The original also freezes the rebuilt request; Common Lisp cannot, so what
  ;; this pins is that the caller's own plist is not the one the adapter sees.
  (let* ((ctx (setup))
         (target (make-instance 'stub-adapter))
         (options (list :provider "target" :model "new-model"
                        :messages (vector
                                   (create-assistant-message
                                    (vector (list :type :text :text "old response"))
                                    "historical" "old-model" (list :private "state"))))))
    (llm-register-adapter ctx (list "historical") (make-instance 'stub-adapter))
    (llm-register-adapter ctx (list "target") target)
    (llm-stream ctx options)
    (is (not (eq options (stub-adapter-last-options target))))
    (is (same (list :kind :model :provider "historical" :model "old-model")
              (message-source (aref (getf (stub-adapter-last-options target) :messages) 0))))))

;;; ---------------------------------------------------------------------------
;;; The waterfall
;;; ---------------------------------------------------------------------------

(test lets-a-waterfall-listener-wrap-the-underlying-stream
  (let* ((ctx (setup)))
    (llm-register-adapter ctx (list "test-model") (make-instance 'stub-adapter))
    (host:context-on ctx 'llm/stream
                       (lambda (options next)
                         (declare (ignore options))
                         (concatenate 'vector
                                      (vector (list :type :block-start :index 99
                                                    :block-type :text)
                                              (list :type :block-end :index 99
                                                    :block (list :type :text :text "")))
                                      (funcall next))))
    (let ((chunks (llm-stream ctx (list :provider "test-model" :model "dynamic-model"
                                        :messages #()))))
      (is (= 6 (length chunks)))
      (is (= 99 (stream-chunk-index (aref chunks 0)))))))

(test resolves-the-provider-after-a-listener-has-had-a-chance-to-route-it
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter)))
    (llm-register-adapter ctx (list "routed") adapter)
    (host:context-on ctx 'llm/stream
                       (lambda (options next)
                         (setf (getf options :provider) "routed")
                         (funcall next)))
    (llm-stream ctx (list :provider "initial" :model "m" :messages #()))
    (is (same "routed" (getf (stub-adapter-last-options adapter) :provider)))))

;;; ---------------------------------------------------------------------------
;;; The callback a streamed call carries
;;; ---------------------------------------------------------------------------

(defclass callback-adapter (stub-adapter) ()
  (:documentation
   "A stub that honors ON-CHUNK the way a streaming adapter does: it hands its
chunks over while the call is in flight and answers the empty vector, which is the
contract ADAPTER-STREAM states."))

(defmethod adapter-stream ((adapter callback-adapter) options &key on-chunk)
  (declare (ignore options))
  (if (null on-chunk)
      +script+
      (progn
        (funcall on-chunk (list :type :text-delta :index 0 :text "streamed"))
        #())))

(test on-chunk-reaches-the-adapter-through-selection-and-projection
  ;; The keyword is the port's answer to the original's async iterator: the adapter
  ;; that can produce pieces early is the one that has to know about it, so it
  ;; travels through registration, projection, and the `llm/stream` waterfall
  ;; unchanged — and a caller that asked for it gets the pieces instead of a vector.
  (let* ((ctx (setup))
         (delivered '())
         (adapter (make-instance 'callback-adapter)))
    (llm-register-adapter ctx (list "route") adapter)
    (let ((returned (llm-stream ctx (list :provider "route" :model "model")
                                :on-chunk (lambda (chunk) (push chunk delivered)))))
      (is (equal #() returned) "an adapter that honored the callback answered nothing")
      (is (same (list (list :type :text-delta :index 0 :text "streamed")) delivered)))))

(test a-dispatch-that-ignores-on-chunk-still-answers-the-whole-vector
  ;; The keyword travels only when a caller asks for one, so an adapter that knows
  ;; nothing about streaming keeps the whole-vector contract it always had.
  (let* ((ctx (setup))
         (delivered '())
         (adapter (make-instance 'stub-adapter)))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same +script+ (llm-stream ctx (list :provider "route" :model "model"))))
    ;; and the same adapter with a callback still answers its vector: it does not
    ;; honor the keyword, so nothing was delivered and nothing was lost.
    (is (same +script+ (llm-stream ctx (list :provider "route" :model "model")
                                   :on-chunk (lambda (chunk) (push chunk delivered)))))
    (is (null delivered))))

(test captures-a-declared-tool-update-mode-and-rejects-any-other
  (let* ((ctx (setup))
         (modes (let ((table (make-hash-table :test 'equal)))
                  (setf (gethash "history" table) :in-history)
                  (setf (gethash "additions" table) :addition-only)
                  (setf (gethash "bogus" table) "in-history")
                  table))
         (adapter (make-instance 'stub-adapter
                                 :resolve (lambda (provider model signal)
                                            (declare (ignore signal))
                                            (let ((resolved (list :provider provider :id model :name model)))
                                              (let ((mode (gethash model modes)))
                                                (when mode
                                                  (setf resolved (append resolved
                                                                         (list :tool-update mode)))))
                                              resolved)))))
    (llm-register-adapter ctx (list "route") adapter)
    (is (same (list :provider "route" :id "history" :name "history" :tool-update :in-history)
              (llm-resolve-model-info ctx "route" "history")))
    (is (same (list :provider "route" :id "additions" :name "additions"
                    :tool-update :addition-only)
              (llm-resolve-model-info ctx "route" "additions")))
    (is (same (list :provider "route" :id "plain" :name "plain")
              (llm-resolve-model-info ctx "route" "plain")))
    (is (same "INVALID_MODEL_INFO"
              (signal-code (lambda () (llm-resolve-model-info ctx "route" "bogus")))))))

(test normalizes-typed-request-messages-at-the-llm-boundary
  (let* ((ctx (setup))
         (adapter (make-instance 'stub-adapter))
         (message (make-user-message (vector (list :type :text :text "hi"))
                                     (list :kind :user))))
    (llm-register-adapter ctx (list "route") adapter)
    (let* ((prepared (llm-prepare-call ctx (list :provider "route" :model "model"
                                                 :messages (vector message))))
           (chunks (funcall (getf prepared :stream)
                            (request (getf prepared :config)
                                     :messages (vector message)))))
      (is (plusp (length chunks)))
      (let ((sent (getf (stub-adapter-last-options adapter) :messages)))
        (is (not (message-p (aref sent 0))))
        (is (equal (message-id message) (getf (aref sent 0) :id)))))))

(test a-provider-failure-can-be-retried-by-the-handler
  ;; recovery-policies.md's retry-model-request row: no default policy, but the
  ;; restart is visible to a host handler and a fresh dispatch is safe.
  (let* ((ctx (setup))
         (attempts 0)
         (adapter (make-instance 'stub-adapter
                                 :stream
                                 (lambda (options)
                                   (declare (ignore options))
                                   (incf attempts)
                                   (if (= attempts 1)
                                       (error "provider hiccup")
                                       +script+)))))
    (llm-register-adapter ctx (list "test-provider") adapter)
    (let ((result
            (handler-bind
                ((provider-request-failed
                   (lambda (condition)
                     (declare (ignore condition))
                     (invoke-restart 'retry-model-request))))
              (llm-stream ctx (list :provider "test-provider" :model "test-model"
                                    :messages #())))))
      (is (= 2 attempts))
      (is (same +script+ result)))))

(test a-provider-failure-can-use-fallback-chunks
  ;; recovery-policies.md's use-fallback-chunks row: the handler supplies the
  ;; chunk vector the default projection would otherwise replace.
  (let* ((ctx (setup))
         (fallback (vector (list :type :finish :reason (list :kind :stop))))
         (adapter (make-instance 'stub-adapter
                                 :stream
                                 (lambda (options)
                                   (declare (ignore options))
                                   (error "provider hiccup")))))
    (llm-register-adapter ctx (list "test-provider") adapter)
    (let ((result
            (handler-bind
                ((provider-request-failed
                   (lambda (condition)
                     (declare (ignore condition))
                     (invoke-restart 'use-fallback-chunks fallback))))
              (llm-stream ctx (list :provider "test-provider" :model "test-model"
                                    :messages #())))))
      (is (same fallback result)))))
