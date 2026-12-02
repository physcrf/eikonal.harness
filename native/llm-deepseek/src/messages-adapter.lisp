;;;; messages-adapter.lisp --- the Messages adapter
;;;;
;;;; Port of `protocols/messages/adapter.ts`, plus the protocol's SSE wrapper from
;;;; `protocols/messages/sse.ts`.
;;;;
;;;; The Messages protocol authenticates with `x-api-key` and a version header
;;;; rather than a bearer token, posts to the versioned root, and needs the Files
;;;; beta header only when the request references uploaded files.  Everything else
;;;; is shared with the chat-completions adapter, and the two are separate classes
;;;; because their wire vocabularies share nothing.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   One attempt is one synchronous call, with the idle bound at the transport
;;;;     No abort controller and no async iterator; see CHAT-ADAPTER.LISP, where
;;;;     the same difference is recorded.  The idle bound is applied there too:
;;;;     the request states `:IDLE-TIMEOUT-SECONDS' (the connection's
;;;;     `streamIdleTimeoutMs'), the transport refuses silence longer than that,
;;;;     and the read below answers the original's `TIMEOUT' failure.
;;;;
;;;;   The transport is a value
;;;;     `fetch` is a platform global upstream and one of these dependencies here.
;;;;     `redirect: 'error'` is not modelled by that seam.
;;;;
;;;;   The error is rebuilt from its own snapshot
;;;;     `new LlmError(message, failure.code, {...failure.failure, cause})` spreads
;;;;     the provider facts back in.  This port reads them from LLM-ERROR-FAILURE,
;;;;     which is the same plist the condition answers.
;;;;
;;;;   The dependencies are a plist
;;;;     `(:connection FN :api-key FN :user-id FN :attachments FN :image-access FN
;;;;     :files FN :prepare-extensions FN [:on-replay-degrade FN] [:fetch FN])`.
;;;;     The original's interface has no `fetch` because it uses the platform's;
;;;;     everything else is the plugin's own resolution hooks.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; The protocol's SSE wrapper
;;; ---------------------------------------------------------------------------

(defun %messages-sse-event (frame)
  "The decoded provider event FRAME carries, validated.

A frame whose payload is not JSON, whose declared event name disagrees with the
type inside it, or which reports an in-band error is a failure: the first two are
MALFORMED_RESPONSE and the third is classified by the transport's own
classifier, which is what makes an in-band error reach the caller with the same
code a non-success HTTP status would.  This is the per-frame half of the walk, so
a streamed response can be validated as it arrives and a whole-body one cannot
disagree with it."
  (let* ((data (sse-frame-data frame))
         (raw (handler-case (eikonal.harness.util.json:json-parse data)
                (error ()
                  (error (eikonal.harness.native.llm:make-llm-error
                          "DeepSeek Messages SSE contains invalid JSON"
                          "MALFORMED_RESPONSE")))))
         (event (messages-object raw))
         (type (%wire-field event "type"))
         (declared (sse-frame-event frame)))
    (unless (and (stringp type) (or (null declared) (equal declared type)))
      (error (eikonal.harness.native.llm:make-llm-error
              "DeepSeek Messages SSE event type mismatch"
              "MALFORMED_RESPONSE")))
    (when (equal type "error")
      (error (messages-provider-error event nil)))
    event))

(defun %messages-sse-events (text)
  "The decoded provider events TEXT carries, in arrival order.

Framing is EIKONAL.HARNESS.LLM.LLM-DEEPSEEK's own PARSE-SSE-FRAMES and each frame is
validated by %MESSAGES-SSE-EVENT; this is both run once over a whole body."
  (let ((events '()))
    (loop for frame across (parse-sse-frames text)
          do (push (%messages-sse-event frame) events))
    (coerce (nreverse events) 'vector)))

;;; ---------------------------------------------------------------------------
;;; The adapter
;;; ---------------------------------------------------------------------------

(defclass deepseek-messages-adapter (eikonal.harness.native.llm:llm-adapter)
  ((dependencies :initarg :dependencies :reader %messages-dependencies))
  (:documentation
   "The DeepSeek Messages wire implementation.

DEPENDENCIES are the request-local resolution hooks the owning plugin supplies;
see the file header for the shape."))

(defun make-deepseek-messages-adapter (&key connection api-key user-id attachments
                                            image-access files prepare-extensions
                                            on-replay-degrade fetch)
  "A Messages adapter over one plugin's resolution hooks.

Every hook except ON-REPLAY-DEGRADE and FETCH is required: this protocol cannot
build a request without a connection generation, a key, an identity, and the
registry that prepares plugin-contributed fields."
  (make-instance 'deepseek-messages-adapter
                 :dependencies (list :connection connection
                                     :api-key api-key
                                     :user-id user-id
                                     :attachments attachments
                                     :image-access image-access
                                     :files files
                                     :prepare-extensions prepare-extensions
                                     :on-replay-degrade on-replay-degrade
                                     :fetch fetch)))

(defun %messages-connection (adapter)
  "The current connection generation ADAPTER's plugin resolves."
  (funcall (getf (%messages-dependencies adapter) :connection)))

(defmethod eikonal.harness.native.llm:adapter-provider-info ((adapter deepseek-messages-adapter) provider)
  (list :id provider :name "DeepSeek"))

(defmethod eikonal.harness.native.llm:adapter-provider-retry-policy ((adapter deepseek-messages-adapter) provider)
  (declare (ignore provider))
  (connection-retry-policy (%messages-connection adapter)))

(defmethod eikonal.harness.native.llm:adapter-list-models ((adapter deepseek-messages-adapter) provider)
  (map 'vector
       (lambda (model) (catalog-model-info provider model))
       (connection-models (%messages-connection adapter))))

(defmethod eikonal.harness.native.llm:adapter-resolve-model ((adapter deepseek-messages-adapter) provider model
                                              &optional signal)
  (declare (ignore signal))
  (model-info (%messages-connection adapter) provider model))

(defmethod eikonal.harness.native.llm:adapter-image-request-pricing ((adapter deepseek-messages-adapter) provider model)
  (declare (ignore provider))
  (deepseek-image-request-pricing (%messages-connection adapter) model
                                  (getf (%messages-dependencies adapter) :image-access)))

(defmethod eikonal.harness.native.llm:adapter-prepare-call ((adapter deepseek-messages-adapter) provider model
                                             &optional signal)
  (declare (ignore signal))
  (let ((connection (%messages-connection adapter)))
    (list :model (model-info connection provider model)
          :stream (lambda (options &key on-chunk)
                    (%messages-generate adapter options connection :on-chunk on-chunk)))))

(defmethod eikonal.harness.native.llm:adapter-stream ((adapter deepseek-messages-adapter) options
                                        &key on-chunk)
  (%messages-generate adapter options (%messages-connection adapter) :on-chunk on-chunk))

;;; ---------------------------------------------------------------------------
;;; One call
;;; ---------------------------------------------------------------------------

(defun %messages-generate (adapter options connection &key on-chunk)
  "Stream one Messages call as a chunk vector, or through ON-CHUNK as it arrives.

The one error boundary the original keeps after its watchdog is kept here: an
already-typed failure passes through, and anything else is a transport failure
naming the endpoint."
  ;; The dispatch classifies transport failures; a catch-and-re-signal wrapper
  ;; here would move them outside the adapter's transport-restart extent.  See
  ;; CHAT-ADAPTER.LISP's %CHAT-STREAM.
  (%messages-request adapter options connection :on-chunk on-chunk))

(defun %messages-headers (options key user-id file-ids)
  "The request headers one Messages call carries.

The Files beta header is sent only when the request actually references an
uploaded file, which is what the original's `fileIds.size === 0` test does."
  (append (%header-plist (eikonal.harness.native.llm:attribution-headers))
          (list "content-type" "application/json"
                "accept" "text/event-stream"
                "x-api-key" key
                "anthropic-version" "2023-06-01")
          (when (and file-ids (plusp (hash-table-count file-ids)))
            (list "anthropic-beta" +messages-files-beta+))
          (list "x-deepseek-harness-user-id" (princ-to-string user-id))
          (when (getf options :session-id)
            (list "x-deepseek-harness-session-id"
                  (princ-to-string (getf options :session-id))))
          (when (purpose-named-p options "compaction")
            (list "x-deepseek-harness-compact" "1"))))

(defun %messages-request (adapter options connection &key on-chunk)
  "Run one Messages call, retrying at most once for a stale file id.

An image the Files API cannot resolve switches the whole request to inline bytes
rather than failing it, which is the same fallback the chat-completions adapter
makes; a provider that then rejects a file id invalidates the mapping and the
request is serialized and dispatched again."
  (let* ((dependencies (%messages-dependencies adapter))
         (attachments-fn (getf dependencies :attachments))
         (attachments (and attachments-fn (funcall attachments-fn)))
         (access (getf dependencies :image-access)))
    (multiple-value-bind (messages versions)
        (messages-prepare-images (getf options :messages) connection
                                 (getf options :model) attachments access)
      (let* ((key (funcall (getf dependencies :api-key) connection))
             (files (make-request-files
                     (funcall (getf dependencies :files))
                     (list :base-url (connection-base-url connection)
                           :api-key key
                           :protocol :messages)
                     (connection-file-policy connection)))
             (inline nil))
        (loop
          (request-files-begin-attempt files)
          (let ((file-ids nil)
                (skip nil))
            (unless inline
              (handler-case (setf file-ids (messages-prepare-file-ids messages versions files))
                (file-resolution-failure ()
                  ;; The Files API could not resolve an image, so every later
                  ;; attempt carries inline bytes; see REQUEST-FILES.LISP.
                  (setf inline t)
                  (setf skip t))))
            (unless skip
              (let* ((history (if inline
                                  (messages-inline-images messages versions connection)
                                  messages))
                     (body (messages-serialize
                            options connection history versions access
                            (let ((degrade (getf dependencies :on-replay-degrade)))
                              (when degrade
                                (lambda (reason)
                                  (funcall degrade (list :provider (getf options :provider)
                                                         :model (getf options :model)
                                                         :reason reason)))))
                            file-ids))
                     (outcome (%messages-dispatch adapter options connection body
                                                  key file-ids files
                                                  :on-chunk on-chunk)))
                (unless (eq outcome :retry)
                  (return outcome))))))))))

(defun %messages-transport-response (connection request fetch)
  "Call FETCH for REQUEST, classifying a transport failure outside its handler.

The Messages half of CHAT-ADAPTER.LISP's helper: capture inside the handler-case,
signal after it, so a caller's handler-bind for the typed family is still in the
dynamic extent that offers RETRY-TRANSPORT-REQUEST and USE-TRANSPORT-FALLBACK."
  (let ((failure nil)
        (response nil))
    (handler-case (setf response (funcall fetch request))
      (eikonal.harness.util.http:http-stream-idle-timeout-error (condition)
        ;; What the watchdog upstream refuses with: the provider said nothing
        ;; for `streamIdleTimeoutMs'.  It is a timeout rather than a transport
        ;; failure, and it names the protocol, which is what a caller reads.
        (setf failure (make-transport-failure
                       'transport-timeout-error
                       "DeepSeek Messages stream idle timeout"
                       :phase :idle
                       :endpoint (connection-base-url connection)
                       :operation :messages
                       :cause condition)))
      (eikonal.harness.util.http:http-stream-start-timeout-error (condition)
        ;; The request body write / response head never completed.  This is the
        ;; transport's start bound, not the provider's idle bound; report it as
        ;; the same retryable timeout so a caller does not wait five minutes for
        ;; a request that never reached the model.
        (setf failure (make-transport-failure
                       'transport-timeout-error
                       (format nil "DeepSeek Messages request did not start within ~a seconds"
                               (eikonal.harness.util.http:http-request-timeout-error-seconds
                                condition))
                       :phase :start
                       :endpoint (connection-base-url connection)
                       :operation :messages
                       :cause condition)))
      (error (condition)
        (setf failure (make-transport-failure
                       'transport-disconnect-error
                       (format nil "DeepSeek Messages request to ~a failed: ~a"
                               (connection-base-url connection)
                               (transport-failure-text condition))
                       :endpoint (connection-base-url connection)
                       :operation :messages
                       :cause condition))))
    (when failure (error failure))
    response))

(defun %messages-dispatch (adapter options connection body key file-ids files &key on-chunk)
  "Send one serialized attempt and answer its chunks, or :RETRY.

ON-CHUNK, when given, is how the caller takes the chunks as they are produced:
the request asks the transport to answer the body as it arrives, each complete
SSE frame is validated and stepped through MESSAGES-TRANSLATOR-STEP, and every
chunk that produces is handed over at once.  The answer is then an empty vector —
the chunks have already been delivered — and a stream that ends without
`message_stop` is STREAM_CLOSED exactly as it is on the whole-body path.

A response that is not a success is not stepped at all: its body is a document
about the failure, so the pieces are only read for the error the adapter is about
to raise."
  (let* ((dependencies (%messages-dependencies adapter))
         (extensions (prepare-request-extensions
                      body
                      (append (when (getf options :session-id)
                                (list :session-id (princ-to-string (getf options :session-id))))
                              (when (getf options :purpose)
                                (list :purpose (getf options :purpose)))
                              ;; The request's cancellation, which the extension
                              ;; seam checks before doing its work; without it that
                              ;; pre-check reads NIL and never fires.
                              (when (getf options :signal)
                                (list :signal (getf options :signal))))
                      (getf dependencies :prepare-extensions)))
         (fetch (or (getf dependencies :fetch) #'no-http-transport))
         ;; The streamed path: the scanner frames the body as it arrives, the
         ;; translator steps one event at a time, and each chunk goes out at once.
         ;; ACCEPTED is what the response head said, because a rejection's body is
         ;; a document about the failure rather than a stream of events; FED is
         ;; whether the transport called back at all, so a transport that answers
         ;; the whole body at the end is handled by the same code.
         (translator (and on-chunk (make-messages-translator (getf options :model))))
         (scanner (and on-chunk (make-sse-scanner)))
         (accepted nil)
         (fed nil)
         (deliver-frame (and on-chunk
                             (lambda (frame)
                               (dolist (chunk (messages-translator-step
                                               translator (%messages-sse-event frame)))
                                 (funcall on-chunk chunk)))))
         (feed (and on-chunk
                    (lambda (text)
                      (setf fed t)
                      (when accepted (sse-scanner-write scanner text deliver-frame)))))
         ;; The restart extent covers only the transport call; see
         ;; CHAT-ADAPTER.LISP's %CHAT-DISPATCH.
         (response (loop
                     (restart-case
                         (return (%messages-transport-response
                                  connection
                                  (append
                                   (list :url (concatenate 'string
                                                           (messages-api-root
                                                            (connection-base-url connection))
                                                           "/messages")
                                         :method :post
                                         :headers (%messages-headers
                                                   options key
                                                   (funcall (getf dependencies :user-id))
                                                   file-ids)
                                         :body (%octets (getf extensions :payload))
                                         ;; The provider's own idle bound, so the read
                                         ;; is bounded by silence between chunks rather
                                         ;; than by the length of the whole answer.
                                         :idle-timeout-seconds
                                         (connection-idle-seconds connection))
                                   (when on-chunk
                                     ;; The head first, so a rejection is known
                                     ;; before its body is read as a stream.
                                     (list :on-response
                                           (lambda (status headers)
                                             (setf accepted
                                                   (http-response-ok-p (list :status status
                                                                             :headers headers))))
                                           :on-chunk feed)))
                                  fetch))
                       (retry-transport-request ()
                         :report "Retry the provider transport request."
                         nil)
                       (use-transport-fallback (chunks)
                         :report "Use the supplied chunk vector as this request's result."
                         (return-from %messages-dispatch chunks))))))
    (unless (http-response-ok-p response)
      (let* ((status (http-response-status response))
             (text (or (http-response-body response) ""))
             (raw (handler-case (eikonal.harness.util.json:json-parse text) (error () nil)))
             (detail (messages-provider-error-detail raw)))
        (when (request-files-retry files detail)
          (return-from %messages-dispatch :retry))
        (let* ((failure (eikonal.harness.native.llm:llm-error-failure
                         (messages-provider-error raw status (getf response :headers))))
               (message (request-files-error-message
                         files status (getf failure :message) detail)))
          (error (eikonal.harness.native.llm:make-llm-error
                  message
                  (getf failure :code)
                  :cause (%response-error text)
                  :status (getf failure :status)
                  :provider-retry-after-ms (getf failure :provider-retry-after-ms)
                  :request-id (getf failure :request-id))))))
    (funcall (getf extensions :accept))
    (let ((text (http-response-body response)))
      (unless (and text (plusp (length text)))
        (error (eikonal.harness.native.llm:make-llm-error
                "DeepSeek Messages returned no response body" "EMPTY_RESPONSE")))
      (if (null on-chunk)
          (messages-translate (%messages-sse-events text) (getf options :model))
          (progn
            ;; A transport that answered the whole body at the end never called
            ;; back, so its answer is fed here; one that streamed has already been
            ;; fed piece by piece, and feeding the body again would deliver every
            ;; chunk twice.
            (unless fed (sse-scanner-write scanner text deliver-frame))
            (sse-scanner-finish scanner deliver-frame)
            (unless (messages-translator-finished translator)
              (error (make-transport-failure
                      'transport-stream-truncated-error
                      "DeepSeek Messages stream ended before message_stop"
                      :endpoint (connection-base-url connection)
                      :operation :messages)))
            #())))))
