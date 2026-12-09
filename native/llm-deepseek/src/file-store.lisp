;;;; file-store.lisp --- upload reuse, invalidation, and quota recovery
;;;;
;;;; Port of `common/file-store.ts`.  One request image becomes one provider file
;;;; once: the durable index remembers the mapping, a rejected id is invalidated,
;;;; and a provider quota is answered by reclaiming the oldest files this harness
;;;; uploaded.
;;;;
;;;;   connection  (:base-url "…" :api-key "…" :protocol :messages)
;;;;   reference   (:record RECORD :uploaded BOOLEAN)
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The in-flight table is gone
;;;;     Upstream shares one upload between concurrent callers: a Map keyed by
;;;;     namespace and variant holds a promise, a controller, and a waiter count,
;;;;     so a second caller waits on the first instead of uploading twice, and
;;;;     the transport stops only when the last waiter gives up.  None of that
;;;;     has a counterpart in a synchronous port, because two calls cannot be in
;;;;     flight at once: the index's own read-modify-commit under a cross-process
;;;;     lock is what keeps two processes from duplicating an upload, and that
;;;;     part is unchanged.  What is lost is the intra-process share, which is a
;;;;     saving rather than a correctness property.
;;;;
;;;;   Cancellation is gone
;;;;     `signal` reaches the upload, the list, and the delete upstream, and the
;;;;     AbortController the in-flight table owns exists to stop a shared upload
;;;;     nobody is waiting for.  With no concurrent waiters there is nothing to
;;;;     stop, so no operation takes a signal.

(in-package #:eikonal.harness.native.llm-deepseek)

(defconstant +max-image-bytes+ 33554432
  "Shared Files-store limit for each request image, including file-id references.

32 MiB, which is the provider's own per-image bound for this route.")

(alexandria:define-constant +owned-file-prefix+ "dsh-"
  :test #'equalp
  :documentation "The filename prefix that marks a file this harness uploaded.")

;;; ---------------------------------------------------------------------------
;;; Connection facts and the reference
;;; ---------------------------------------------------------------------------

(defun file-connection-base-url (connection)
  "The endpoint root CONNECTION names."
  (getf connection :base-url))

(defun file-connection-api-key (connection)
  "The resolved bearer token CONNECTION carries."
  (getf connection :api-key))

(defun file-connection-protocol (connection)
  "The Files wire protocol CONNECTION selects."
  (getf connection :protocol))

(defun file-reference-record (reference)
  "The durable upload record REFERENCE answers with."
  (getf reference :record))

(defun file-reference-uploaded (reference)
  "Whether this call published a new upload rather than reusing one."
  (getf reference :uploaded))

;;; ---------------------------------------------------------------------------
;;; Small helpers
;;; ---------------------------------------------------------------------------

(defun %slice (string start end)
  "STRING's characters from START below END, clamped to its length.

`String.prototype.slice` answers a short string rather than signalling, which is
what keeps an identifier shorter than the prefix rendering as itself."
  (subseq string (min start (length string)) (min end (length string))))

(defun %image-extension (media-type)
  "The upload filename extension MEDIA-TYPE maps to."
  (cond ((equal media-type "image/png") "png")
        ((equal media-type "image/jpeg") "jpeg")
        ((equal media-type "image/webp") "webp")
        ((equal media-type "image/gif") "gif")
        (t (eikonal.harness.util.values:assert-never media-type "image media type"))))

(defun %upload-filename (version)
  "The name one request image is uploaded under.

The name identifies ownership rather than content: the digest prefix of the
attachment and of the request variant are what make it unique, and the prefix is
what quota recovery looks for."
  (let ((attachment (eikonal.harness.native.llm:attachment-ref-attachment-id (getf version :attachment)))
        (variant (getf version :variant-id)))
    (format nil "~a~a-~a.~a"
            +owned-file-prefix+
            (%slice (string attachment) 7 23)
            (%slice (string variant) 7 15)
            (%image-extension (getf version :media-type)))))

(defun %file-scope (connection)
  "The index namespace one connection's files belong to.

The Messages protocol reaches its Files resource under the versioned root, so
that root rather than the configured one is what names the namespace; a custom
protocol path therefore gets its own."
  (deepseek-file-scope
   (if (eq (file-connection-protocol connection) :messages)
       (messages-api-root (file-connection-base-url connection))
       (file-connection-base-url connection))
   (file-connection-api-key connection)))

;;; ---------------------------------------------------------------------------
;;; The store
;;; ---------------------------------------------------------------------------

(defclass deepseek-file-store ()
  ((index :initarg :index :initform nil :accessor %store-index)
   (now :initarg :now :initform nil :accessor %store-now)
   (fetch :initarg :fetch :initform nil :accessor %store-fetch))
  (:documentation
   "User-scoped durable file-id reuse for the DeepSeek route.

Every boundary is injectable, which is what a test needs: the index, the clock,
and the transport.  A store with no index of its own uses the harness home's."))

(defun make-deepseek-file-store (&key index now fetch)
  "A file store over INDEX, NOW, and FETCH, each defaulted.

INDEX defaults to the harness home's upload index, NOW to the wall clock in Unix
milliseconds, and FETCH to NO-HTTP-TRANSPORT through the client it builds."
  (make-instance 'deepseek-file-store
                 :index index
                 :now (or now #'cosmokit:now-milliseconds)
                 :fetch fetch))

(defun %store-index-of (store)
  "The upload index STORE commits through."
  (or (%store-index store) (make-deepseek-upload-index)))

(defun %store-client (store connection)
  "A Files client for one CONNECTION, over STORE's transport."
  (make-deepseek-files-client :base-url (file-connection-base-url connection)
                              :api-key (file-connection-api-key connection)
                              :protocol (file-connection-protocol connection)
                              :fetch (%store-fetch store)))

(defun %margin-ms (policy)
  "POLICY's refresh margin in milliseconds."
  (* (file-policy-refresh-margin-seconds policy) 1000))

(defun %upload-record (scope version remote)
  "The durable record one completed upload REMOTE produced.

Unix times are milliseconds here, which is why the provider's whole seconds are
scaled; the index is read by JavaScript consumers, whose clock is milliseconds."
  (list :scope scope
        :attachment-id (eikonal.harness.native.llm:attachment-ref-attachment-id (getf version :attachment))
        :variant-id (getf version :variant-id)
        :file-id (file-object-id remote)
        :bytes (file-object-bytes remote)
        :created-at (* (file-object-created-at remote) 1000)
        :expires-at (* (file-object-expires-at remote) 1000)))

(defun deepseek-file-store-ensure-uploaded (store version connection policy)
  "Resolve or upload one deterministic request image.

VERSION is the deterministic model-request bytes and their complete
transformation identity, CONNECTION the endpoint and API-key snapshot, and POLICY
the expiry and quota-recovery policy.  Answers a reference plist carrying the
reusable record and whether this call published a new upload.

A provider quota is answered by one bounded reclaim of the oldest files this
harness owns and one retry; a quota that reclaiming cannot relieve is reported as
it arrived."
  (let ((bytes (getf version :bytes)))
    (when (> bytes +max-image-bytes+)
      (error (eikonal.harness.native.llm:make-llm-error
              "DeepSeek image exceeds the 32 MiB per-image limit."
              "INVALID_REQUEST"))))
  (let* ((index (%store-index-of store))
         (scope (%file-scope connection))
         (now (funcall (%store-now store)))
         (margin-ms (%margin-ms policy))
         (variant-id (getf version :variant-id)))
    (let ((cached (deepseek-upload-index-get index scope variant-id now margin-ms)))
      (if cached
          (list :record cached :uploaded nil)
          (let ((client (%store-client store connection)))
            (flet ((upload ()
                     (let ((remote (deepseek-files-client-upload
                                    client
                                    (getf version :data)
                                    (getf version :media-type)
                                    (%upload-filename version)
                                    (file-policy-expires-after-seconds policy))))
                       (unless (= (file-object-bytes remote) (length (getf version :data)))
                         (error (eikonal.harness.native.llm:make-llm-error
                                 "DeepSeek Files API upload response does not match the submitted image."
                                 "INVALID_RESPONSE")))
                       (%upload-record scope version remote))))
              (let ((candidate
                      (handler-case (upload)
                        (deepseek-files-error (condition)
                          (if (is-files-quota-error condition)
                              (let ((deleted (deepseek-file-store-reclaim-oldest-owned
                                              store connection
                                              (file-policy-quota-cleanup-batch policy))))
                                (if (zerop deleted) (error condition) (upload)))
                              (error condition))))))
                (let ((commit (deepseek-upload-index-commit index candidate
                                                            (funcall (%store-now store))
                                                            margin-ms)))
                  (unless (upload-index-commit-accepted commit)
                    ;; The winning mapping is durable, so a failed duplicate
                    ;; cleanup affects quota only and recovery retries it.
                    (handler-case (progn (deepseek-files-client-delete client (upload-record-file-id candidate))) (error (condition) (declare (ignore condition)) nil)))
                  (list :record (upload-index-commit-record commit)
                        :uploaded (upload-index-commit-accepted commit))))))))))

(defun deepseek-file-store-invalidate (store version file-id connection)
  "Invalidate one exact local mapping after a model request rejects its remote id."
  (deepseek-upload-index-remove (%store-index-of store)
                                (%file-scope connection)
                                (getf version :variant-id)
                                file-id)
  nil)

(defun deepseek-file-store-release (store version connection policy)
  "Delete the indexed remote file for one attachment and remove its local mapping.

Answers whether an indexed file existed and was deleted."
  (let* ((index (%store-index-of store))
         (scope (%file-scope connection))
         (record (deepseek-upload-index-get index scope (getf version :variant-id)
                                            (funcall (%store-now store))
                                            (%margin-ms policy))))
    (if (null record)
        nil
        (progn
          (deepseek-files-client-delete (%store-client store connection)
                                        (upload-record-file-id record))
          (deepseek-upload-index-remove index scope (getf version :variant-id)
                                        (upload-record-file-id record))
          t))))

(defun deepseek-file-store-reclaim-oldest-owned (store connection count)
  "Delete the oldest provider files whose names identify harness ownership.

COUNT is a positive maximum.  Answers how many files were deleted, which is what
tells quota recovery whether a retry can succeed."
  (let ((client (%store-client store connection))
        (messages-p (eq (file-connection-protocol connection) :messages))
        (after nil)
        (owned '()))
    (loop
      (let* ((page (deepseek-files-client-list client
                                              :after after
                                              :limit 1000
                                              :order (if messages-p nil "asc")))
             (stopped nil))
        (loop for file across (file-page-data page)
              do (when (and (stringp (file-object-filename file))
                            (>= (length (file-object-filename file))
                                (length +owned-file-prefix+))
                            (string= +owned-file-prefix+ (file-object-filename file)
                                     :end2 (length +owned-file-prefix+)))
                   ;; A page may carry files another harness uploaded; such an
                   ;; entry is skipped, not treated as the end of the sweep, so
                   ;; every owned file on the page is still reclaimed.
                   (push (cons (file-object-id file) (file-object-created-at file)) owned)
                   (when (and (not messages-p) (= (length owned) count))
                     (setf stopped t)
                     (return))))
        (when messages-p
          ;; Messages offers no ascending-order query, so the oldest candidates
          ;; are retained across every page.
          (setf owned (subseq (sort owned #'< :key #'cdr) 0 (min count (length owned)))))
        (let ((last-id (file-page-last-id page)))
          (when (or stopped
                    (not (file-page-has-more page))
                    (null last-id)
                    (equal last-id after))
            (return))
          (setf after last-id))))
    (dolist (file owned)
      (deepseek-files-client-delete client (car file)))
    (length owned)))

(defun deepseek-file-store-release-all (store connection)
  "Delete every remote harness-owned file in one API-key namespace and clear its index.

Answers how many files were deleted."
  (let ((total 0))
    (loop
      (let ((deleted (deepseek-file-store-reclaim-oldest-owned store connection 1000)))
        (incf total deleted)
        (when (< deleted 1000) (return))))
    (deepseek-upload-index-clear (%store-index-of store) (%file-scope connection))
    total))
