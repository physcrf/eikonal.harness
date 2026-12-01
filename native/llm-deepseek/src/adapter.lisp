;;;; adapter.lisp --- protocol selection
;;;;
;;;; Port of `adapter.ts`.  One registered provider route with protocol-local
;;;; transport and shared credentials and model configuration: every operation
;;;; resolves the current configuration generation, builds the wire
;;;; implementation that generation names, and delegates to it.  The
;;;; implementation is rebuilt per operation, which is what makes a configuration
;;;; change reach the next request without re-registration.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The delegation is per operation
;;;;     `implementation()` constructs a new protocol adapter each time upstream
;;;;     too, so this is the original's own shape rather than a translation; what
;;;;     is named here is that the constructed adapter's connection thunk answers
;;;;     the generation this operation resolved, which is what keeps a stream from
;;;;     observing a change that arrived after it started.
;;;;
;;;;   The chat-completions options are replaced, not appended
;;;;     `{...this.dependencies, options, resolveFiles}` overwrites two members.
;;;;     A plist with a duplicate key would answer the first entry through GETF,
;;;;     so the two are replaced in place.
;;;;
;;;;   An unreachable protocol reports through ASSERT-NEVER
;;;;     The original's `default: return assertNever(...)`, which is what a
;;;;     protocol that escaped configuration validation reaches.

(in-package #:eikonal.harness.native.llm-deepseek)

(defclass deepseek-adapter (eikonal.harness.native.llm:llm-adapter)
  ((dependencies :initarg :dependencies :reader %deepseek-dependencies)
   (files :initarg :files :reader %deepseek-files))
  (:documentation
   "One provider route, dispatching to the wire implementation its protocol names.

DEPENDENCIES are the operation-local resolution hooks the registering plugin owns,
as COMMON-TYPES.LISP documents, and FILES the process-wide upload reuse store the
two implementations share."))

(defun %plist-put (plist key value)
  "PLIST with KEY bound to VALUE, replacing an entry that is already there."
  (if (loop for (candidate) on plist by #'cddr thereis (eq candidate key))
      (loop for (candidate value-cell) on plist by #'cddr
            append (if (eq candidate key) (list key value) (list candidate value-cell)))
      (append plist (list key value))))

(defun make-deepseek-adapter (options)
  "A protocol-selecting adapter over one plugin's resolution hooks.

The upload store is resolved once, here, and shared by both implementations, so a
request that switches protocol mid-life reuses what the other one uploaded."
  (let ((resolve (adapter-options-resolve-files options)))
    (make-instance 'deepseek-adapter
                   :dependencies options
                   ;; The store the selector builds itself uploads through the same
                   ;; transport every other request uses; without it the Files
                   ;; path would refuse while the model path worked.
                   :files (if resolve
                              (funcall resolve)
                              (make-deepseek-file-store
                               :fetch (adapter-options-fetch options))))))

(defun %deepseek-implementation (adapter)
  "The wire implementation the current configuration generation names."
  (let* ((dependencies (%deepseek-dependencies adapter))
         (connection (funcall (adapter-options-options dependencies))))
    (case (connection-protocol connection)
      (:messages
       (make-deepseek-messages-adapter
        :connection (adapter-options-options dependencies)
        :api-key (adapter-options-resolve-api-key dependencies)
        :user-id (adapter-options-resolve-user-id dependencies)
        :attachments (adapter-options-resolve-attachments dependencies)
        :image-access (lambda (ref)
                        (let ((resolve (adapter-options-resolve-attachments dependencies)))
                          (when resolve
                            (let ((attachments (funcall resolve)))
                              (when attachments
                                (let ((bridge (adapter-options-resolve-image-access dependencies)))
                                  (and bridge (funcall bridge attachments ref))))))))
        :files (lambda () (%deepseek-files adapter))
        :prepare-extensions (adapter-options-prepare-extensions dependencies)
        :on-replay-degrade (adapter-options-on-replay-degrade dependencies)
        :fetch (adapter-options-fetch dependencies)))
      (:chat-completions
       (make-chat-completions-adapter
        (%plist-put (%plist-put dependencies :options (lambda () connection))
                    :resolve-files (lambda () (%deepseek-files adapter)))))
      (t (eikonal.harness.util.values:assert-never (connection-protocol connection)
                                       "DeepSeek protocol")))))

(defmethod eikonal.harness.native.llm:adapter-provider-info ((adapter deepseek-adapter) provider)
  (eikonal.harness.native.llm:adapter-provider-info (%deepseek-implementation adapter) provider))

(defmethod eikonal.harness.native.llm:adapter-provider-retry-policy ((adapter deepseek-adapter) provider)
  (eikonal.harness.native.llm:adapter-provider-retry-policy (%deepseek-implementation adapter) provider))

(defmethod eikonal.harness.native.llm:adapter-image-request-pricing ((adapter deepseek-adapter) provider model)
  (eikonal.harness.native.llm:adapter-image-request-pricing (%deepseek-implementation adapter) provider model))

(defmethod eikonal.harness.native.llm:adapter-list-models ((adapter deepseek-adapter) provider)
  (eikonal.harness.native.llm:adapter-list-models (%deepseek-implementation adapter) provider))

(defmethod eikonal.harness.native.llm:adapter-resolve-model ((adapter deepseek-adapter) provider model
                                              &optional signal)
  (eikonal.harness.native.llm:adapter-resolve-model (%deepseek-implementation adapter) provider model signal))

(defmethod eikonal.harness.native.llm:adapter-prepare-call ((adapter deepseek-adapter) provider model
                                             &optional signal)
  (eikonal.harness.native.llm:adapter-prepare-call (%deepseek-implementation adapter) provider model signal))

(defmethod eikonal.harness.native.llm:adapter-stream ((adapter deepseek-adapter) options
                                       &key on-chunk)
  (eikonal.harness.native.llm:adapter-stream (%deepseek-implementation adapter) options))
