;;;; chat-adapter.lisp --- the chat-completions adapter
;;;;
;;;; Port of `protocols/chat-completions/adapter.ts`, plus the protocol's SSE
;;;; wrapper from `protocols/chat-completions/sse.ts`.
;;;;
;;;; The adapter is transport-only: connection facts arrive through a thunk
;;;; resolved once per operation and the bearer token through a per-request
;;;; resolver, so the registering plugin owns validation, layering, and
;;;; credential policy.  One instance serves every model name it was registered
;;;; under, because the harness model name IS the wire model name.
;;;;
;;;;   ("model" "…" :stream …)  see CHAT-SERIALIZE.LISP
;;;;
;;;; Four differences from the original:
;;;;
;;;;   One attempt is one synchronous call, with the idle bound at the transport
;;;;     Upstream wraps the request in an idle watchdog, an abort controller, and
;;;;     an async iterator whose `return` tears the transport down.  This port has
;;;;     no asynchrony: `stream` answers the whole chunk vector, there is no
;;;;     iterator to close, and the response body is framed at once.  What IS
;;;;     applied is the bound the watchdog enforced: the request states
;;;;     `:IDLE-TIMEOUT-SECONDS' (the connection's `streamIdleTimeoutMs'), the
;;;;     transport answers the body as it arrives and refuses silence longer than
;;;;     that, and the read below turns the refusal into the original's own
;;;;     `TIMEOUT' failure.  B2 gives the caller-abort branch a counterpart: the
;;;;     request carries `:SIGNAL', the transport stops a streaming read when it
;;;;     aborts (HTTP-REQUEST-ABORTED-ERROR), and this adapter passes that
;;;;     condition through unchanged instead of wrapping it as a retryable
;;;;     transport failure.
;;;;
;;;;   The transport is a value
;;;;     `fetch` is a platform global upstream; here it comes from the adapter
;;;;     options and defaults to NO-HTTP-TRANSPORT.  `redirect: 'error'` is not
;;;;     modelled by that seam.
;;;;
;;;;   `providerRetryAfterMs` is bounded more tightly
;;;;     A `Retry-After` of digits is a number of seconds and anything else is an
;;;;     instant.  The original asks `Number.isFinite` on the product, which
;;;;     admits anything a double can hold; this port requires a positive safe
;;;;     integer, because a delay above 2^53 milliseconds is 285 million years.
;;;;
;;;;   The image request bytes come from a seam
;;;;     `attachments.readImageRequest(ref, target, signal)` is the only
;;;;     operation request-image preparation needs, and the attachment store is a
;;;;     package this port does not have; see COMMON-TYPES.LISP.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; The protocol's SSE wrapper
;;; ---------------------------------------------------------------------------

(defun %chat-sse-payloads (text)
  "The SSE data payloads TEXT carries, in arrival order, the `[DONE]` sentinel last.

Framing is EIKONAL.HARNESS.LLM.LLM-DEEPSEEK's own PARSE-SSE-FRAMES; this wrapper is the
protocol half, which is the `[DONE]` sentinel and the truncation failure.  A
response that ends without it is STREAM_CLOSED, because the model call cannot be
trusted."
  (block done
    (let ((payloads '()))
      (loop for frame across (parse-sse-frames text)
            do (let ((data (sse-frame-data frame)))
                 (when data
                   (push data payloads)
                   (when (equal data +done+)
                     (return-from done (coerce (nreverse payloads) 'vector))))))
      (error (make-transport-failure
              'transport-stream-truncated-error
              "SSE stream ended without [DONE]"
              :operation :chat-completions)))))

;;; ---------------------------------------------------------------------------
;;; Request-image preparation
;;; ---------------------------------------------------------------------------

(defun %collect-image-refs (content refs)
  "REFS with every retained image occurrence of CONTENT added, in order.

REFS is an ordered alist from attachment id to the occurrence, so a repeated
attachment keeps its first position and its last reference, which is what a
JavaScript Map does when the same key is set twice."
  (loop for block across content
        do (cond ((and (eq (eikonal.harness.native.llm:content-block-type block) :image)
                       (not (eikonal.harness.native.llm:content-block-offloaded-p block)))
                  (let* ((ref (eikonal.harness.native.llm:content-block-attachment block))
                         (id (eikonal.harness.native.llm:attachment-ref-attachment-id ref))
                         (cell (assoc id refs :test #'equal)))
                    (if cell
                        (setf (cdr cell) ref)
                        (setf refs (nconc refs (list (cons id ref)))))))
                 ((eq (eikonal.harness.native.llm:content-block-type block) :tool-result)
                  (setf refs (%collect-image-refs (eikonal.harness.native.llm:content-block-content block)
                                                  refs)))))
  refs)

(defun %prepare-request-images (options attachments model)
  "The request versions one request's retained images need, keyed by attachment id.

Every retained occurrence is normalized at the target this route chose, once per
attachment."
  (let ((refs '()))
    (loop for message across (getf options :messages)
          do (setf refs (%collect-image-refs (eikonal.harness.native.llm:message-content message) refs)))
    (let ((table (make-hash-table :test 'equal)))
      (dolist (cell refs table)
        (setf (gethash (car cell) table)
              (attachment-store-read-image-request
               attachments (cdr cell)
               (resolve-request-image-target model (cdr cell))))))))

;;; ---------------------------------------------------------------------------
;;; Classifying a non-success response
;;; ---------------------------------------------------------------------------

(defun %provider-retry-after-ms (value)
  "The provider-requested delay VALUE states in milliseconds, or NIL.

A header of digits is a number of seconds and anything else is read as an
instant.  A delay already past, or one stated unreadably, is not a delay."
  (when (and (stringp value) (plusp (length value)))
    (if (every #'digit-char-p value)
        (let ((delay (* (parse-integer value) 1000)))
          (and (%positive-safe-integer-p delay) delay))
        (let* ((seconds (%parse-instant-seconds value))
               (delay (and seconds (- (* seconds 1000) (cosmokit:now-milliseconds)))))
          (and delay (plusp delay) delay)))))

(defun %request-id (response)
  "The opaque provider-issued request id RESPONSE carries, or NIL."
  (let ((value (or (http-response-header response "x-request-id")
                   (http-response-header response "x-deepseek-request-id"))))
    (and value (plusp (length value)) value)))

(defun %error-detail (error)
  "The provider's code, type, and message in one ERROR object, joined.

This is the classification side, whose original filters with `filter(Boolean)'."
  (format nil "~{~a~^ ~}"
          (remove-if #'null (list (wire-error-code error)
                                  (wire-error-type error)
                                  (wire-error-message error)))))

(defun %error-detail-text (error)
  "The provider error's STRING fields, joined.

The Files retry and the diagnostic it feeds read only fields that are strings, as
the original's `typeof field === 'string'' filter does: a numeric or structured
field must not take part in the file-id matching that decides whether to discard
an upload and re-send."
  (format nil "~{~a~^ ~}"
          (remove-if-not #'stringp (list (wire-error-code error)
                                         (wire-error-type error)
                                         (wire-error-message error)))))

(defun http-error-code (status error)
  "Map an HTTP status and its parsed provider ERROR to a stable error code."
  (cond ((or (= status 401) (= status 403)) "AUTH")
        ((= status 413) "INVALID_REQUEST")
        (t (let ((detail (%error-detail error)))
             (cond ((eikonal.harness.native.llm:is-quota-exceeded-error detail)
                    eikonal.harness.native.llm:+quota-exceeded-code+)
                   ((= status 429) "RATE_LIMIT")
                   ((= status 400)
                    (if (eikonal.harness.native.llm:is-context-window-exceeded-error detail)
                        eikonal.harness.native.llm:+context-window-exceeded-code+
                        "INVALID_REQUEST"))
                   ((>= status 500) "SERVER")
                   (t (format nil "HTTP_~a" status)))))))

(defun %response-error (text)
  "TEXT as a condition, so a raw provider body can be a failure's cause."
  (make-condition 'simple-error :format-control "~a" :format-arguments (list text)))

;;; ---------------------------------------------------------------------------
;;; The adapter
;;; ---------------------------------------------------------------------------

(defclass chat-completions-adapter (eikonal.harness.native.llm:llm-adapter)
  ((config :initarg :config :reader %chat-config)
   (files :initarg :files :reader %chat-files))
  (:documentation
   "The DeepSeek chat-completions wire implementation.

CONFIG is the operation-local resolution hooks the registering plugin owns, as
COMMON-TYPES.LISP documents, and FILES the process-wide upload reuse store."))

(defun make-chat-completions-adapter (config)
  "A chat-completions adapter over one plugin's resolution hooks."
  (make-instance 'chat-completions-adapter
                 :config config
                 :files (let ((resolve (adapter-options-resolve-files config)))
                          (if resolve (funcall resolve) (make-deepseek-file-store)))))

(defmethod eikonal.harness.native.llm:adapter-provider-info ((adapter chat-completions-adapter) provider)
  (list :id provider :name "DeepSeek"))

(defmethod eikonal.harness.native.llm:adapter-provider-retry-policy ((adapter chat-completions-adapter) provider)
  (declare (ignore provider))
  (connection-retry-policy (funcall (adapter-options-options (%chat-config adapter)))))

(defmethod eikonal.harness.native.llm:adapter-image-request-pricing ((adapter chat-completions-adapter) provider model)
  (declare (ignore provider))
  ;; The same access resolution the serializer uses, so priced handle and
  ;; placeholder text matches what the request actually sends.
  (let* ((config (%chat-config adapter))
         (resolve (adapter-options-resolve-attachments config))
         (attachments (and resolve (funcall resolve))))
    (deepseek-image-request-pricing
     (funcall (adapter-options-options config))
     model
     (when attachments
       (lambda (ref)
         (let ((bridge (adapter-options-resolve-image-access config)))
           (and bridge (funcall bridge attachments ref))))))))

(defmethod eikonal.harness.native.llm:adapter-list-models ((adapter chat-completions-adapter) provider)
  (map 'vector
       (lambda (model) (catalog-model-info provider model))
       (connection-models (funcall (adapter-options-options (%chat-config adapter))))))

(defmethod eikonal.harness.native.llm:adapter-resolve-model ((adapter chat-completions-adapter) provider model
                                              &optional signal)
  (declare (ignore signal))
  (model-info (funcall (adapter-options-options (%chat-config adapter))) provider model))

(defmethod eikonal.harness.native.llm:adapter-prepare-call ((adapter chat-completions-adapter) provider model
                                             &optional signal)
  (declare (ignore signal))
  (let ((connection (funcall (adapter-options-options (%chat-config adapter)))))
    (list :model (model-info connection provider model)
          :stream (lambda (options &key on-chunk)
                    (%chat-stream adapter options connection :on-chunk on-chunk)))))

(defmethod eikonal.harness.native.llm:adapter-stream ((adapter chat-completions-adapter) options
                                        &key on-chunk)
  (%chat-stream adapter options
                (funcall (adapter-options-options (%chat-config adapter)))
                :on-chunk on-chunk))

;;; ---------------------------------------------------------------------------
;;; One call
;;; ---------------------------------------------------------------------------

(defun %chat-stream (adapter options connection &key on-chunk)
  "Stream one chat-completions call as a chunk vector, or through ON-CHUNK.

Connection facts and the credential freeze at entry and hold for this whole
request, so an in-flight stream never observes a configuration change and the
next call re-resolves.  The key resolves from this same snapshot, so an endpoint
and the secret sent to it can never come from different generations."
  (let* ((config (%chat-config adapter))
         (messages (getf options :messages))
         (has-images (some (lambda (message)
                             (eikonal.harness.native.llm:content-has-image
                              (eikonal.harness.native.llm:message-content message)))
                           messages))
         (attachments nil))
    (when has-images
      (let ((model (find (getf options :model) (connection-models connection)
                         :key #'catalog-model-id :test #'equal)))
        (unless (and model (find :image (catalog-model-input-modalities model)))
          (error (eikonal.harness.native.llm:make-llm-error
                  (format nil "DeepSeek model ~s does not accept image input."
                          (getf options :model))
                  "UNSUPPORTED_CONTENT")))
        (let ((resolve (adapter-options-resolve-attachments config)))
          (setf attachments (and resolve (funcall resolve))))
        (unless attachments
          (error (eikonal.harness.native.llm:make-llm-error
                  "DeepSeek image conversion requires the durable attachment service."
                  "UNSUPPORTED_CONTENT")))))
    ;; No extra catch here: %CHAT-REQUEST's dispatch already classifies every
    ;; transport failure into the TRANSPORT-FAILURE family, and a wrapper that
    ;; caught and re-signalled it after unwinding would move the condition
    ;; outside the adapter's RETRY-TRANSPORT-REQUEST extent, making the restart
    ;; unreachable from a caller's handler.
    (%chat-request adapter options connection
                   (funcall (adapter-options-resolve-api-key config) connection)
                   (funcall (adapter-options-resolve-user-id config))
                   attachments
                   :on-chunk on-chunk)))

(defun %chat-headers (options api-key user-id)
  "The request headers one chat-completions call carries."
  (append (list "authorization" (format nil "Bearer ~a" api-key)
                "content-type" "application/json"
                "accept" "text/event-stream")
          (%header-plist (eikonal.harness.native.llm:attribution-headers))
          (list "x-deepseek-harness-user-id" (princ-to-string user-id))
          (when (getf options :session-id)
            (list "x-deepseek-harness-session-id"
                  (princ-to-string (getf options :session-id))))
          (when (purpose-named-p options "compaction")
            (list "x-deepseek-harness-compact" "1"))))

(defun %chat-image-options (representation request-images resolve-access
                            max-bytes max-images byte-quantum count-quantum)
  "The image-serialization options one attempt uses for one representation."
  (image-serialization-options representation request-images
                               :resolve-image-access resolve-access
                               :max-request-image-bytes max-bytes
                               :max-images-per-request max-images
                               :byte-quantum byte-quantum
                               :count-quantum count-quantum))

(defun %chat-request (adapter options connection api-key user-id attachments &key on-chunk)
  "Run one chat-completions call, retrying at most once for a stale file id.

The retry is the request-wide one: a rejected Files mapping is invalidated and
the whole request is serialized and dispatched again, which is what makes an
expired upload invisible to the caller."
  (let* ((config (%chat-config adapter))
         (headers (%chat-headers options api-key user-id))
         (model (find (getf options :model) (connection-models connection)
                      :key #'catalog-model-id :test #'equal))
         (bridge (adapter-options-resolve-image-access config))
         (resolve-access (when attachments
                           (lambda (ref) (and bridge (funcall bridge attachments ref)))))
         (request-images (if (or (null attachments) (null model))
                             (make-hash-table :test 'equal)
                             (%prepare-request-images options attachments model)))
         (representation :file)
         (request-files (make-request-files (%chat-files adapter)
                                            (list :base-url (connection-base-url connection)
                                                  :api-key api-key
                                                  :protocol (connection-protocol connection))
                                            (connection-file-policy connection))))
    (loop
      (request-files-begin-attempt request-files)
      (let ((body (handler-case
                      (%chat-body options connection attachments request-images
                                  representation request-files resolve-access)
                    (file-resolution-failure () nil))))
        (if (null body)
            ;; The Files API could not resolve an image, so the request is
            ;; retried with inline bytes; see REQUEST-FILES.LISP.
            (setf representation :base64)
            (let ((outcome (%chat-dispatch adapter options connection headers body
                                           request-files :on-chunk on-chunk)))
              (unless (eq outcome :retry)
                (return outcome))))))))

(defun %chat-body (options connection attachments request-images
                   representation request-files resolve-access)
  "The wire body one attempt sends, or a FILE-RESOLUTION-FAILURE.

A request with no attachment service is text only, which is also the shape a
route without image support needs."
  (let ((defaults (connection-defaults connection)))
    (cond ((null attachments)
           (serialize-request options defaults))
          ((eq representation :base64)
           (serialize-request-with-images
            options
            (%chat-image-options (list :kind :base64) request-images resolve-access
                                 (connection-max-inline-request-image-bytes connection)
                                 (connection-max-images-per-request connection)
                                 (connection-inline-image-offload-byte-quantum connection)
                                 (connection-image-offload-count-quantum connection))
            defaults))
          (t (serialize-request-with-images
              options
              (%chat-image-options (list :kind :file
                                         :resolve-file-id
                                         (lambda (version block location)
                                           (declare (ignore block))
                                           (request-files-resolve request-files version location)))
                                   request-images resolve-access
                                   (connection-max-request-files-bytes connection)
                                   (connection-max-images-per-request connection)
                                   (connection-image-offload-byte-quantum connection)
                                   (connection-image-offload-count-quantum connection))
              defaults)))))

(defun %chat-transport-response (connection fetch request)
  "Call FETCH for REQUEST, classifying a transport failure outside its handler.

The classification deliberately happens after the HANDLER-CASE has returned: a
handler-case handler that re-errors a new condition runs outside the handler
bindings between it and the caller, so a caller's handler-bind for the typed
family would never see it.  Capturing the failure and signalling it here keeps
the retry restarts and the typed class reachable from the same dynamic extent."
  (let ((failure nil)
        (response nil))
    (handler-case (setf response (funcall fetch request))
      (eikonal.harness.util.http:http-stream-idle-timeout-error (condition)
        ;; Upstream's own wording for this arm, which names the bound it waited
        ;; out; a timeout, not a transport failure.
        (setf failure (make-transport-failure
                       'transport-timeout-error
                       (format nil "DeepSeek stream idle timeout after ~ams"
                               (connection-stream-idle-timeout-ms connection))
                       :phase :idle
                       :endpoint (connection-base-url connection)
                       :operation :chat-completions
                       :cause condition)))
      (eikonal.harness.util.http:http-request-aborted-error (condition)
        ;; B2: cancellation is not a transport failure; hand the condition through
        ;; unchanged so the agent loop sees its signal aborted and closes the turn
        ;; as :aborted instead of retrying a disconnect.
        (setf failure condition))
      (eikonal.harness.util.http:http-stream-start-timeout-error (condition)
        ;; The request body write / response head never completed; report it as
        ;; the same retryable timeout instead of a transport failure that waited
        ;; out the whole idle bound.
        (setf failure (make-transport-failure
                       'transport-timeout-error
                       (format nil "DeepSeek request did not start within ~a seconds"
                               (eikonal.harness.util.http:http-request-timeout-error-seconds
                                condition))
                       :phase :start
                       :endpoint (connection-base-url connection)
                       :operation :chat-completions
                       :cause condition)))
      (error (condition)
        (setf failure (make-transport-failure
                       'transport-disconnect-error
                       (format nil "DeepSeek API request to ~a failed: ~a"
                               (connection-base-url connection)
                               (transport-failure-text condition))
                       :endpoint (connection-base-url connection)
                       :operation :chat-completions
                       :cause condition))))
    (when failure (error failure))
    response))

(defun %chat-dispatch (adapter options connection headers body request-files
                             &key on-chunk)
  "Send one serialized attempt and answer its chunks, or :RETRY.

:RETRY means the provider rejected a Files id this request can replace, which is
the one case where another attempt is worth making.

ON-CHUNK, when given, is how the caller takes the chunks as they are produced:
the request asks the transport to answer the body as it arrives, each complete SSE
frame is stepped through CHAT-TRANSLATOR-STEP, and every chunk that produces is
handed over at once.  The answer is then an empty vector — the chunks have already
been delivered — and a stream that ends without `[DONE]` is STREAM_CLOSED exactly
as it is on the whole-body path.

A response that is not a success is not stepped at all: its body is a document
about the failure, so its pieces are only read for the error the adapter is about
to raise."
  (let* ((config (%chat-config adapter))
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
                      (adapter-options-prepare-extensions config)))
         (fetch (or (adapter-options-fetch config) #'no-http-transport))
         ;; The streamed path: the scanner frames the body as it arrives, the
         ;; translator steps one payload at a time, and each chunk goes out at
         ;; once.  ACCEPTED is what the response head said, because a rejection's
         ;; body is a document about the failure rather than a stream of events;
         ;; FED is whether the transport called back at all, so a transport that
         ;; answers the whole body at the end is handled by the same code.
         (translator (and on-chunk (make-chat-translator)))
         (scanner (and on-chunk (make-sse-scanner)))
         (accepted nil)
         (fed nil)
         (deliver-frame (and on-chunk
                             (lambda (frame)
                               (let ((payload (sse-frame-data frame)))
                                 (when payload
                                   (dolist (chunk (chat-translator-step translator payload))
                                     (funcall on-chunk chunk)))))))
         (feed (and on-chunk
                    (lambda (text)
                      (setf fed t)
                      (when accepted (sse-scanner-write scanner text deliver-frame)))))
         ;; The restart extent covers only the transport call, not the
         ;; serialization that built REQUEST: a retry re-sends the same bytes
         ;; rather than re-running extension hooks, and the fallback returns from
         ;; the whole dispatch with the handler's chunks.
         (response (loop
                     (restart-case
                         (return (%chat-transport-response
                                  connection fetch
                                  (append
                                   (list :url (concatenate 'string
                                                           (connection-base-url connection)
                                                           "/chat/completions")
                                         :method :post
                                         :headers headers
                                         :body (%octets (getf extensions :payload))
                                         ;; The provider's own idle bound, so the read
                                         ;; is bounded by silence between chunks rather
                                         ;; than by the length of the whole answer.
                                         :idle-timeout-seconds
                                         (connection-idle-seconds connection)
                                         ;; B2：调用方的取消信号随请求走；传输出口
                                         ;; 在流式读取的每个等待点检查它。
                                         :signal (getf options :signal))
                                   (when on-chunk
                                     ;; The head first, so a rejection is known
                                     ;; before its body is read as a stream.
                                     (list :on-response
                                           (lambda (status response-headers)
                                             (setf accepted
                                                   (http-response-ok-p (list :status status
                                                                             :headers response-headers))))
                                           :on-chunk feed)))))
                       (retry-transport-request ()
                         :report "Retry the provider transport request."
                         nil)
                       (use-transport-fallback (chunks)
                         :report "Use the supplied chunk vector as this request's result."
                         (return-from %chat-dispatch chunks))))))
    (unless (http-response-ok-p response)
      (let* ((status (http-response-status response))
             (text (or (http-response-body response) ""))
             (parsed (handler-case (eikonal.harness.util.json:json-parse text) (error () nil)))
             (error (wire-error-error parsed))
             (detail (%error-detail-text error)))
        (when (request-files-retry request-files detail)
          (return-from %chat-dispatch :retry))
        (let ((message (or (wire-error-message error)
                           (format nil "DeepSeek API error (HTTP ~a)" status)))
              (delay (%provider-retry-after-ms (http-response-header response "retry-after")))
              (id (%request-id response)))
          (error (eikonal.harness.native.llm:make-llm-error
                  (request-files-error-message request-files status message detail)
                  (http-error-code status error)
                  :cause (%response-error (if (plusp (length text))
                                              text
                                              (format nil "DeepSeek HTTP ~a" status)))
                  :status status
                  :provider-retry-after-ms delay
                  :request-id id)))))
    (funcall (getf extensions :accept))
    (let ((text (http-response-body response)))
      (unless (and text (plusp (length text)))
        (error (eikonal.harness.native.llm:make-llm-error "DeepSeek API returned no response body"
                                           "EMPTY_RESPONSE")))
      (if (null on-chunk)
          (chat-translate (%chat-sse-payloads text))
          (progn
            ;; A transport that answered the whole body at the end never called
            ;; back, so its answer is fed here; one that streamed has already been
            ;; fed piece by piece, and feeding the body again would deliver every
            ;; chunk twice.
            (unless fed (sse-scanner-write scanner text deliver-frame))
            (sse-scanner-finish scanner deliver-frame)
            (unless (chat-translator-finished translator)
              (error (make-transport-failure
                      'transport-stream-truncated-error
                      "SSE stream ended without [DONE]"
                      :endpoint (connection-base-url connection)
                      :operation :chat-completions)))
            #())))))
