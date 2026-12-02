;;;; files.lisp --- the Files API client, the upload index, and one request's state

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

(defparameter *requests* '()
  "The transport requests the most recent test made, newest first.")

(defun fake-transport (&key (status 200) (body "{}") headers)
  "A transport answering one fixed response and recording what it was asked.

A response is the plist HTTP.LISP documents, so this is what a host's own
implementation answers with too."
  (lambda (request)
    (push request *requests*)
    (list :status status :headers headers :body body)))

(defun last-request () (first *requests*))

(defun request-body-text (request)
  "The request body as text, which is what a multipart document is searched in."
  (let ((body (getf request :body)))
    (if (typep body '(vector (unsigned-byte 8)))
        (sb-ext:octets-to-string body :external-format :utf-8)
        body)))

(defun file-bytes (&optional (count 4))
  (make-array count :element-type '(unsigned-byte 8) :initial-element 7))

(defun chat-file-json (&key (id "file-1") (bytes 4) (expires-at 2000000000)
                            (filename "dsh-x.png"))
  "One Chat Completions file object as JSON."
  (eikonal.harness.util.json:json-stringify
   (list* "id" id "object" "file" "bytes" bytes "created_at" 1000
          "filename" filename "purpose" "user_data"
          (when expires-at (list "expires_at" expires-at)))))

(defun messages-file-json (&key (id "file-1"))
  "One Messages file object as JSON."
  (eikonal.harness.util.json:json-stringify
   (list "id" id "type" "file" "size_bytes" 4
         "created_at" "2026-01-15T12:00:00Z"
         "filename" "dsh-x.png" "mime_type" "image/png")))

(defun upload-response-json (protocol)
  (if (eq protocol :messages) (messages-file-json) (chat-file-json)))

(defun list-response-json (&optional (files (vector)))
  (eikonal.harness.util.json:json-stringify
   (list "object" "list" "data" files "has_more" nil)))

(defun delete-response-json (&optional (id "file-1"))
  (eikonal.harness.util.json:json-stringify (list "id" id "object" "file" "deleted" t)))

(defun store-transport (&key (upload-body (upload-response-json :chat-completions))
                             (list-body (list-response-json))
                             (delete-body (delete-response-json))
                             (upload-status 200))
  "A transport answering each Files operation with the body that operation needs.

One fixed response cannot serve a store test, because a store reads three shapes:
an upload, a page, and a delete acknowledgement."
  (lambda (request)
    (push request *requests*)
    (case (getf request :method)
      (:post (list :status upload-status :body upload-body))
      (:get (list :status 200 :body list-body))
      (:delete (list :status 200 :body delete-body))
      (t (list :status 200 :body "{}")))))

(defun request-version (&key (variant-id +variant-a+) (bytes 4))
  "One prepared request version, shaped as the attachment seam declares it."
  (list :variant-id variant-id
        :attachment (list :attachment-id +attachment-a+ :media-type "image/png"
                          :bytes bytes :width 100 :height 100 :name "x.png")
        :data (file-bytes bytes)
        :media-type "image/png"
        :bytes bytes
        :width 100 :height 100
        :depth :uchar :space :srgb :has-alpha nil))

(defun file-connection (&key (protocol :chat-completions) (api-key "k"))
  (list :base-url "https://api.example" :api-key api-key :protocol protocol))

(defun test-policy ()
  (list :expires-after-seconds 604800 :refresh-margin-seconds 3600 :quota-cleanup-batch 100))

(defmacro with-temporary-index ((variable) &body body)
  "Run BODY with VARIABLE bound to an upload index in a fresh temporary tree."
  (let ((directory (gensym "DIRECTORY")))
    `(let* ((,directory (merge-pathnames
                         (format nil "dsh-deepseek-~a/" (eikonal.harness.util.crypto:random-uuid))
                         (uiop:temporary-directory)))
            (,variable (make-deepseek-upload-index
                        :path (namestring (merge-pathnames "files-v3.json" ,directory)))))
       (unwind-protect (progn ,@body)
         (ignore-errors (uiop:delete-directory-tree ,directory :validate t))))))

;;; ---------------------------------------------------------------------------
;;; The Files client
;;; ---------------------------------------------------------------------------

(test upload-sends-a-multipart-document
  (setf *requests* '())
  (let* ((client (make-deepseek-files-client
                  :base-url "https://api.example" :api-key "secret"
                  :protocol :chat-completions
                  :fetch (fake-transport :body (upload-response-json :chat-completions))))
         (file (deepseek-files-client-upload client (file-bytes) "image/png" "dsh-x.png" 604800))
         (request (last-request))
         (body (getf request :body))
         (headers (getf request :headers)))
    (is (= 4 (file-object-bytes file)))
    (is (= 1000 (file-object-created-at file)))
    (is (= 2000000000 (file-object-expires-at file)))
    (is (eq :user-data (file-object-purpose file)))
    (is (string= "https://api.example/files" (getf request :url)))
    (is (eq :post (getf request :method)))
    (is (search "multipart/form-data; boundary="
                (http-header-value headers "content-type")))
    (is (string= "Bearer secret" (http-header-value headers "authorization")))
    ;; The document is octets, and the three text fields and one file part are
    ;; what the provider reads.
    (is (typep body '(vector (unsigned-byte 8))))
    (let ((text (sb-ext:octets-to-string body :external-format :utf-8)))
      (is (search "name=\"purpose\"" text))
      (is (search "name=\"expires_after[anchor]\"" text))
      (is (search "name=\"expires_after[seconds]\"" text))
      (is (search "name=\"file\"; filename=\"dsh-x.png\"" text))
      (is (search "Content-Type: image/png" text))
      ;; The parts are ordered as the original sets them.
      (is (< (search "name=\"purpose\"" text)
             (search "name=\"expires_after[anchor]\"" text)))
      (is (< (search "name=\"expires_after[seconds]\"" text)
             (search "name=\"file\"" text))))))

(test upload-uses-the-messages-headers
  (setf *requests* '())
  (let* ((client (make-deepseek-files-client
                  :base-url "https://api.example" :api-key "secret"
                  :protocol :messages
                  :fetch (fake-transport :body (upload-response-json :messages))))
         (file (deepseek-files-client-upload client (file-bytes) "image/png" "dsh-x.png" 604800))
         (headers (getf (last-request) :headers)))
    ;; Messages omits expiry metadata, so the deadline is derived from the
    ;; creation time and the requested lifetime.
    (is (= 1769083200 (file-object-expires-at file)))
    (is (string= "secret" (http-header-value headers "x-api-key")))
    (is (string= "2023-06-01" (http-header-value headers "anthropic-version")))
    (is (string= +messages-files-beta+ (http-header-value headers "anthropic-beta")))
    ;; The versioned root is not duplicated.
    (is (string= "https://api.example/v1/files" (getf (last-request) :url)))))

(test upload-refuses-what-the-provider-will-not-take
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                 :fetch (fake-transport))))
    (is (string= "INVALID_REQUEST"
                 (condition-code (lambda () (deepseek-files-client-upload
                                             client (file-bytes) "image/png" "x.png" 10)))))
    ;; The 128 MiB size bound is checked by the same function and is not
    ;; exercised here, because allocating the vector would cost more than the
    ;; assertion is worth.
    (is (string= "INVALID_REQUEST"
                 (condition-code (lambda () (deepseek-files-client-upload
                                             client (file-bytes) "image/png" "x.png" 2592001)))))))

(test a-response-that-disagrees-with-the-submitted-bytes-is-refused
  ;; The client validates the shape; the store is what compares the byte count
  ;; against the version it submitted.
  (with-temporary-index (index)
    (let ((store (make-deepseek-file-store
                  :index index :now (lambda () 0)
                  :fetch (store-transport :upload-body (chat-file-json :bytes 999)))))
      (is (search "does not match the submitted image"
                  (error-text (lambda () (deepseek-file-store-ensure-uploaded
                                          store (request-version) (file-connection)
                                          (test-policy)))))))))

(test a-non-success-response-is-a-files-error
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                 :fetch (fake-transport
                         :status 429
                         :body (eikonal.harness.util.json:json-stringify
                                (list "error" (list "message" "slow down"
                                                    "type" "rate_limit_error")))))))
    (handler-case (progn (deepseek-files-client-retrieve client "file-1")
                         (fail "expected a failure"))
      (deepseek-files-error (condition)
        (is (= 429 (getf (eikonal.harness.native.llm:llm-error-failure condition) :status)))
        (is (string= "RATE_LIMIT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (search "rate_limit_error" (deepseek-files-error-detail condition)))
        (is (not (is-files-quota-error condition)))))))

(test quota-errors-are-classified
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                 :fetch (fake-transport
                         :status 400
                         :body (eikonal.harness.util.json:json-stringify
                                (list "error" (list "message" "stored files quota exceeded")))))))
    (handler-case (progn (deepseek-files-client-retrieve client "file-1")
                         (fail "expected a failure"))
      (deepseek-files-error (condition)
        (is (is-files-quota-error condition))))))

(test list-sends-the-protocol-s-query
  (setf *requests* '())
  (let* ((chat (make-deepseek-files-client
                :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                :fetch (fake-transport
                        :body (eikonal.harness.util.json:json-stringify
                               (list "object" "list" "data" (vector) "has_more" nil)))))
         (messages (make-deepseek-files-client
                    :base-url "https://api.example" :api-key "k" :protocol :messages
                    :fetch (fake-transport
                            :body (eikonal.harness.util.json:json-stringify
                                   (list "data" (vector) "has_more" nil))))))
    (let ((page (deepseek-files-client-list chat :after "file-1" :limit 1000 :order "asc")))
      (is (string= "https://api.example/files?purpose=user_data&after=file-1&limit=1000&order=asc"
                   (getf (last-request) :url)))
      (is (not (file-page-has-more page)))
      (is (null (file-page-last-id page))))
    ;; Messages owns its page order and names its cursor differently.
    (deepseek-files-client-list messages :after "file-1" :limit 1000 :order "asc")
    (is (string= "https://api.example/v1/files?after_id=file-1&limit=1000"
                 (getf (last-request) :url)))))

(test list-refuses-a-malformed-page
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                 :fetch (fake-transport
                         :body (eikonal.harness.util.json:json-stringify (list "data" (vector)))))))
    (is (string= "INVALID_RESPONSE"
                 (condition-code (lambda () (deepseek-files-client-list client)))))))

(test list-reads-a-stated-null-through-the-protocol
  ;; `has_more' is a required boolean, so a stated null is refused exactly as an
  ;; absent one is.  A Messages cursor stated null reads as absent, which is the
  ;; original's `wire.first_id ?? undefined'; Chat Completions passes the value
  ;; through, so the same null is refused there by the string test.
  (let ((has-more-null
          (make-deepseek-files-client
           :base-url "https://api.example" :api-key "k" :protocol :chat-completions
           :fetch (fake-transport
                   :body (eikonal.harness.util.json:json-stringify
                          (list "object" "list" "data" (vector) "has_more" 'null))))))
    (is (string= "INVALID_RESPONSE"
                 (condition-code (lambda () (deepseek-files-client-list has-more-null))))))
  (let ((messages-null
          (make-deepseek-files-client
           :base-url "https://api.example" :api-key "k" :protocol :messages
           :fetch (fake-transport
                   :body (eikonal.harness.util.json:json-stringify
                          (list "data" (vector) "has_more" nil
                                "first_id" 'null "last_id" 'null))))))
    (let ((page (deepseek-files-client-list messages-null)))
      (is (null (file-page-first-id page)))
      (is (null (file-page-last-id page)))))
  (let ((chat-null
          (make-deepseek-files-client
           :base-url "https://api.example" :api-key "k" :protocol :chat-completions
           :fetch (fake-transport
                   :body (eikonal.harness.util.json:json-stringify
                          (list "object" "list" "data" (vector)
                                "has_more" nil "first_id" 'null))))))
    (is (string= "INVALID_RESPONSE"
                 (condition-code (lambda () (deepseek-files-client-list chat-null)))))))

(test delete-validates-the-acknowledgement
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                 :fetch (fake-transport
                         :body (eikonal.harness.util.json:json-stringify
                                (list "id" "file-1" "object" "file" "deleted" t))))))
    (is (null (deepseek-files-client-delete client "file-1"))))
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :messages
                 :fetch (fake-transport
                         :body (eikonal.harness.util.json:json-stringify
                                (list "id" "file-1" "type" "file_deleted"))))))
    (is (null (deepseek-files-client-delete client "file-1"))))
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions
                 :fetch (fake-transport
                         :body (eikonal.harness.util.json:json-stringify
                                (list "id" "file-2" "object" "file" "deleted" t))))))
    (is (string= "INVALID_RESPONSE"
                 (condition-code (lambda () (deepseek-files-client-delete client "file-1")))))))

(test the-transport-is-a-value
  ;; A client with no transport is told which value is missing.
  (let ((client (make-deepseek-files-client
                 :base-url "https://api.example" :api-key "k" :protocol :chat-completions)))
    (is (string= "TRANSPORT"
                 (condition-code (lambda () (deepseek-files-client-retrieve client "file-1")))))
    (is (search "failed"
                (error-text (lambda () (deepseek-files-client-retrieve client "file-1")))))))

;;; ---------------------------------------------------------------------------
;;; The upload index
;;; ---------------------------------------------------------------------------

(defun upload-record (&key (variant-id +variant-a+) (file-id "file-1")
                           (expires-at 2000000000000) (scope +scope-a+))
  (list :scope scope
        :attachment-id +attachment-a+
        :variant-id variant-id
        :file-id file-id
        :bytes 4
        :created-at 1000000000000
        :expires-at expires-at))

(defun stored-record (record)
  "RECORD as the JSON object the index file holds."
  (eikonal.harness.util.json:json-parse (eikonal.harness.util.json:json-stringify record)))

(test upload-index-round-trips
  (with-temporary-index (index)
    (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000)))
    (let ((commit (deepseek-upload-index-commit index (upload-record) 0 1000)))
      (is (upload-index-commit-accepted commit))
      (is (string= "file-1" (upload-record-file-id (upload-index-commit-record commit)))))
    ;; A second commit finds the published mapping rather than replacing it.
    (let ((again (deepseek-upload-index-commit index (upload-record :file-id "file-2") 0 1000)))
      (is (not (upload-index-commit-accepted again)))
      (is (string= "file-1" (upload-record-file-id (upload-index-commit-record again)))))
    (is (string= "file-1" (upload-record-file-id
                           (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000))))
    ;; A mapping without enough lifetime left is not reused.
    (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 1999999999000 1000)))
    (deepseek-upload-index-remove index +scope-a+ +variant-a+ "file-1")
    (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000)))))

(test upload-index-removal-is-exact
  (with-temporary-index (index)
    (deepseek-upload-index-commit index (upload-record :file-id "file-1") 0 1000)
    ;; Removing a successor that was never installed leaves the mapping alone.
    (deepseek-upload-index-remove index +scope-a+ +variant-a+ "file-9")
    (is (not (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000))))))

(test upload-index-clear-drops-one-namespace
  (with-temporary-index (index)
    (deepseek-upload-index-commit index (upload-record) 0 1000)
    (deepseek-upload-index-commit index (upload-record :variant-id +variant-b+
                                                       :file-id "file-2"
                                                       :scope +scope-b+)
                                  0 1000)
    (deepseek-upload-index-clear index +scope-a+)
    (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000)))
    (is (not (null (deepseek-upload-index-get index +scope-b+ +variant-b+ 0 1000))))))

(test upload-index-discards-a-corrupt-file
  ;; A cache that cannot be read is discarded rather than propagated, so a
  ;; damaged file costs an upload instead of failing every request.  The discard
  ;; is a typed notification, not a silent NIL.
  (with-temporary-index (index)
    (eikonal.harness.util.atomic-write:write-file-atomic (deepseek-upload-index-path index) "not json"
                                             :mode #o600 :dir-mode #o700)
    (let ((discarded nil))
      (handler-bind ((upload-index-discarded
                       (lambda (condition) (push condition discarded))))
        (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000))))
      (is (= 1 (length discarded)))
      (let ((notice (first discarded)))
        (is (string= (deepseek-upload-index-path index)
                     (upload-index-discarded-path notice)))
        (is (typep (upload-index-discarded-cause notice)
                   'eikonal.harness.native.llm-deepseek::invalid-upload-index-error))))
    (is (upload-index-commit-accepted
         (deepseek-upload-index-commit index (upload-record) 0 1000)))))

(test upload-index-discards-a-duplicate-mapping
  (with-temporary-index (index)
    (eikonal.harness.util.atomic-write:write-file-atomic
     (deepseek-upload-index-path index)
     (eikonal.harness.util.json:json-stringify
      (list "formatVersion" 3
            "records" (vector (stored-record (upload-record))
                              (stored-record (upload-record)))))
     :mode #o600 :dir-mode #o700)
    (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000)))))

(test upload-index-refuses-an-unsupported-format
  (with-temporary-index (index)
    (eikonal.harness.util.atomic-write:write-file-atomic
     (deepseek-upload-index-path index)
     (eikonal.harness.util.json:json-stringify (list "formatVersion" 2 "records" (vector)))
     :mode #o600 :dir-mode #o700)
    (is (null (deepseek-upload-index-get index +scope-a+ +variant-a+ 0 1000)))))

(test file-scope-names-one-endpoint-and-key
  (is (string= (deepseek-file-scope "https://api.example" "k")
               (deepseek-file-scope "https://api.example/" "k")))
  (is (not (string= (deepseek-file-scope "https://api.example" "k")
                    (deepseek-file-scope "https://api.example" "other"))))
  ;; The digest is a namespace label of this port's own, so its width is what
  ;; UPLOAD-INDEX.LISP documents rather than the original's.
  (is (= 32 (length (deepseek-file-scope "https://api.example" "k")))))

;;; ---------------------------------------------------------------------------
;;; The file store
;;; ---------------------------------------------------------------------------

(test store-uploads-once-and-then-reuses
  (setf *requests* '())
  (with-temporary-index (index)
    (let ((store (make-deepseek-file-store
                  :index index :now (lambda () 0)
                  :fetch (store-transport))))
      (let ((first (deepseek-file-store-ensure-uploaded store (request-version)
                                                        (file-connection) (test-policy))))
        (is (file-reference-uploaded first))
        (is (= 1 (length *requests*)))
        (let ((second (deepseek-file-store-ensure-uploaded store (request-version)
                                                           (file-connection) (test-policy))))
          (is (not (file-reference-uploaded second)))
          ;; The second call is answered from the index, so no second upload is made.
          (is (= 1 (length *requests*)))
          (is (string= (upload-record-file-id (file-reference-record second))
                       (upload-record-file-id (file-reference-record first)))))))))

(test store-refuses-an-oversized-image
  (with-temporary-index (index)
    (let ((store (make-deepseek-file-store :index index :now (lambda () 0)
                                           :fetch (store-transport))))
      (is (string= "INVALID_REQUEST"
                   (condition-code (lambda () (deepseek-file-store-ensure-uploaded
                                               store (request-version :bytes (1+ +max-image-bytes+))
                                               (file-connection) (test-policy)))))))))

(test store-recovers-from-a-quota-refusal
  ;; One bounded reclaim of the oldest harness-owned files, then one retry.
  (setf *requests* '())
  (with-temporary-index (index)
    (let* ((attempts 0)
           (transport (lambda (request)
                        (push request *requests*)
                        (let ((url (getf request :url)))
                          (cond ((search "expires_after" (request-body-text request))
                                 (incf attempts)
                                 (if (= attempts 1)
                                     (list :status 400
                                           :body (eikonal.harness.util.json:json-stringify
                                                  (list "error" (list "message" "stored files quota exceeded"))))
                                     (list :status 200 :body (upload-response-json :chat-completions))))
                                ((search "order=asc" url)
                                 ;; A page carries file objects, not upload records.
                                 (list :status 200
                                       :body (list-response-json
                                              (vector (eikonal.harness.util.json:json-parse
                                                       (chat-file-json :id "old-1"))))))
                                (t (list :status 200 :body (delete-response-json "old-1")))))))
           (store (make-deepseek-file-store :index index :now (lambda () 0) :fetch transport))
           (policy (list :expires-after-seconds 604800 :refresh-margin-seconds 3600
                         :quota-cleanup-batch 1))
           (reference (deepseek-file-store-ensure-uploaded store (request-version)
                                                           (file-connection) policy)))
      (is (= 2 attempts))
      (is (file-reference-uploaded reference))
      ;; Two uploads, one page, and one delete.
      (is (= 4 (length *requests*))))))

(defun delete-request-id (request)
  "The provider file id a DELETE request names, which its acknowledgement echoes."
  (let ((url (getf request :url)))
    (subseq url (1+ (position #\/ url :from-end t)))))

(test reclaim-skips-files-another-harness-uploaded
  ;; A page mixing harness-owned files with another uploader's reclaims every
  ;; owned entry; a foreign name is skipped rather than ending the sweep.
  (setf *requests* '())
  (with-temporary-index (index)
    (let* ((attempts 0)
           (page (list-response-json
                  (vector (eikonal.harness.util.json:json-parse (chat-file-json :id "own-1"))
                          (eikonal.harness.util.json:json-parse
                           (chat-file-json :id "foreign" :filename "other.png"))
                          (eikonal.harness.util.json:json-parse (chat-file-json :id "own-2")))))
           (transport (lambda (request)
                        (push request *requests*)
                        (let ((url (getf request :url)))
                          (cond ((search "expires_after" (request-body-text request))
                                 (incf attempts)
                                 (if (= attempts 1)
                                     (list :status 400
                                           :body (eikonal.harness.util.json:json-stringify
                                                  (list "error"
                                                        (list "message"
                                                              "stored files quota exceeded"))))
                                     (list :status 200
                                           :body (upload-response-json :chat-completions))))
                                ((search "order=asc" url) (list :status 200 :body page))
                                (t (list :status 200
                                         :body (delete-response-json
                                                (delete-request-id request))))))))
           (store (make-deepseek-file-store :index index :now (lambda () 0)
                                            :fetch transport))
           (policy (list :expires-after-seconds 604800 :refresh-margin-seconds 3600
                         :quota-cleanup-batch 2))
           (reference (deepseek-file-store-ensure-uploaded store (request-version)
                                                           (file-connection) policy))
           (deletes (remove-if-not (lambda (request) (eq (getf request :method) :delete))
                                   *requests*)))
      (is (file-reference-uploaded reference))
      (is (= 2 (length deletes)))
      (is (equal (sort (mapcar #'delete-request-id deletes) #'string<)
                 '("own-1" "own-2"))))))

(test store-invalidate-drops-the-mapping
  (setf *requests* '())
  (with-temporary-index (index)
    (let ((store (make-deepseek-file-store
                  :index index :now (lambda () 0)
                  :fetch (store-transport))))
      (deepseek-file-store-ensure-uploaded store (request-version) (file-connection) (test-policy))
      (deepseek-file-store-invalidate store (request-version) "file-1" (file-connection))
      (deepseek-file-store-ensure-uploaded store (request-version) (file-connection) (test-policy))
      ;; The mapping was invalidated, so the second call uploaded again.
      (is (= 2 (length (remove-if-not (lambda (request)
                                        (search "expires_after" (request-body-text request)))
                                      *requests*)))))))

(test store-release-forgets-what-it-deletes
  (setf *requests* '())
  (with-temporary-index (index)
    (let ((store (make-deepseek-file-store
                  :index index :now (lambda () 0)
                  :fetch (store-transport))))
      (deepseek-file-store-ensure-uploaded store (request-version) (file-connection) (test-policy))
      (is (deepseek-file-store-release store (request-version) (file-connection) (test-policy)))
      ;; The mapping is gone, so a second release has nothing to delete.
      (is (null (deepseek-file-store-release store (request-version)
                                             (file-connection) (test-policy)))))))

;;; ---------------------------------------------------------------------------
;;; One request's Files state
;;; ---------------------------------------------------------------------------

(defun resolving-state (index)
  "Files state over INDEX whose store answers one upload, with one occurrence resolved."
  (let ((state (make-request-files (make-deepseek-file-store
                                    :index index :now (lambda () 0)
                                    :fetch (store-transport))
                                   (file-connection)
                                   (test-policy))))
    (request-files-resolve state (request-version) (list :message 2 :image 1))
    state))

(test request-files-classifies-a-stale-id
  (with-temporary-index (index)
    (let ((state (resolving-state index)))
      (is (null (request-files-retry state "the image was rejected as invalid")))
      (is (request-files-retry state "file file-1 not found"))
      ;; Only the first stale-id response permits another attempt.
      (is (null (request-files-retry state "file file-1 not found"))))))

(test request-files-records-the-occurrence
  ;; The stale-id classification is only exact because the occurrence list
  ;; remembers which provider id each request version produced.
  (with-temporary-index (index)
    (let ((state (resolving-state index)))
      (is (request-files-retry state "the file file-1 was deleted")))))

(test request-files-error-message-attributes-a-rejection
  (with-temporary-index (index)
    (let ((state (resolving-state index)))
      ;; A rejection that is not a 400 about normalized bytes reports the
      ;; provider's own message.
      (is (string= "boom" (request-files-error-message state 500 "boom" "")))
      (is (string= "boom" (request-files-error-message state 400 "boom" "something else")))
      (let ((message (request-files-error-message
                      state 400 "boom" "unsupported image format")))
        (is (search "DeepSeek rejected normalized image" message))
        (is (search "\"x.png\" at message 2, image 1" message))
        (is (search "8-bit sRGB" message))
        (is (search "PNG, JPEG, WebP, and GIF" message))))))

(test a-resolution-failure-is-its-own-condition
  ;; It is what makes the caller retry the whole request with inline bytes.
  (with-temporary-index (index)
    (let* ((store (make-deepseek-file-store
                   :index index :now (lambda () 0)
                   :fetch (store-transport :upload-status 500 :upload-body "{}")))
           (state (make-request-files store (file-connection) (test-policy))))
      (is (typep (handler-case (progn (request-files-resolve state (request-version)
                                                             (list :message 1 :image 1))
                                      nil)
                   (file-resolution-failure (condition) condition))
                 'file-resolution-failure)))))
