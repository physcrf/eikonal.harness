;;;; index.lisp --- the Cordis plugin
;;;;
;;;; Port of `tests/dynamic-config.spec.ts`.  The original boots a real
;;;; composition — llm + settings-file + credentials-local + llm-deepseek over one
;;;; temporary harness home — and observes the HTTP requests a mock server
;;;; received.  This port has no HTTP server in its suite, and the plugin forwards
;;;; a transport only when the composition entry states one rather than reading a
;;;; platform global, so what a request would carry is read where the adapter
;;;; reads it:
;;;; the resolution hooks the plugin handed over.  Everything else — the live
;;;; settings catalog, the retry-policy replacement, the last-good fallback, the
;;;; detach fallback — is observed through the same public surface the original
;;;; used, and the two cases whose whole subject is a wire request are replaced by
;;;; their seam-level counterparts.
;;;;
;;;; Two provider fixtures stand in for the original's file-backed ones.  The
;;;; attachment store and the filesystem are tiny test providers of the two
;;;; generic functions EIKONAL.HARNESS.LLM.LLM consumes.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass llm-deepseek-memory-credentials
    (eikonal.harness.native.credentials:credentials)
  ((store :initform (make-hash-table :test #'equal) :accessor %credentials-store))
  (:documentation
   "In-memory credentials provider: one always-writable source, seeded from a
plist keyed by reference.

The native seam's abstract class is subclassed, so the provider inherits the
registration-context slot the canonical notification fan-out reads."))

(defun make-memory-credentials (seed context)
  "The in-memory provider SEED describes, mounted over CONTEXT's event bus."
  (let ((provider (make-instance 'llm-deepseek-memory-credentials :context context)))
    (loop for (ref value) on seed by #'cddr
          do (setf (gethash ref (%credentials-store provider)) value))
    provider))

(defmethod eikonal.harness.native.credentials:credential-resolve
    ((provider llm-deepseek-memory-credentials) ref)
  "An empty stored value is absent, exactly as the seam requires."
  (let ((value (gethash ref (%credentials-store provider))))
    (when (and value (plusp (length value)))
      (list :value value :source "memory"))))

(defmethod eikonal.harness.native.credentials:credential-set
    ((provider llm-deepseek-memory-credentials) ref value)
  (when (zerop (length value))
    (error "an empty value cannot be stored"))
  (setf (gethash ref (%credentials-store provider)) value)
  (cordis:context-emit (cordis:service-ctx provider) 'credentials/reference-updated ref))

(defclass test-attachment-store ()
  ((image-host-path :initarg :image-host-path :initform nil
                    :reader test-attachment-store-image-host-path)
   (file-host-path :initarg :file-host-path :initform nil
                   :reader test-attachment-store-file-host-path))
  (:documentation
   "The attachment store's seam, the way a test provider answers it.

The two host paths are separate slots, as they are separate operations upstream:
a normalized image object and a verbatim stored file object are different things
and a backend may be host-file-backed for one and not the other.  Keeping them
apart is what lets a case prove which operation one caller reads."))

(defmethod eikonal.harness.native.llm:attachment-store-image-host-path ((store test-attachment-store) ref)
  (declare (ignore ref))
  (test-attachment-store-image-host-path store))

(defmethod eikonal.harness.native.llm:attachment-store-file-host-path ((store test-attachment-store) ref)
  (declare (ignore ref))
  (test-attachment-store-file-host-path store))

(defclass test-filesystem ()
  ((path :initarg :path :reader test-filesystem-path))
  (:documentation "The filesystem provider's seam, answering one fixed mapping."))

(defmethod eikonal.harness.native.llm:filesystem-process-path-from-host-path ((filesystem test-filesystem)
                                                               host-path)
  (declare (ignore host-path))
  (test-filesystem-path filesystem))

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defvar *logs* '()
  "Log messages the current test's sink received, newest first.")

(defun capture-logs (ctx threshold)
  "Route CTX's log messages at THRESHOLD or above into *LOGS*.

The plugin reports through its context logger, so the only way to observe what it
says is an exporter whose threshold admits the level.  The exporter is owned by
CTX's fiber, and a child context shares its logger service, so it also sees what
the plugin logs."
  (cordis:logger-service-add-exporter
   ctx
   (cordis:make-exporter
    :levels (let ((levels (make-hash-table :test 'equal)))
              (setf (gethash :default levels) threshold)
              levels)
    :export-fn (lambda (message)
                 (push (apply #'format nil (cordis:message-args message)) *logs*)))))

(defun optional-host-service (ctx name)
  "The service NAME CTX sees, or NIL when nothing provides it.

HOST-SERVICE asks CTX and falls back to its root, which is how a composition that
provides a sibling above this one still resolves it."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun mount-llm-deepseek (ctx &key configuration fetch settings credentials
                                extensions attachments fs)
  "Mount the native DeepSeek provider over CTX, as the tree's row does.

The provider's placement is the `llm' seam, not a tree key: the service registers
one route through LLM-REGISTER-ADAPTER and provides nothing, so the adapter mounts
it with `:provide nil'.  The settings, credentials, extension-registry,
attachment-store, and filesystem instances are resolved before construction,
which is how a native service receives its dependencies.  Answers the plugin
fiber, whose disposal stops the service and withdraws the route and the section."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-llm-deepseek-service
                :context ctx
                :configuration configuration
                :fetch fetch
                :settings settings
                :credentials credentials
                :extensions extensions
                :attachments attachments
                :fs fs))
         :provide nil)))

(defun mount-api-extensions (ctx)
  "Mount the native request-field registry over CTX, as the tree's row does.

The adapter provides the service under the registry's key, and the provider's
`:extensions' constructor argument is read back with HOST-SERVICE — the same two
steps the driver's hosted rule performs."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.deepseek-llm-api-extensions:make-deepseek-llm-api-extensions-service
                :context ctx))
         :provide
         (list (cons :deepseek-llm-api-extensions-service
                     'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions)))))

(defun boot (&key config document (settings-p t) credentials attachments fs environment
               (extensions-p nil))
  "A root context carrying the native provider over the seams the original's harness boots.

ENVIRONMENT is the launch environment's process layer, an alist; it is provided
explicitly so no case depends on what this process inherited.  EXTENSIONS-P mounts
the DeepSeek API extension registry before the provider, so its instance is a
constructor argument like every other optional plane.  Returns
(VALUES CTX SETTINGS-FIBER), so a case can dispose the settings provider the way
the original's `settingsFiber.dispose()` does."
  (let ((ctx (cordis:make-context)))
    (cordis:context-provide
     ctx eikonal.harness.util.launch-environment:+dsh-launch-environment-key+
     (eikonal.harness.util.launch-environment:create-launch-environment-snapshot
      (list (list :source :process
                  :values (or environment '(("DEEPSEEK_API_KEY" . "")))))))
    (when attachments (cordis:context-provide ctx "attachments" attachments))
    (when fs (cordis:context-provide ctx "fs" fs))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (when credentials
      (cordis:context-plugin
       ctx 'eikonal.harness.native.compat:native-context-plugin
       (list :services (list (make-memory-credentials credentials ctx))
             :provide (list (cons :credentials
                                  eikonal.harness.native.credentials:+credentials-service-name+)))))
    (when extensions-p
      (mount-api-extensions ctx))
    (multiple-value-bind (provider settings)
        (if settings-p
            (eikonal.harness.test-support.settings-testkit:mount-native-settings
             ctx :document document)
            (values nil nil))
      (mount-llm-deepseek
       ctx
       :configuration (or config (list :protocol :chat-completions
                                       :base-url "http://127.0.0.1:1"))
       :fetch (getf config :fetch)
       :settings (and settings-p provider)
       :credentials (optional-host-service
                     ctx eikonal.harness.native.credentials:+credentials-service-name+)
       :extensions (and extensions-p
                        (optional-host-service
                         ctx 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions))
       :attachments attachments
       :fs fs)
      (values ctx settings))))

(defun registered-adapter (ctx)
  "The adapter the plugin registered, read back from the LLM service.

EIKONAL.HARNESS.LLM.LLM has no public accessor for an adapter — a consumer is meant to go
through the service's own operations — so a case that has to read a resolution
hook reaches the registry directly."
  (getf (gethash "deepseek-official"
                 (eikonal.harness.native.llm::llm-runtime-adapters (eikonal.harness.native.llm::%llm ctx)))
        :adapter))

(defun dependencies (ctx)
  "The operation-local resolution hooks the plugin registered."
  (eikonal.harness.native.llm-deepseek::%deepseek-dependencies (registered-adapter ctx)))

(defun options-of (ctx)
  "The connection facts the plugin's adapter currently resolves."
  (funcall (eikonal.harness.native.llm-deepseek:adapter-options-options (dependencies ctx))))

(defun resolved-api-key (ctx)
  "The bearer token the plugin's adapter currently resolves for its route."
  (let ((hooks (dependencies ctx)))
    (funcall (eikonal.harness.native.llm-deepseek:adapter-options-resolve-api-key hooks)
             (funcall (eikonal.harness.native.llm-deepseek:adapter-options-options hooks)))))

(defun settings-service (ctx)
  "The settings provider CTX carries, resolved the way the row resolves it."
  (eikonal.harness.native.compat:host-service ctx 'eikonal.harness.native.settings:settings))

(defun update-settings (ctx patch)
  "Merge PATCH into the plugin's settings section."
  (eikonal.harness.native.settings:settings-update (settings-service ctx) "llm-deepseek" patch))

(defun provider-ids (ctx)
  "The registered route ids, in declaration order."
  (map 'list (lambda (info) (getf info :id)) (llm-list-providers ctx)))

(defun model-ids (ctx)
  "The catalog ids the plugin's adapter currently advertises."
  (map 'list (lambda (model) (getf model :id))
       (llm-list-models ctx "deepseek-official")))

(defun condition-of (thunk)
  "The condition THUNK signals, or NIL when it returns."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun make-scratch-dir ()
  "Create a fresh directory under the temporary directory and answer its path."
  (let* ((path (merge-pathnames (format nil "dsh-llm-deepseek-~a/"
                                        (eikonal.harness.util.crypto:random-uuid))
                                (uiop:temporary-directory)))
         (home (string-right-trim "/" (namestring path))))
    (ensure-directories-exist (uiop:ensure-directory-pathname home))
    home))

(defun remove-tree (home)
  "Remove HOME and everything below it."
  (uiop:delete-directory-tree (uiop:ensure-directory-pathname home)
                              :validate (constantly t)
                              :if-does-not-exist :ignore))

(defmacro with-dsh-home ((value) &body body)
  "Run BODY with $DSH_HOME set to VALUE, restoring the previous value after."
  `(let ((previous (uiop:getenv "DSH_HOME"))
         (had-previous (not (null (uiop:getenv "DSH_HOME")))))
     (unwind-protect
          (progn
            (sb-posix:setenv "DSH_HOME" ,value 1)
            ,@body)
       (if had-previous
           (sb-posix:setenv "DSH_HOME" previous 1)
           (sb-posix:unsetenv "DSH_HOME")))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-the-route-and-declares-it-configurable
  "One route, and the directory entry a configuration surface reads."
  (multiple-value-bind (ctx) (boot)
    (is (same (list "deepseek-official") (provider-ids ctx)))
    (is (same (list (list :id "deepseek-official" :name "DeepSeek"))
              (coerce (llm-list-providers ctx) 'list)))
    (is (same (list (list :provider "deepseek-official" :display-name "DeepSeek"
                          :settings-ns "llm-deepseek" :settings-path '()))
              (coerce (llm-list-configurable-providers ctx) 'list)))))

(test mounting-without-the-llm-seam-fails-the-activation
  "The one required plane is the seam itself: a tree that cannot resolve `llm'
cannot land the registration, and no route is published."
  (let ((ctx (cordis:make-context)))
    (let ((fiber (mount-llm-deepseek
                  ctx :configuration (list :protocol :chat-completions
                                           :base-url "http://127.0.0.1:1"))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (not (null (cordis:fiber-error fiber)))))))

(test the-composition-entry-is-validated-before-the-service-registers
  "The schema runs before a single registration, so a bad entry never reaches the seam.

An activation failure is recorded on the adapter's fiber rather than
re-signalled, so the refusal is read from there."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (let ((fiber (mount-llm-deepseek ctx :configuration (list :max-tokens -1))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (typep (eikonal.harness.native.service:service-activation-failed-cause
                  (cordis:fiber-error fiber))
                 'cordis:validation-error)))
    (is (null (provider-ids ctx)))))

(test boots-without-a-settings-service
  "A composition that mounts no settings provider still serves its entry."
  (multiple-value-bind (ctx settings) (boot :settings-p nil)
    (declare (ignore settings))
    (is (same (list "deepseek-official") (provider-ids ctx)))
    (is (equal "http://127.0.0.1:1" (connection-base-url (options-of ctx))))))

;;; ---------------------------------------------------------------------------
;;; Live configuration
;;; ---------------------------------------------------------------------------

(test a-committed-settings-section-reaches-the-next-model-listing
  "The settings catalog is live: no restart and no re-registration."
  (multiple-value-bind (ctx) (boot)
    (is (= 2 (length (model-ids ctx))))
    (update-settings ctx (list :models (vector (list :id "settings-model"
                                                     :name "From Settings"
                                                     :input-modalities #(:text :image)))))
    (is (same (list (list :provider "deepseek-official" :id "settings-model"
                          :name "From Settings" :input-modalities #(:text :image)))
              (coerce (llm-list-models ctx "deepseek-official") 'list)))))

(test the-composition-entry-is-the-base-the-section-layers-over
  "A field the section does not state keeps its composition value."
  (multiple-value-bind (ctx) (boot :config (list :protocol :chat-completions
                                                 :base-url "https://composition.example"
                                                 :max-tokens 4096))
    (update-settings ctx (list :default-context-window 4242))
    (is (equal "https://composition.example" (connection-base-url (options-of ctx))))
    (is (= 4096 (connection-max-tokens (options-of ctx))))
    (is (= 4242 (connection-default-context-window (options-of ctx))))))

(test a-changed-retry-policy-replaces-the-route-set-without-an-empty-window
  "Observing the topology event, not just the end state: disposing and
re-registering also lands on the right final registry, but publishes an empty
route set in between, so an observer sees the provider disappear."
  (multiple-value-bind (ctx) (boot)
    (let ((observed '()))
      (cordis:context-on ctx 'llm/adapters-updated
                         (lambda () (push (provider-ids ctx) observed)))
      (update-settings ctx (list :retry-policy
                                 (list :mode :always
                                       :backoff (list :initial-delay-ms 25
                                                      :max-delay-ms 100
                                                      :jitter-ratio 0.2))))
      (is (same (list :mode :always :initial-delay-ms 25 :max-delay-ms 100
                      :jitter-ratio 0.2)
                (llm-provider-retry-policy ctx "deepseek-official")))
      (is (same (list "deepseek-official") (provider-ids ctx)))
      (is (same (list (list "deepseek-official")) observed)))))

(test a-section-that-does-not-move-the-retry-policy-does-not-replace-the-route
  "The replacement is driven by the policy, not by every commit."
  (multiple-value-bind (ctx) (boot)
    (let ((observed '()))
      (cordis:context-on ctx 'llm/adapters-updated
                         (lambda () (push (provider-ids ctx) observed)))
      (update-settings ctx (list :default-context-window 4242))
      (is (null observed)))))

;;; ---------------------------------------------------------------------------
;;; The last-good fallback
;;; ---------------------------------------------------------------------------

(test a-snapshot-that-fails-resolution-keeps-the-last-good-facts
  "Duplicate catalog ids pass the array schema and fail the explicit resolve
step, which is the beyond-schema branch the plugin keeps the last good facts for."
  (multiple-value-bind (ctx) (boot)
    (is (= 2 (length (model-ids ctx))))
    (update-settings ctx (list :models (vector (list :id "dup") (list :id "dup"))))
    (is (= 2 (length (model-ids ctx))))
    (update-settings ctx (list :models (vector (list :id "recovered"))))
    (is (same (list "recovered") (model-ids ctx)))))

(test a-rejected-snapshot-is-reported-once-and-then-served-from-memory
  "Two lines — the summary and the condition — and the memo keeps a repeat from
logging them again."
  (multiple-value-bind (ctx) (boot)
    (setf *logs* '())
    (capture-logs ctx cordis:+log-error+)
    (update-settings ctx (list :models (vector (list :id "dup") (list :id "dup"))))
    (is (= 2 (length *logs*)))
    (is (search "keeping the last good configuration" (second *logs*)))
    (funcall (eikonal.harness.native.llm-deepseek:adapter-options-options (dependencies ctx)))
    (funcall (eikonal.harness.native.llm-deepseek:adapter-options-options (dependencies ctx)))
    (is (= 2 (length *logs*)))))

(test a-rejected-snapshot-contributes-nothing-not-even-its-endpoint
  "One snapshot moves the endpoint and fails the resolve step; the whole
generation is rejected, so neither fact reaches the next resolution."
  (multiple-value-bind (ctx) (boot :config (list :protocol :chat-completions
                                                 :base-url "https://good.example"
                                                 :api-key-env "GOOD_KEY"))
    (update-settings ctx (list :base-url "https://rejected.example"
                               :api-key-env "REJECTED_KEY"
                               :models (vector (list :id "dup") (list :id "dup"))))
    (is (equal "https://good.example" (connection-base-url (options-of ctx))))
    (is (equal "GOOD_KEY" (connection-api-key-env (options-of ctx))))
    (is (= 2 (length (model-ids ctx))))))

(test losing-the-settings-service-falls-back-to-the-composition-entry
  "The consumer keeps running: the section's value goes and the entry returns."
  (multiple-value-bind (ctx settings)
      (boot :config (list :protocol :chat-completions
                          :base-url "https://composition.example"))
    (update-settings ctx (list :base-url "https://settings.example"))
    (is (equal "https://settings.example" (connection-base-url (options-of ctx))))
    (cordis:fiber-dispose settings)
    (is (equal "https://composition.example" (connection-base-url (options-of ctx))))
    (is (same (list "deepseek-official") (provider-ids ctx)))))

;;; ---------------------------------------------------------------------------
;;; Credentials
;;; ---------------------------------------------------------------------------

(test a-managed-credential-outranks-the-launching-environment
  "With a credentials seam the environment is not consulted at all."
  (multiple-value-bind (ctx) (boot :credentials (list "DEEPSEEK_API_KEY" "from-store")
                                   :environment '(("DEEPSEEK_API_KEY" . "from-env")))
    (is (equal "from-store" (resolved-api-key ctx)))))

(test without-a-credentials-seam-the-launching-environment-is-the-whole-plane
  "And the key is trimmed, as a `.env` line or a shell export would need."
  (multiple-value-bind (ctx) (boot :environment '(("DEEPSEEK_API_KEY" . "  from-env  ")))
    (is (equal "from-env" (resolved-api-key ctx)))))

(test an-empty-ambient-value-is-absent
  "A variable that is set but blank is not a credential."
  (multiple-value-bind (ctx) (boot :environment '(("DEEPSEEK_API_KEY" . "")))
    (is (equal "MISSING_CREDENTIAL"
               (eikonal.harness.native.llm:harness.error.code (condition-of (lambda ()
                                                               (resolved-api-key ctx))))))))

(test a-missing-key-names-the-setting-to-change
  "The refusal names the credential reference and never a secret."
  (multiple-value-bind (ctx) (boot :environment '(("OTHER" . "x")))
    (let ((condition (condition-of (lambda () (resolved-api-key ctx)))))
      (is (typep condition 'eikonal.harness.native.llm:llm-error))
      (is (equal "MISSING_CREDENTIAL" (eikonal.harness.native.llm:harness.error.code condition)))
      (let ((text (eikonal.harness.native.llm:harness.error.message condition)))
        (is (search "DEEPSEEK_API_KEY" text))
        (is (search "deepseek-official" text))))))

(test a-credential-no-header-can-carry-is-refused-without-echoing-it
  "The seam's own check, reached through the plugin's hook."
  (let ((secret (format nil "sk-~c-supersecret" (code-char #x1F600))))
    (multiple-value-bind (ctx) (boot :credentials (list "DEEPSEEK_API_KEY" secret))
      (let ((condition (condition-of (lambda () (resolved-api-key ctx)))))
        (is (equal eikonal.harness.native.llm:+invalid-credential-code+
                   (eikonal.harness.native.llm:harness.error.code condition)))
        (let ((text (princ-to-string condition)))
          (is (not (search "supersecret" text)))
          (is (not (search secret text))))))))

(test the-key-comes-from-the-generation-the-endpoint-came-from
  "A settings section moving the credential reference moves the key with it."
  (multiple-value-bind (ctx) (boot :config (list :protocol :chat-completions
                                                 :base-url "http://127.0.0.1:1"
                                                 :api-key-env "FIRST_KEY")
                                   :credentials (list "FIRST_KEY" "first"
                                                      "SECOND_KEY" "second"))
    (is (equal "first" (resolved-api-key ctx)))
    (update-settings ctx (list :api-key-env "SECOND_KEY"))
    (is (equal "SECOND_KEY" (connection-api-key-env (options-of ctx))))
    (is (equal "second" (resolved-api-key ctx)))))

;;; ---------------------------------------------------------------------------
;;; The identity hook
;;; ---------------------------------------------------------------------------

(test the-anonymous-user-id-is-minted-once-per-harness-home
  "Lazy, memoized, and persisted where the identity package puts it."
  (let ((home (make-scratch-dir)))
    (unwind-protect
         (with-dsh-home (home)
           (multiple-value-bind (ctx) (boot)
             (let* ((hooks (dependencies ctx))
                    (resolve (eikonal.harness.native.llm-deepseek:adapter-options-resolve-user-id hooks))
                    (file (format nil "~a/~a" home
                                  eikonal.harness.identity.anonymous-user-id:+anonymous-user-id-file-name+)))
               (is (null (uiop:probe-file* file)))
               (let ((first (funcall resolve)))
                 (is (stringp first))
                 (is (= 36 (length first)))
                 (is (string= first (funcall resolve)))
                 (is (uiop:probe-file* file))))))
      (remove-tree home))))

;;; ---------------------------------------------------------------------------
;;; The attachment and filesystem seams
;;; ---------------------------------------------------------------------------

(test the-attachment-store-is-a-constructor-argument-of-the-service
  "A composition with no attachment store resolves nothing; one that supplies a
store answers exactly that instance through the adapter's hook."
  (multiple-value-bind (ctx) (boot)
    (is (null (funcall (eikonal.harness.native.llm-deepseek:adapter-options-resolve-attachments
                        (dependencies ctx))))))
  (let ((store (make-instance 'test-attachment-store :file-host-path "/host/object")))
    (multiple-value-bind (ctx) (boot :attachments store)
      (is (eq store (funcall (eikonal.harness.native.llm-deepseek:adapter-options-resolve-attachments
                              (dependencies ctx))))))))

(test the-image-access-bridge-maps-a-host-path-through-the-filesystem-service
  "Both mappings must be present; a missing filesystem is a missing path."
  (let ((store (make-instance 'test-attachment-store :image-host-path "/host/object")))
    (multiple-value-bind (ctx) (boot :attachments store)
      (let ((bridge (eikonal.harness.native.llm-deepseek:adapter-options-resolve-image-access
                     (dependencies ctx))))
        (is (null (funcall bridge store "ref")))))
    (multiple-value-bind (ctx) (boot :attachments store
                                     :fs (make-instance 'test-filesystem
                                                        :path "/model/object"))
      (let ((bridge (eikonal.harness.native.llm-deepseek:adapter-options-resolve-image-access
                     (dependencies ctx))))
        (is (same (list :readonly-path "/model/object") (funcall bridge store "ref")))))))

(test the-image-access-bridge-reads-the-image-operation-not-the-file-one
  "An image is resolved through the image host path, as the original does.

The two operations are distinct upstream — a store may be host-file-backed for one
of them and not the other — so reading an image through the file operation would
silently answer the no-path case for a backend that stores only images, and would
resolve the wrong object for a backend that stores both."
  (let ((images-only (make-instance 'test-attachment-store :image-host-path "/host/image"))
        (files-only (make-instance 'test-attachment-store :file-host-path "/host/file"))
        (filesystem (make-instance 'test-filesystem :path "/model/x")))
    (multiple-value-bind (ctx) (boot :attachments images-only :fs filesystem)
      (let ((bridge (eikonal.harness.native.llm-deepseek:adapter-options-resolve-image-access
                     (dependencies ctx))))
        ;; the image operation answers, so a path comes back
        (is (same (list :readonly-path "/model/x") (funcall bridge images-only "ref")))))
    (multiple-value-bind (ctx) (boot :attachments files-only :fs filesystem)
      (let ((bridge (eikonal.harness.native.llm-deepseek:adapter-options-resolve-image-access
                     (dependencies ctx))))
        ;; the file operation alone is not enough to resolve an image
        (is (null (funcall bridge files-only "ref")))))))

;;; ---------------------------------------------------------------------------
;;; The extension registry
;;; ---------------------------------------------------------------------------

(test without-the-registry-no-extension-fields-are-contributed
  "The default answer, which is the original's `{ fields: {}, accept: noop }`."
  (multiple-value-bind (ctx) (boot)
    (let ((prepared (funcall (eikonal.harness.native.llm-deepseek:adapter-options-prepare-extensions
                              (dependencies ctx))
                             (list :body '()))))
      (is (null (getf prepared :fields)))
      (is (null (funcall (getf prepared :accept)))))))

(test with-the-registry-the-prepared-fields-come-back-through
  "The service delegates; the registry owns the merge and the acceptance."
  (multiple-value-bind (ctx) (boot :extensions-p t)
    (eikonal.harness.native.deepseek-llm-api-extensions:api-extension-register
     ctx "custom" (lambda (request) (declare (ignore request)) (list :value "v")))
    (let ((prepared (funcall (eikonal.harness.native.llm-deepseek:adapter-options-prepare-extensions
                              (dependencies ctx))
                             (list :body '()))))
      (is (same (list "custom" "v") (getf prepared :fields)))
      (is (null (funcall (getf prepared :accept)))))))

;;; ---------------------------------------------------------------------------
;;; The replay-degrade report
;;; ---------------------------------------------------------------------------

(test the-replay-degrade-report-names-the-route-and-not-the-content
  "One warning line, carrying the route and the diagnostic the adapter passed."
  (multiple-value-bind (ctx) (boot)
    (setf *logs* '())
    (capture-logs ctx cordis:+log-warn+)
    (funcall (eikonal.harness.native.llm-deepseek:adapter-options-on-replay-degrade (dependencies ctx))
             (list :provider "deepseek-official" :model "deepseek-flash"
                   :reason "invalid signature"))
    (is (= 1 (length *logs*)))
    (is (search "deepseek-official/deepseek-flash" (first *logs*)))
    (is (search "invalid signature" (first *logs*)))))
